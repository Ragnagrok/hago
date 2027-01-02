{-# LANGUAGE GADTs #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}

-- | Type synonyms, expanded away after renaming: the rest of the compiler
-- never sees them. A synonym must be given all its parameters, and a
-- synonym that refers to itself, directly or not, is an error.
--
-- A synonym may be a type with a forall and a context, as Control.Lens's
-- type Lens s t a b = forall f. Functor f => (a -> f b) -> s -> f t. It can
-- only be a signature's whole type, or what its arrows give in the end
-- (ix :: Int -> Traversal' [a] a), and its variables and context go to the
-- signature's: _1 :: Lens (a, c) (b, c) a b is _1 :: Functor f => (a -> f b)
-- -> (a, c) -> f (b, c). Anywhere else it would be a rank-2 type, which Hago
-- does not have. A signature that starts with a forall of its own keeps it,
-- with its context and what its synonyms bring taken out: the order of its
-- type variables.
module Hago.Expand (Synonyms, expandSynonyms, synonymsOf) where

import Control.Monad
import Data.Data (Data, gmapM)
import Data.Graph (SCC (..), stronglyConnComp)
import Data.List (intercalate, nub)
import qualified Data.Map as M
import qualified Data.Set as S
import Data.Type.Equality ((:~:) (..))
import Data.Typeable (eqT)
import Hago.Syntax

type Synonyms = M.Map Name ([Name], SType)

-- | The synonyms a module declares.
synonymsOf :: [Decl] -> Synonyms
synonymsOf ds = M.fromList [(n, (ps, t)) | DType n ps t <- ds]

-- | Expands a module's synonyms, and those of the modules before it.
expandSynonyms :: Synonyms -> [Decl] -> Either String [Decl]
expandSynonyms before ds = do
  let syns = M.union (synonymsOf ds) before
  forM_ (stronglyConnComp [(n, n, conNames t) | (n, (_, t)) <- M.toList syns]) $ \case
    CyclicSCC ns -> Left ("type synonyms cannot refer to themselves: " ++ intercalate ", " (map unqual ns))
    AcyclicSCC _ -> pure ()
  forM [d | d <- ds, not (isSynonym d)] $ \d ->
    either (\(l, msg) -> Left (at d l ++ ": " ++ msg)) Right (signatures syns d >>= onTypes (expand syns))
  where
    -- the place nearest the type, inside the declaration
    at d = \case
      Just l | DBind n _ <- d -> showLoc l ++ ": in " ++ unqual n
             | DClass _ c _ _ _ <- d -> showLoc l ++ ": in class " ++ unqual c
             | DInstance _ _ c _ _ <- d -> showLoc l ++ ": in instance " ++ unqual c
      _ -> where_ d
    isSynonym = \case
      DType {} -> True
      _ -> False
    where_ = \case
      DData d -> showLoc (ddLoc d) ++ ": in type " ++ unqual (ddName d)
      DSig l ns _ _ -> showLoc l ++ ": in " ++ intercalate ", " (map unqual ns)
      DBind n _ -> "in " ++ unqual n
      DClass _ c _ _ _ -> "in class " ++ unqual c
      DInstance l _ c _ _ -> maybe "" ((++ ": ") . showLoc) l ++ "in instance " ++ unqual c
      DDeriving l _ c _ -> maybe "" ((++ ": ") . showLoc) l ++ "in deriving instance " ++ unqual c
      DVia l _ c _ _ -> showLoc l ++ ": in deriving " ++ unqual c
      DForeign _ _ n _ -> "in " ++ unqual n
      DEmbed l _ n _ -> showLoc l ++ ": in " ++ unqual n
      _ -> "in a declaration"

conNames :: SType -> [Name]
conNames = nub . go
  where
    go = \case
      STCon c ts -> c : concatMap go ts
      STFun a b -> go a ++ go b
      STApp h ts -> go h ++ concatMap go ts
      STVar _ -> []
      STForall _ ctx t -> go t ++ concatMap (concatMap go . snd) ctx

-- | Rewrites every type inside a declaration, signatures in expressions included.
-- An error comes with the place nearest the type, if there is one.
onTypes :: forall a. Data a => (SType -> Either String SType) -> a -> Either (Maybe Loc, String) a
onTypes f = go Nothing
  where
    go :: forall b. Data b => Maybe Loc -> b -> Either (Maybe Loc, String) b
    go l x = case eqT @b @SType of
      -- the signatures are done already (see signatures)
      Just Refl | STForall {} <- x -> pure x
                | otherwise -> either (Left . (,) l) Right (f x)
      Nothing | Just Refl <- eqT @b @Pat, PLoc l' _ <- x -> gmapM (go (Just l')) x
      Nothing -> case (eqT @b @Expr, eqT @b @Decl) of
        (Just Refl, _) | ELoc l' _ <- x -> gmapM (go (Just l')) x
                       | ETypeApp e l' t <- x -> (\e' -> ETypeApp e' l') <$> go l e <*> go (Just l') t
        (_, Just Refl) | DSig l' _ _ _ <- x -> gmapM (go (Just l')) x
        _ | Just Refl <- eqT @b @String -> pure x
          | otherwise -> gmapM (go l) x

expand :: Synonyms -> SType -> Either String SType
expand syns = expandAt syns False

-- | Every signature, those inside classes and expressions too, expanded with
-- the foralls of its synonyms taken to its top.
signatures :: forall a. Data a => Synonyms -> a -> Either (Maybe Loc, String) a
signatures syns = go
  where
    go :: forall b. Data b => b -> Either (Maybe Loc, String) b
    go x = case eqT @b @Decl of
      Just Refl -> case x of
        DSig l ns ctx t -> either (Left . (,) (Just l)) Right $ do
          t' <- expandAt syns True t
          ctx' <- mapM (\(c, ts) -> (,) c <$> mapM (expand syns) ts) ctx
          let (vs, more, body) = hoist (S.fromList (concatMap freeVars (t' : concatMap snd ctx'))) t'
              explicit = case t of
                STForall {} -> STForall vs [] body
                _ -> body
          pure (DSig l ns (ctx' ++ more) explicit)
        _ -> gmapM go x
      Nothing | Just Refl <- eqT @b @String -> pure x
              | otherwise -> gmapM go x

-- | The foralls at the top of a type and at the end of its arrows, taken out:
-- their variables (renamed apart from those already used), their contexts,
-- and the type without them.
hoist :: S.Set Name -> SType -> ([Name], Context, SType)
hoist used = \case
  STForall vs ctx t ->
    let fresh = freshNames used vs
        s = M.fromList [(v, STVar v') | (v, v') <- zip vs fresh, v /= v']
        (vs', ctx', t') = hoist (S.union used (S.fromList fresh)) (subst s t)
     in (fresh ++ vs', [(c, map (subst s) ts) | (c, ts) <- ctx] ++ ctx', t')
  STFun a b ->
    let (vs, ctx, b') = hoist used b
     in (vs, ctx, STFun a b')
  t -> ([], [], t)

-- | Names for these variables that are not among those used: each as it is
-- if it can be, or with a number after it.
freshNames :: S.Set Name -> [Name] -> [Name]
freshNames used0 = snd . foldl pick (used0, [])
  where
    pick (used, acc) v =
      let v' = case [c | c <- v : [v ++ show i | i <- [1 :: Int ..]], not (S.member c used)] of
            c : _ -> c
            [] -> v
       in (S.insert v' used, acc ++ [v'])

-- | Synonyms expanded; top says whether a forall may be here, as at the top
-- of a signature and at the end of its arrows.
expandAt :: Synonyms -> Bool -> SType -> Either String SType
expandAt syns = go
  where
    go top = \case
      STVar v -> pure (STVar v)
      STFun a b -> STFun <$> go False a <*> go top b
      STApp h ts -> applyTo <$> go False h <*> mapM (go False) ts
      STForall vs ctx t
        | top -> STForall vs <$> mapM (\(c, ts) -> (,) c <$> mapM (go False) ts) ctx <*> go True t
        | otherwise -> Left "a type with forall can only be a signature's whole type, or what its arrows give in the end: Hago has no rank-2 types"
      STCon c ts -> do
        ts' <- mapM (go False) ts
        case M.lookup c syns of
          Nothing -> pure (STCon c ts')
          Just (ps, body)
            | length ts' < length ps ->
                Left ("the type synonym " ++ unqual c ++ " needs " ++ show (length ps) ++ " argument(s), and is given " ++ show (length ts'))
            | (not top || length ts' > length ps) && hasForall body ->
                Left ("the type synonym " ++ unqual c ++ " has a forall, so it can only be a signature's whole type, \
                      \or what its arrows give in the end, as in ix :: Int -> Traversal' [a] a: Hago has no rank-2 types. \
                      \A function that takes one takes the type of what it does with it instead, as view takes a Getting")
            | otherwise -> do
                let (now, extra) = splitAt (length ps) ts'
                b <- go top (subst (M.fromList (zip ps now)) body)
                pure (applyTo b extra)
    -- the body, through the synonyms it is
    hasForall = \case
      STForall {} -> True
      STCon c _ | Just (_, b) <- M.lookup c syns -> hasForall b
      _ -> False

freeVars :: SType -> [Name]
freeVars = \case
  STVar v -> [v]
  STCon _ ts -> concatMap freeVars ts
  STFun a b -> freeVars a ++ freeVars b
  STApp h ts -> freeVars h ++ concatMap freeVars ts
  STForall vs ctx t -> filter (`notElem` vs) (concatMap freeVars (t : concatMap snd ctx))

-- | The types in place of the variables; a forall's variables are renamed
-- apart from what is put in, which they would otherwise take.
subst :: M.Map Name SType -> SType -> SType
subst s = \case
  STVar v -> M.findWithDefault (STVar v) v s
  STFun a b -> STFun (subst s a) (subst s b)
  STApp h ts -> applyTo (subst s h) (map (subst s) ts)
  STCon c ts -> STCon c (map (subst s) ts)
  STForall vs ctx t ->
    let inner = M.filterWithKey (\k _ -> k `notElem` vs) s
        taken = S.fromList (concatMap freeVars (M.elems inner) ++ concatMap freeVars (t : concatMap snd ctx))
        fresh = freshNames (S.difference taken (S.fromList vs) `S.union` S.fromList (concatMap freeVars (M.elems inner))) vs
        s' = M.union (M.fromList [(v, STVar v') | (v, v') <- zip vs fresh]) inner
     in STForall fresh [(c, map (subst s') ts) | (c, ts) <- ctx] (subst s' t)

applyTo :: SType -> [SType] -> SType
applyTo h [] = h
applyTo (STCon c xs) ys = STCon c (xs ++ ys)
applyTo (STApp h xs) ys = STApp h (xs ++ ys)
applyTo h ys = STApp h ys
