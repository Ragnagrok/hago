{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE LambdaCase #-}

-- | Specialisation of everything polymorphic over a type constructor.
--
-- Go generics range over types, not over type constructors: there is no
-- @F[_]@, so a dictionary for @Functor f@ cannot exist at run time. Every
-- function with a higher-kinded type parameter is therefore a template,
-- copied once per constructor it is used at, as Rust and MLton do. So is
-- every function with a class constraint: copying it per instance removes
-- the dictionaries altogether, and with them the indirect calls. Type
-- variables without constraints stay Go generics, so map is still one
-- function.
--
-- The pass also turns instance methods into ordinary top-level functions,
-- resolves every method call whose instance is known into a direct call,
-- fills in solved constraints, and turns do blocks outside IO into (>>=).
module Hago.Specialize (specialize, endlessTypes, instMethodName, typeTag) where

import Control.Monad
import Control.Monad.State.Strict
import qualified Data.IntMap as IM
import qualified Data.IntSet as IS
import Data.List (intercalate, isPrefixOf, stripPrefix, tails)
import qualified Data.Map as M
import Data.Maybe (fromMaybe, isJust, listToMaybe)
import qualified Data.Sequence as Q
import qualified Data.Set as S
import Hago.Core
import Hago.Inline (knownByName)
import qualified Hago.Names as N
import Hago.Syntax (Lit (..), Loc, Name, showLoc, tupleArity, unqual)
import Hago.TcMonad (pretty)

-- | Something compiled to a Go function or variable.
data Ent = Ent
  { eIndex :: Int       -- ^ its place among them all
  , eName :: Name
  , eTParams :: [Name]
  , eDicts :: [(Name, Pred)]
  , eType :: Type
  , eArity :: Int
  , eBody :: CExpr
  , eShared :: Bool
  , eLoc :: Maybe Loc
  , eCopied :: [Name]   -- ^ the type parameters it has a copy for each of
  , eHigher :: [Name]   -- ^ those that stand for type constructors
  }

data Job = Job Ent Name (M.Map Name Type) (M.Map Name Dict) [Name] [(Name, Pred)]

data SS = SS
  { ssDone :: IM.IntMap (M.Map ([Type], [Dict]) Name) -- ^ the copies there are of each, by its place, and by what they are for
  , ssUsed :: N.Table ()
  , ssQueue :: Q.Seq Job
  , ssOut :: [TopBind]
  , ssJobs :: Int
  , ssPlain :: IS.IntSet     -- ^ the places of the functions that need no copy, emitted or about to be
  , ssPlainQueue :: [Ent]
  , ssPacked :: Packed       -- ^ the types each constructor that hides types holds somewhere
  }

-- | For each constructor that hides types (an existential one), the types
-- the program makes values of it with, each a constructor of its own after
-- specialisation: K#0, K#1...
type Packed = M.Map Name [[Type]]

packedName :: Name -> Int -> Name
packedName k i = k ++ "#" ++ show i

type SM = StateT SS (Either String)

data RC = RC
  { rcTy :: M.Map Name Type     -- ^ higher-kinded variables to their constructors
  , rcDict :: M.Map Name Dict   -- ^ static dictionary parameters to their instances
  , rcCur :: Ent
  , rcLocals :: S.Set Name
  }

instMethodName :: Name -> Name -> Name
instMethodName i m = i ++ "_m_" ++ m

-- | The error for polymorphic recursion: a function that calls itself at a
-- larger type each time, of which there would be a copy for each, without end.
endlessTypes :: Name -> Maybe Loc -> Maybe Type -> String
endlessTypes x loc t =
  maybe "" ((++ ": ") . showLoc) loc ++ "in " ++ called ++ ": the types it is used at never end: it calls itself, directly or through other functions, at a larger type each time"
    ++ maybe "" (\u -> " (" ++ pretty u ++ ")") t
    ++ "\n\nHint: Hago makes a copy of a function for each type, so it has no polymorphic recursion.\n"
    ++ "A type that holds itself at the same parameter (Tree a inside Tree a, not Tree [a]) needs none."
  where
    -- an instance's method, which may be derived: inst_Show_Main.Nested_m_showsPrec
    called = case stripPrefix "inst_" x of
      Just rest | (i, '_' : 'm' : '_' : m) <- splitMethod rest -> m ++ " of the instance " ++ unwords (map unqual (parts i))
      _ -> unqual x
    splitMethod s = case [splitAt n s | (n, after) <- zip [0 ..] (tails s), "_m_" `isPrefixOf` after] of
      hit : _ -> hit
      [] -> (s, "")
    parts s = case break (== '_') s of
      (a, _ : b) -> a : parts b
      (a, _) -> [a]

-- | Whether the types of a copy are of a size a program writes: at most a
-- hundred deep and ten thousand parts. It stops looking where they are not.
withinLimits :: [Type] -> [Dict] -> Bool
withinLimits ts ds = isJust (foldM (type' (100 :: Int)) (10000 :: Int) ts >>= \n -> foldM dict' n ds)
  where
    type' d n t
      | d <= 0 || n <= 0 = Nothing
      | otherwise = case t of
          TCon _ as -> foldM (type' (d - 1)) (n - 1) as
          TFun a b -> foldM (type' (d - 1)) (n - 1) [a, b]
          TApp a b -> foldM (type' (d - 1)) (n - 1) [a, b]
          _ -> Just (n - 1)
    dict' n = \case
      DInst _ as subs -> foldM (type' (100 :: Int)) n as >>= \m -> foldM dict' m subs
      DSuper s _ -> dict' n s
      _ -> Just n

-- | A program is specialised until the types its existential constructors
-- hold are all known: a match on one has a copy of its alternative for each
-- type made anywhere, and a copy can make a value with a type not seen
-- before, so it runs again with what it found, until nothing new is.
specialize :: Program -> Either String Program
specialize prog = go (10 :: Int) M.empty
  where
    go n packed = do
      (prog', packed') <- specializeWith packed prog
      if packed' == packed
        then pure (withPacked packed prog')
        else if n > 1 then go (n - 1) packed' else Left (endless packed packed')
    -- the constructor still given new types, as Showy [x] in a match on
    -- Showy x makes [a] from each a, and [[a]] from that
    endless old new = case [(k, ts) | (k, tss) <- M.toList new, ts <- tss, ts `notElem` M.findWithDefault [] k old] of
      (k, ts) : _ ->
        "the types " ++ unqual k ++ " hides never end: each pass over the program makes it hold one more, as "
          ++ intercalate ", " (map pretty ts)
          ++ ". A match on " ++ unqual k ++ " has a copy for each type it holds, and one of the copies makes a "
          ++ unqual k ++ " of a type larger than the one it opened"
      [] -> "the types existential constructors hold never settle"

-- | The program with each existential constructor replaced in its type by
-- one of its own for each type it holds, and the constructors' tags renumbered.
withPacked :: Packed -> Program -> Program
withPacked packed prog = prog {progCons = tagged, progData = datas}
  where
    datas = M.map retag (progData prog)
    cons = M.union packedCons (progCons prog)
    -- each constructor of a type whose constructors changed, at its place
    tagged = M.union
      (M.fromList [(k, ci {ciTag = i}) | (n, di) <- M.toList datas, any hides (maybe [] diCons (M.lookup n (progData prog))), (i, k) <- zip [0 ..] (diCons di), Just ci <- [M.lookup k cons]])
      cons

    packedCons = M.fromList
      [ (packedName k i, ConInfo (ciType ci) (ciParams ci) [(lz, substTV s t) | (lz, t) <- ciFields ci] 0 [] [] [])
      | (k, packs) <- M.toList packed, Just ci <- [M.lookup k (progCons prog)]
      , (i, hs) <- zip [0 ..] packs, let s = M.fromList (zip (ciExists ci) hs) ]
    retag di
      | any hides (diCons di) = di {diCons = concatMap expand (diCons di)}
      | otherwise = di
    hides k = maybe False (not . null . ciExists) (M.lookup k (progCons prog))
    expand k
      | hides k = [packedName k i | i <- [0 .. length (M.findWithDefault [] k packed) - 1]]
      | otherwise = [k]

specializeWith :: Packed -> Program -> Either String (Program, Packed)
specializeWith seed prog = do
  let sub = progSubst prog
      classes = progClasses prog
      instMap = N.table [(instId i, i) | i <- progInsts prog]
      -- every constraint is resolved at compile time
      isStatic :: Name -> Bool
      isStatic _ = True
      topEnts = [Ent 0 n ps ds (zonk sub t) ar b sh l [] [] | TopBind n ps ds t ar b sh l <- progBinds prog]
      instEnts =
        [ Ent 0 (instMethodName (instId inst) m) (instVars inst ++ own)
              [(dictName p, p) | p <- instCtx inst ++ mpreds] t (arrows t)
              (fromMaybe (missing m t) mbody) False (instLoc inst) [] []
        | inst <- progInsts prog
        , let ci = classes M.! instClass inst
        , ((m, sc), (_, mbody)) <- zip (clsMethods ci) (instMethods inst)
        , let Forall vs ps mt = methodFor (instVars inst) (length (clsVars ci)) sc
        , let own = drop (length (clsVars ci)) vs
        , let mpreds = drop 1 ps
        , let t = norm (substTV (M.fromList (zip (clsVars ci) (instHead inst))) (zonk sub mt)) ]
      allEnts = [e {eIndex = i, eCopied = hkParams e, eHigher = higher e} | (i, e) <- zip [0 ..] (topEnts ++ instEnts)]
      -- what each name is, all looked up at once, as it is for each name of
      -- the program: a definition here, or a method and its class
      meanings = N.table ([(eName e, Right e) | e <- allEnts] ++ [(m, Left c) | (c, ci) <- M.toList classes, (m, _) <- clsMethods ci])
      entOf x = N.at x meanings >>= either (const Nothing) Just
      ent x = fromMaybe (error ("no definition of " ++ x)) (entOf x)
      higher e = [v | v <- eTParams e, v `elem` headVars (eType e) || v `elem` dataHkVars (progData prog) (eType e)]
      hkParams e
        | eName e `elem` knownByName = needed
        | isValue e || firstOrder (eType e) || not (null needed) = eTParams e
        | otherwise = []
        where
          needed =
            [ v | v <- eTParams e
            , v `elem` higher e
                || or [v `elem` concatMap tyVarsOf ts | (_, IsIn _ ts) <- eDicts e]
                || (eName e, v) `S.member` hidden ]
      -- the type parameters of which a function makes a value that hides its
      -- type, itself or through what it calls: a match on that value has a
      -- copy for each type hidden, so each has to be known
      hidden :: S.Set (Name, Name)
      hidden
        | all (null . ciExists) (progCons prog) = S.empty
        | otherwise = grow (S.fromList [(eName e, v) | e <- generic, CCon k ts _ <- exprsIn (eBody e), Just ci <- [M.lookup k (progCons prog)], not (null (ciExists ci))
                                                     , t <- drop (length (ciParams ci)) ts, v <- tyVarsOf (zonk sub t)])
        where
          -- one with no type parameters gives none, and need not be read
          generic = [e | e <- allEnts, not (null (eTParams e))]
          grow found =
            let found' = S.union found (S.fromList [(f, v) | (f, v, to) <- flows, to `S.member` found])
             in if S.size found' == S.size found then found else grow found'
          -- each type parameter a function gives to another's
          flows = [(eName e, v, to) | e <- generic, CVar x ref _ <- exprsIn (eBody e), (t, to) <- given e x ref, v <- tyVarsOf (zonk sub t)]
          given e x = \case
            Inst ts _
              | Just (Right g) <- N.at x meanings -> zip ts (map ((,) x) (eTParams g))
              -- a method: its own type parameters, in every instance
              | Just (Left c) <- N.at x meanings ->
                  [ (t, (eName g, p))
                  | inst <- progInsts prog, instClass inst == c, Just g <- [entOf (instMethodName (instId inst) x)]
                  , (t, p) <- zip (drop (length (clsVars (classes M.! c))) ts) (drop (length (instVars inst)) (eTParams g)) ]
            Inst _ _ -> []
            SelfGroup -> [(TVar v, (x, v)) | v <- eTParams e]
      -- a function that neither takes nor gives functions, alone or in a
      -- parser or a state, has a copy for each type too: Go makes its copy
      -- of a generic one by the size and shape of its types, and names it
      -- by that, so a profile (see Hago.Profile) could not say which
      -- calls of it to copy into their callers. Of the others, as a
      -- parser's, the calls are to closures, and a copy would gain nothing
      firstOrder t = let (ps, r) = splitFun (arrows t) t in not (any holdsFunction (r : ps))
      holdsFunction = \case
        TFun _ _ -> True
        TCon c ts -> c `S.member` functionTypes || any holdsFunction ts
        TApp f x -> holdsFunction f || holdsFunction x
        _ -> False
      functionTypes = S.fromList
        ("IO" : [ciType ci | ci <- M.elems (progCons prog), (_, TFun _ _) <- ciFields ci])
      -- a polymorphic value, like xs :: [a] or table :: Num a => [a], is a
      -- template too: each copy at concrete types is computed once and shared
      isValue e = eArity e == 0 && arrows (eType e) == 0
      isTemplate e = not (null (eCopied e))

      ty rc t = fixed (norm (substTV (rcTy rc) (zonk sub t)))

      -- a type constructor nothing fixes (the f of K 'b' :: H f Char) is [],
      -- as a type nothing fixes is ()
      fixed t = case t of
        TApp (TMeta _) x -> TCon "[]" [fixed x]
        TApp (TApp (TMeta _) x) y -> TCon "Either" [fixed x, fixed y]
        TApp f x -> TApp (fixed f) (fixed x)
        TFun a b -> TFun (fixed a) (fixed b)
        TCon c ts -> TCon c (zipWith constructor (M.findWithDefault [] c kinds ++ repeat 0) ts)
        _ -> t
      -- of the few types that take type constructors, as every type is looked for
      kinds = M.filter (any (> 0)) (M.map diKinds (progData prog))
      -- a constructor's type arguments, each of the kind its type has there
      conTypes rc k ts = zipWith constructor (maybe [] (\ci -> M.findWithDefault [] (ciType ci) kinds) (M.lookup k (progCons prog)) ++ repeat 0) (map (ty rc) ts)
      constructor k t = case t of
        TMeta _ | k > 0 -> TCon (if k == 1 then "[]" else "Either") []
        _ -> fixed t

      dict rc = \case
        DHole h -> dict rc (fromMaybe (error ("unsolved constraint " ++ show h)) (IM.lookup h (progSolved prog)))
        DParam n -> M.findWithDefault (DParam n) n (rcDict rc)
        DInst i ts ds -> DInst i (map (ty rc) ts) (map (dict rc) ds)
        DSuper d s -> superOf (dict rc d) s

      -- the superclass dictionary inside a known instance is known too
      superOf d s = case d of
        DInst i ts ds | Just inst <- N.at i instMap, Just sd <- lookup s (instSupers inst) ->
          let rc = RC (M.fromList (zip (instVars inst) ts))
                      (M.fromList (zip (map dictName (instCtx inst)) ds))
                      (error "superOf") S.empty
           in dict rc sd
        _ -> DSuper d s

      rw :: RC -> CExpr -> SM CExpr
      rw rc = \case
        CVar x ref t
          | x `S.member` rcLocals rc -> pure (CVar x ref (ty rc t))
          | otherwise -> do
              let cur = rcCur rc
                  (ts, ds) = case ref of
                    Inst a b -> (a, b)
                    SelfGroup -> (map TVar (eTParams cur), map (DParam . fst) (eDicts cur))
                  ts' = map (ty rc) ts
                  ds' = map (dict rc) ds
                  t' = ty rc t
                  -- a type of the call as it is written, for the error
                  -- where its copies would be without end
                  grown = listToMaybe [u | u <- map (zonk sub) ts, TVar v <- [u] ++ map TVar (tyVarsOf u), u /= TVar v]
              case (N.at x meanings, ds') of
                (Just (Left c), DInst i its subs : rest) ->
                  useEnt grown (ent (instMethodName i x)) (its ++ drop (length (clsVars (classes M.! c))) ts') (subs ++ rest) t'
                (Just (Left c), _) | isStatic c -> lift (Left ("cannot resolve " ++ c ++ " for " ++ x ++ " in " ++ eName cur))
                (Just (Right e), _) -> useEnt grown e ts' ds' t'
                _ -> pure (CVar x (Inst ts' ds') t')
        CCon k ts t
          -- a value of a constructor that hides types: the constructor of
          -- the types it holds here
          | Just ci <- M.lookup k (progCons prog), not (null (ciExists ci)) -> do
              let (ps, hs) = splitAt (length (ciParams ci)) (map (ty rc) ts)
              unless (all known hs) $
                lift (Left (maybe "" ((++ ": ") . showLoc) (eLoc (rcCur rc)) ++ "in " ++ unqual (eName (rcCur rc)) ++ ": "
                  ++ unqual (eName (rcCur rc)) ++ " makes " ++ unqual k ++ " values of a type it is given, and the type "
                  ++ unqual k ++ " hides must be known where its value is made: a match on " ++ unqual k
                  ++ " has a copy for each type it holds. A class constraint on that type in "
                  ++ unqual (eName (rcCur rc)) ++ "'s signature has it copied for each type it is used at"))
              i <- packIndex k hs
              pure (CCon (packedName k i) ps (ty rc t))
          | otherwise -> pure (CCon k (conTypes rc k ts) (ty rc t))
        CLit l -> pure (CLit l)
        -- literals at Int, Double and Float are Go literals; elsewhere, a call
        CNum n t d -> case ty rc t of
          t'@(TCon c []) | c `elem` ["Int", "Double", "Float"] -> pure (CNum n t' (dict rc d))
          -- an Integer too big for an Int is read from its digits
          t'@(TCon "Integer" [])
            | n > toInteger (maxBound :: Int) || n < toInteger (minBound :: Int) ->
                pure (CApp (CVar "integerFromString" (Inst [] []) (TFun tString t')) [CLit (LStr (show n))])
          -- the greater half of a Word64 is given as the Int with its bits
          _ -> rw rc (CApp (CVar "fromInteger" (Inst [t] [d]) (TFun tInt t)) [CLit (LInt (if n > toInteger (maxBound :: Int) then n - 2 ^ (64 :: Int) else n))])
        CFrac x t d -> case ty rc t of
          t'@(TCon c []) | c `elem` ["Double", "Float"] -> pure (CFrac x t' (dict rc d))
          _ -> rw rc (CApp (CVar "fromDouble" (Inst [t] [d]) (TFun tDouble t)) [CLit (LDouble x)])
        -- where nobody reads the first one's result, the (>>) of a monad
        -- that has one of its own
        CApp (CVar ">>=" (Inst [m, a, b] [d]) t) [x, f]
          | Just (r, k) <- constant f, hasThen (dict rc d), TFun mx (TFun _ mr) <- t ->
              rw rc (CApp (CVar ">>" (Inst [m, a, b] [d]) (TFun mx (TFun (TCon "Lazy" [r]) mr))) [x, CDelay r k])
        CApp f as -> CApp <$> rw rc f <*> mapM (rw rc) as
        CLam ps r b -> CLam [(p, ty rc pt) | (p, pt) <- ps] (ty rc r) <$> rw (locals rc (map fst ps)) b
        CLet bs b t -> do
          let rc' = locals rc [n | CBind n _ _ _ <- bs]
          CLet <$> mapM (rwBind rc') bs <*> rw rc' b <*> pure (ty rc t)
        CMatch ss rows t -> CMatch <$> mapM (rw rc) ss <*> (concat <$> mapM (openRow rc) rows) <*> pure (ty rc t)
        CIf a b c t -> CIf <$> rw rc a <*> rw rc b <*> rw rc c <*> pure (ty rc t)
        CDelay t e -> CDelay (ty rc t) <$> rw rc e
        CForce e -> CForce <$> rw rc e
        CDo m d r ss -> case ty rc m of
          m'@(TCon "IO" []) -> CDo m' (dict rc d) (ty rc r) <$> rwStmts rc ss
          _ -> rw rc (desugarDo m d r ss)

      -- a function that does not look at its argument: what it gives
      constant = \case
        CLam [(v, _)] r k | v `elem` ["_", "_unused"] -> Just (r, k)
        CLam [(v, _)] r (CMatch [CVar v' _ _] [CRow [CPWild] [] [(Nothing, k)]] _) | v == v' -> Just (r, k)
        _ -> Nothing
      hasThen = \case
        DInst i _ _ | Just inst <- N.at i instMap, Just (Just own) <- lookup ">>" (instMethods inst) -> case own of
          CLam _ _ (CApp (CVar f _ _) _) -> f /= "_dm_Monad_>>"
          _ -> True
        _ -> False

      rwBind rc (CBind n t ar b) = CBind n (ty rc t) ar <$> rw rc b

      -- a row whose patterns open constructors that hide types: a copy for
      -- each type each holds somewhere, with the hidden types those, and
      -- what the constructor's context gave their instances
      openRow rc row@(CRow pats bs gs) = do
        packed <- gets ssPacked
        let opens = concatMap (openings packed) pats
        if null opens then pure <$> rwRow rc row else
          eachChoice rc opens $ \rc' chosen -> rwRow rc' (CRow (map (renameOpened chosen) pats) bs gs)

      -- something for each combination of the types that what is opened may
      -- hold, given what is known there and the packed constructors chosen
      eachChoice rc opens f = do
        combos <- lift (mapM (choices rc) opens)
        forM (sequence combos) $ \chosen -> do
          let tsub = M.unions [t | (_, t, _) <- chosen]
              dsub = M.unions [d | (_, _, d) <- chosen]
          f rc {rcTy = M.union tsub (rcTy rc), rcDict = M.union dsub (rcDict rc)} (M.fromList [(sk, k) | ((sk, k), _, _) <- chosen])

      -- the existential constructors a pattern opens: the first rigid
      -- variable each stands for (which names it), the constructor, and
      -- the types those variables are
      openings packed = \case
        CPCon k ts ps
          | Just ci <- M.lookup k (progCons prog), not (null (ciExists ci)) ->
              let hs = drop (length (ciParams ci)) ts
               in (k, ci, [v | TVar v <- hs], M.findWithDefault [] k packed) : concatMap (openings packed) ps
        CPCon _ _ ps -> concatMap (openings packed) ps
        CPAs _ _ p -> openings packed p
        CPForce p -> openings packed p
        -- those of an or-pattern are its own (see rwPat)
        _ -> []

      -- for one opening, each type it may hold: the name of its packed
      -- constructor, the hidden variables as those types, and the
      -- dictionaries of its context at them
      choices rc (k, ci, sks, packs) = forM (zip [0 :: Int ..] packs) $ \(i, hs) -> do
        let tsub = M.fromList (zip sks hs)
            s = M.fromList (zip (ciExists ci) hs)
            prefix = case sks of
              v : _ -> takeWhile (/= '\'') (drop 3 v)
              [] -> ""
        ds <- forM (zip [0 :: Int ..] (ciContext ci)) $ \(j, IsIn c pts) -> do
          d <- resolveInst (IsIn c (map (ty rc . substTV s) pts))
          pure ("ex'" ++ prefix ++ "'d" ++ show j, d)
        pure ((firstOr sks, packedName k i), tsub, M.fromList ds)
      firstOr = \case
        v : _ -> v
        [] -> ""

      -- the pattern with each opened constructor the packed one chosen,
      -- told apart by its first hidden variable
      renameOpened chosen = \case
        CPCon k ts ps
          | Just ci <- M.lookup k (progCons prog), not (null (ciExists ci))
          , TVar v : _ <- drop (length (ciParams ci)) ts, Just k' <- M.lookup v chosen ->
              CPCon k' (take (length (ciParams ci)) ts) (map (renameOpened chosen) ps)
        CPCon k ts ps -> CPCon k ts (map (renameOpened chosen) ps)
        CPAs x t p -> CPAs x t (renameOpened chosen p)
        CPForce p -> CPForce (renameOpened chosen p)
        p -> p

      -- the instance of a class at concrete types, as the type checker
      -- would have found it
      resolveInst :: Pred -> Either String Dict
      resolveInst p@(IsIn c ts) =
        case [(inst, m) | inst <- progInsts prog, instClass inst == c, Just m <- [matchTypes (instHead inst) ts]] of
          (inst, m) : _ -> DInst (instId inst) [M.findWithDefault tUnit v m | v <- instVars inst]
            <$> mapM (\(IsIn c' pts) -> resolveInst (IsIn c' (map (norm . substTV m) pts))) (instCtx inst)
          [] -> Left ("no instance for " ++ c ++ " " ++ unwords (map show ts) ++ " for a type an existential constructor holds (" ++ show p ++ ")")

      packIndex k hs = do
        packed <- gets ssPacked
        let packs = M.findWithDefault [] k packed
        case lookup hs (zip packs [0 ..]) of
          Just i -> pure i
          Nothing -> do
            modify (\st -> st {ssPacked = M.insert k (packs ++ [hs]) packed})
            pure (length packs)

      known t = case t of
        TCon _ ts -> all known ts
        TFun a b -> known a && known b
        TApp f x -> known f && known x
        _ -> False

      rwRow rc (CRow pats bs gs) = do
        let rc1 = locals rc (concatMap patVars pats)
            rc2 = locals rc1 [n | CBind n _ _ _ <- bs]
        CRow <$> mapM (rwPat rc) pats <*> mapM (rwBind rc2) bs
          <*> mapM (\(g, e) -> (,) <$> traverse (rw rc2) g <*> rw rc2 e) gs

      rwPat rc = \case
        CPVar x t -> pure (CPVar x (ty rc t))
        CPWild -> pure CPWild
        CPLit l -> pure (CPLit l)
        CPNum n t a b -> case ty rc t of
          t'@(TCon c []) | c `elem` ["Int", "Double", "Float"] -> pure (CPNum n t' (dict rc a) (dict rc b))
          _ -> CPEq <$> rw rc (CVar "==" (Inst [t] [a]) (TFun t (TFun t tBool))) <*> rw rc (CNum n t b)
        CPFrac x t a b -> case ty rc t of
          TCon "Double" [] -> pure (CPLit (LDouble x))
          t'@(TCon "Float" []) -> pure (CPFrac x t' (dict rc a) (dict rc b))
          _ -> CPEq <$> rw rc (CVar "==" (Inst [t] [a]) (TFun t (TFun t tBool))) <*> rw rc (CFrac x t b)
        CPEq f v -> CPEq <$> rw rc f <*> rw rc v
        CPCon k ts ps -> CPCon k (conTypes rc k ts) <$> mapM (rwPat rc) ps
        CPForce p -> CPForce <$> rwPat rc p
        CPAs x t p -> CPAs x (ty rc t) <$> rwPat rc p
        -- one that opens a constructor stands for one for each type it may
        -- hold, and for none if the program never makes it
        CPOr ps -> do
          packed <- gets ssPacked
          CPOr . concat <$> forM ps (\p -> case openings packed p of
            [] -> pure <$> rwPat rc p
            opens -> eachChoice rc opens (\rc' chosen -> rwPat rc' (renameOpened chosen p)))

      rwStmts _ [] = pure []
      rwStmts rc (s : rest) = case s of
        CSBind x t e -> do
          e' <- rw rc e
          (CSBind x (ty rc t) e' :) <$> rwStmts (locals rc [x]) rest
        CSExpr t e -> do
          e' <- rw rc e
          (CSExpr (ty rc t) e' :) <$> rwStmts rc rest
        CSLet bs -> do
          let rc' = locals rc [n | CBind n _ _ _ <- bs]
          bs' <- mapM (rwBind rc') bs
          (CSLet bs' :) <$> rwStmts rc' rest

      -- a call to a template: find or schedule the copy for these constructors
      useEnt grown e ts0 ds t = do
        let x = eName e
            hk = eCopied e
            -- a type nothing fixes is (), as everywhere else
            ts = [ if isValue e then defaultMetas u else if v `elem` hk then defaultMetas u else u
                 | (v, u0) <- zip (eTParams e) ts0
                 , let u = constructor (if v `elem` eHigher e then 1 else 0) u0 ]
        -- before anything goes through the types: f at (a, a), then at
        -- ((a, a), (a, a)), doubles them at each copy
        unless (null hk || withinLimits ts ds) $
          lift (Left (endlessTypes x (eLoc e) grown))
        if null hk
          then do
            needPlain e
            pure (CVar x (Inst ts ds) t)
          else do
            let tpairs = zip (eTParams e) ts
                dpairs = zip (eDicts e) ds
                (canon, (_, extraT, _, extraD)) = flip runState (M.empty, [], 0 :: Int, []) $ do
                  hkTs <- mapM (canonType . snd) [p | p@(v, _) <- tpairs, v `elem` hk]
                  sds <- mapM canonDict [d | ((_, IsIn c _), d) <- dpairs, isStatic c]
                  pure (hkTs, sds)
                restT = [a | (v, a) <- tpairs, v `notElem` hk]
                runtimeD = [d | ((_, IsIn c _), d) <- dpairs, not (isStatic c)]
                actualT = [a | (_, a) <- reverse extraT]
                actualD = [d | (_, _, d) <- reverse extraD]
            when (any hasMeta (fst canon)) $
              lift (Left ("ambiguous type constructor in a call to " ++ x))
            done <- gets ssDone
            name <- case IM.lookup (eIndex e) done >>= M.lookup canon of
              Just n -> pure n
              Nothing -> do
                used <- gets ssUsed
                let base = x ++ "__" ++ intercalate "_" (map typeTag (fst canon))
                    n = case [c | c <- base : [base ++ "_" ++ show i | i <- [2 :: Int ..]], not (N.has c used)] of
                      (c : _) -> c
                      [] -> base
                    job = Job e n
                      (M.fromList (zip [v | (v, _) <- tpairs, v `elem` hk] (fst canon)))
                      (M.fromList (zip [dn | ((dn, IsIn c _), _) <- dpairs, isStatic c] (snd canon)))
                      [p | (p, _) <- reverse extraT]
                      [(p, pr) | (p, pr, _) <- reverse extraD]
                modify (\s -> s {ssDone = IM.insertWith M.union (eIndex e) (M.singleton canon n) (ssDone s), ssUsed = N.add n () (ssUsed s), ssQueue = ssQueue s Q.|> job})
                pure n
            pure (CVar name (Inst (restT ++ actualT) (runtimeD ++ actualD)) t)

      -- the caller's own type variables and run-time dictionaries become
      -- extra parameters of the copy, so one copy serves every caller
      canonType = \case
        TVar v -> do
          (m, ts, n, ds) <- get
          case M.lookup v m of
            Just p -> pure (TVar p)
            Nothing -> do
              let p = "_sp" ++ show (M.size m)
              put (M.insert v p m, (p, TVar v) : ts, n, ds)
              pure (TVar p)
        TCon c ts -> TCon c <$> mapM canonType ts
        TFun a b -> TFun <$> canonType a <*> canonType b
        TApp f a -> TApp <$> canonType f <*> canonType a
        t -> pure t
      canonDict = \case
        DInst i ts subs | Just inst <- N.at i instMap -> do
          ts' <- mapM canonType ts
          let s = M.fromList (zip (instVars inst) ts')
          subs' <- forM (zip (instCtx inst) subs) $ \(IsIn c pts, sd) ->
            if isStatic c
              then canonDict sd
              else do
                (m, tsAcc, n, ds) <- get
                let p = "_sd" ++ show n
                put (m, tsAcc, n + 1, (p, IsIn c (map (norm . substTV s) pts), sd) : ds)
                pure (DParam p)
          pure (DInst i ts' subs')
        d -> pure d

      locals rc ns = rc {rcLocals = foldr S.insert (rcLocals rc) ns}

      plain e = do
        let rc = RC M.empty M.empty e S.empty
        b <- rw rc (eBody e)
        emit (TopBind (eName e) (eTParams e) [(n, IsIn c (map (ty rc) ts)) | (n, IsIn c ts) <- eDicts e] (ty rc (eType e)) (eArity e) b (eShared e) (eLoc e))

      runJob (Job e n tmap dmap extraT extraD) = do
        let hk = eCopied e
            rc = RC tmap dmap e S.empty
            tparams = filter (`notElem` hk) (eTParams e) ++ extraT
            dicts = [(dn, IsIn c (map (ty rc) ts)) | (dn, IsIn c ts) <- eDicts e, not (isStatic c)] ++ extraD
        b <- rw rc (eBody e)
        emit (TopBind n tparams dicts (ty rc (eType e)) (eArity e) b (isValue e && null tparams && null dicts) (eLoc e))

      emit b = modify (\s -> s {ssOut = b : ssOut s})

      -- only what main reaches is emitted
      needPlain e = do
        seen <- gets ssPlain
        unless (IS.member (eIndex e) seen) $
          modify (\s -> s {ssPlain = IS.insert (eIndex e) (ssPlain s), ssPlainQueue = e : ssPlainQueue s})

      drain = do
        pq <- gets ssPlainQueue
        case pq of
          e : more -> do
            modify (\s -> s {ssPlainQueue = more})
            plain e
            drain
          [] -> do
            q <- gets ssQueue
            case q of
              Q.Empty -> pure ()
              j Q.:<| rest -> do
                n <- gets ssJobs
                when (n > 5000) $ case j of
                  Job e _ _ _ _ _ -> lift (Left (endlessTypes (eName e) (eLoc e) Nothing))
                modify (\s -> s {ssQueue = rest, ssJobs = n + 1})
                runJob j
                drain

      -- main, and append, which code generation calls for ++ on lists
      roots = [e | r <- ["main", "append"], Just e <- [entOf r], not (isTemplate e)]

      -- main's type may have a variable nothing fixes (main = ... >> error
      -- "..." is IO b), which makes it a template: its copy at (), as
      -- everywhere else, is the main that runs
      mainAtUnit = case entOf "main" of
        Just e | isTemplate e ->
          modify (\s -> s {ssUsed = N.add "main" () (ssUsed s), ssQueue = ssQueue s Q.|> Job e "main" (M.fromList [(v, tUnit) | v <- eTParams e]) M.empty [] []})
        _ -> pure ()

  final <- execStateT
    (mapM_ needPlain roots >> mainAtUnit >> drain)
    (SS IM.empty (N.set (map eName allEnts)) Q.empty [] 0 IS.empty [] seed)
  pure
    ( prog
        { progBinds = reverse (ssOut final)
        -- no dictionary is left at run time
        , progInsts = []
        }
    , ssPacked final )
  where
    missing m t =
      let n = arrows t
          (ps, r) = splitFun n t
          names = ["_arg" ++ show i | i <- [0 .. n - 1]]
          err = CApp (CVar "error" (Inst [r] []) (TFun tString r)) [CLit (LStr ("no " ++ m ++ " in this instance"))]
       in if n == 0 then err else CLam (zip names ps) r err
    defaultMetas t = case t of
      TMeta _ -> tUnit
      TCon c ts -> TCon c (map defaultMetas ts)
      TFun a b -> TFun (defaultMetas a) (defaultMetas b)
      TApp f x -> TApp (defaultMetas f) (defaultMetas x)
      TVar v -> TVar v
    hasMeta t = case t of
      TMeta _ -> True
      TCon _ ts -> any hasMeta ts
      TFun a b -> hasMeta a || hasMeta b
      TApp f x -> hasMeta f || hasMeta x
      TVar _ -> False

-- | The types of an instance's head matched against concrete ones: what its
-- variables are.
matchTypes :: [Type] -> [Type] -> Maybe (M.Map Name Type)
matchTypes hs ts = foldM (\m (h, t) -> go m h t) M.empty (zip hs ts)
  where
    go m h t = case (h, t) of
      (TVar v, _) -> case M.lookup v m of
        Nothing -> Just (M.insert v t m)
        Just t' | t' == t -> Just m
        _ -> Nothing
      (TCon a as, TCon b bs) | a == b, length as == length bs -> foldM (\m' (x, y) -> go m' x y) m (zip as bs)
      (TFun a b, TFun c d) -> go m a c >>= \m' -> go m' b d
      (TApp f x, TApp g y) -> go m f g >>= \m' -> go m' x y
      _ -> Nothing

-- | @do@ in a monad other than IO, as calls to (>>=).
desugarDo :: Type -> Dict -> Type -> [CStmt] -> CExpr
desugarDo m d r = go
  where
    mt = tApp m
    bindAt a = CVar ">>=" (Inst [m, a, r] [d]) (TFun (mt a) (TFun (TFun a (mt r)) (mt r)))
    go = \case
      [CSExpr _ e] -> e
      CSExpr a e : rest -> CApp (bindAt a) [e, CLam [("_unused", a)] (mt r) (go rest)]
      CSBind x a e : rest -> CApp (bindAt a) [e, CLam [(x, a)] (mt r) (go rest)]
      -- a line's mark is for IO's statements only: here it would be a let
      CSLet bs : rest | Just _ <- lineOfMark bs -> go rest
      CSLet bs : rest -> CLet bs (go rest) (mt r)
      [] -> error "desugarDo: empty"

patVars :: CPat -> [Name]
patVars = \case
  CPVar x _ -> [x]
  CPAs x _ p -> x : patVars p
  CPCon _ _ ps -> concatMap patVars ps
  CPForce p -> patVars p
  _ -> []

-- | A readable suffix for a specialised copy.
typeTag :: Type -> String
typeTag = \case
  TCon c ts -> intercalate "_" (tag c : map typeTag ts)
  TVar v -> filter (/= '_') v
  TFun a b -> "Fn_" ++ typeTag a ++ "_" ++ typeTag b
  TApp f x -> typeTag f ++ "_" ++ typeTag x
  TMeta _ -> "X"
  where
    tag = \case
      "[]" -> "List"
      "()" -> "Unit"
      "->" -> "Fn"
      c | Just n <- tupleArity c -> "Tup" ++ show n
      c -> map (\x -> if x == '.' then '_' else x) c
