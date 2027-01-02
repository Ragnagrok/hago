{-# LANGUAGE DeriveDataTypeable #-}
{-# LANGUAGE LambdaCase #-}

-- | Hindley-Milner type inference with type classes, which also elaborates
-- the program into the typed core. Laziness is type-directed: an expression
-- checked against @Lazy t@ is suspended, and a variable of type @Lazy t@ used
-- where a @t@ is expected is forced. Constraints become dictionaries.
module Hago.Typecheck (Checked (..), typecheckModule, programOf, primSchemes, pretty, instanceText, overlappingHeads, firstLoc) where

import Data.Char (isAlpha, isAlphaNum, isAscii, isDigit, isUpper)
import Hago.Suggest (didYouMean)
import Data.Data (Data, cast, gmapQ)
import Data.Maybe (catMaybes, fromMaybe, isJust, isNothing, listToMaybe)

import Control.Monad
import Control.Monad.Except (catchError, throwError)
import Control.Monad.State
import Data.Graph (SCC (..), flattenSCC, flattenSCCs, stronglyConnComp)
import qualified Data.IntMap as IM
import Data.List (intercalate, isInfixOf, isPrefixOf, nub, sortOn, stripPrefix, zip4, (\\))
import qualified Data.List as L
import qualified Data.Map as M
import qualified Data.Set as S
import Hago.Core
import Hago.Exhaustive (Witness (..), guardsTotal, showWitness, uncovered)
import Hago.Syntax
import Hago.TcMonad
import Hago.Via

-- Primitives -------------------------------------------------------------------

-- | Built-in operations. The polymorphic ones are only used by the prelude's
-- instances, at types Go can compare and add natively.
primSchemes :: M.Map Name Scheme
primSchemes = M.fromList $
  [(op, Forall ["a"] [] (a ~> a ~> tBool)) | op <- ["primEq", "primNeq", "primLt", "primLe", "primGt", "primGe"]]
    ++ [(op, Forall ["a"] [] (a ~> a ~> a)) | op <- ["primAdd", "primSub", "primMul"]]
    ++ [ ("primNeg", Forall ["a"] [] (a ~> a))
       , ("primDiv", mono (tInt ~> tInt ~> tInt))
       , ("primMod", mono (tInt ~> tInt ~> tInt))
       , ("primQuot", mono (tInt ~> tInt ~> tInt))
       , ("primRem", mono (tInt ~> tInt ~> tInt))
       , ("primFDiv", Forall ["a"] [] (a ~> a ~> a))
       , ("primShow", Forall ["a"] [] (a ~> tString))
       , ("primIntToDouble", mono (tInt ~> tDouble))
       , ("primTruncate", Forall ["a"] [] (a ~> tInt))
       , ("putStrLn", mono (tString ~> tIO tUnit))
       , ("putStr", mono (tString ~> tIO tUnit))
       , ("getLine", mono (tIO tString))
       , ("primReturnIO", Forall ["a"] [] (a ~> tIO a))
       , ("primBindIO", Forall ["a", "b"] [] (tIO a ~> (a ~> tIO b) ~> tIO b))
       , ("primThenIO", Forall ["a", "b"] [] (tIO a ~> tLazy (tIO b) ~> tIO b))
       -- runs an action as a pure value: only for Identity, which is
       -- trampolined IO without effects
       , ("primRunIO", Forall ["a"] [] (tIO a ~> a))
       , ("error", Forall ["a"] [] (tString ~> a))
       -- error applied where it is written, with the place: file, line, column
       , ("errorAt", Forall ["a"] [] (tString ~> tString ~> a))
       -- joins two Strings or two lists; anything else fails at run time, so
       -- only the Prelude's instances of Semigroup and deriving use it
       , ("primAppend", Forall ["a"] [] (a ~> tLazy a ~> a))
       -- whether a list's tail is already computed and empty, without
       -- computing it: only for definitions whose two branches mean the same
       , ("primNilNow", Forall ["a"] [] (tLazy (tList a) ~> tBool))
       , ("pack", mono (tList tChar ~> tString))
       , ("unpack", mono (tString ~> tList tChar))
       , ("ord", mono (tChar ~> tInt))
       , ("chr", mono (tInt ~> tChar))
       ]
  where
    a = TVar "a"
    b = TVar "b"
    mono = Forall [] []

infixr 5 ~>
(~>) :: Type -> Type -> Type
(~>) = TFun

builtinTypes :: M.Map Name Int
builtinTypes = M.fromList
  [ ("Int", 0), ("Integer", 0), ("Double", 0), ("Float", 0), ("Bool", 0), ("Char", 0), ("String", 0), ("()", 0)
  , ("[]", 1), ("IO", 1), ("Lazy", 1), ("->", 2) ]
    `M.union` M.fromList [(tupleCon n, n) | n <- [2 .. maxTuple]]

builtinCons :: M.Map Name ConInfo
builtinCons = M.fromList
  [ ("[]", ConInfo "[]" ["a"] [] 0 [] [] ["a"])
  , (":", ConInfo "[]" ["a"] [(False, TVar "a"), (True, tList (TVar "a"))] 1 [] [] ["a"])
  , ("()", ConInfo "()" [] [] 0 [] [] [])
  , ("False", ConInfo "Bool" [] [] 0 [] [] [])
  , ("True", ConInfo "Bool" [] [] 1 [] [] [])
  ]
    `M.union` M.fromList [(k, ConInfo k vs [(False, TVar v) | v <- vs] 0 [] [] vs) | n <- [2 .. maxTuple], let k = tupleCon n, let vs = ["t" ++ show i | i <- [1 .. n]]]

-- Types written by the programmer -----------------------------------------------

-- | How many arguments each type variable takes: those it is applied to, or
-- those that the parameter of the data type it is given to takes.
stypeArities :: M.Map Name [Int] -> SType -> M.Map Name Int
stypeArities kinds = go
  where
    go = \case
      STApp (STVar v) ts -> M.unionsWith max (M.singleton v (length ts) : map go ts)
      STApp h ts -> M.unionsWith max (go h : map go ts)
      STCon c ts -> M.unionsWith max ([M.singleton v k | (STVar v, k) <- zip ts (M.findWithDefault [] c kinds), k > 0] ++ map go ts)
      STFun a b -> M.unionWith max (go a) (go b)
      STVar _ -> M.empty
      STForall _ _ t -> go t

-- | The parameters' kinds of the data types, with those known already: a
-- type's follow from those it uses, itself too, so until nothing changes.
dataKinds :: M.Map Name [Int] -> [DataDecl] -> M.Map Name [Int]
dataKinds known datas = if grown == known then known else dataKinds grown datas
  where
    grown = M.union (M.fromList [(ddName d, ks) | d <- datas, let ks = kindsOf d, any (> 0) ks]) known
    kindsOf d =
      let ar = M.unionsWith max [stypeArities known st | ConDecl _ fs _ <- ddCons d, (_, st) <- fs]
       in [M.findWithDefault 0 p ar | p <- ddParams d]

-- | A type constructor where a type goes, or the other way round: Fix Int,
-- [Maybe], or a variable used as both.
kindError :: Env -> SType -> Maybe String
kindError = kindErrorWith M.empty

-- | The same, where how many types some variables take is known.
kindErrorWith :: M.Map Name Int -> Env -> SType -> Maybe String
kindErrorWith known env whole = go whole
  where
    vars = M.union known (stypeArities (envKinds env) whole)
    go t = case t of
      STCon c ts -> firstJust (zipWith (at (Just c)) (M.findWithDefault [] c (envKinds env) ++ repeat 0) ts ++ map go ts)
      -- what a variable takes is not known: the m of t m a is a constructor
      STApp h ts -> firstJust (go h : map go ts)
      STFun a b -> firstJust [at Nothing 0 a, at Nothing 0 b, go a, go b]
      STVar _ -> Nothing
      STForall _ _ b -> go b
    at c want t
      | have == want = Nothing
      | want == 0 = Just (shown ++ " still takes " ++ count have ++ ", and " ++ maybe "here goes a type" (\c' -> unqual c' ++ " takes a type there") c)
      | otherwise = Just (shown ++ (if have == 0 then " is a type" else " takes " ++ count have) ++ ", and " ++ maybe "" unqual c
          ++ " takes there a type constructor that takes " ++ count want ++ ", as " ++ (if want == 1 then "Maybe" else "Either"))
      where
        have = case t of
          STCon d ds -> M.findWithDefault 0 d (envTypes env) - length ds
          STVar v -> M.findWithDefault 0 v vars
          _ -> 0
        shown = case t of
          STCon d _ -> unqual d
          STVar v -> v
          _ -> "this"
    count n = show n ++ (if n == 1 then " type" else " types")
    firstJust xs = listToMaybe (catMaybes xs)

fromSType :: Env -> M.Map Name Type -> SType -> TC Type
fromSType env vars = \st -> do
  t <- go st
  maybe (pure t) throw (kindError env st)
  where
    go (STVar v) = maybe (throw ("type variable not in scope: " ++ v)) pure (M.lookup v vars)
    go (STFun a b) = TFun <$> go a <*> go b
    go (STApp h ts) = foldl tApp <$> go h <*> mapM go ts
    -- Hago.Expand takes every forall to the top of its signature, or refuses it
    go (STForall {}) = throw "internal: a forall inside a type"
    go (STCon c ts) = case M.lookup c (envTypes env) of
      Nothing -> do
        spelt <- gets (snd . stSpellings)
        -- the built-in types are not in the renamer's tables
        let builtin = [n | n <- M.keys (envTypes env), '.' `notElem` n]
        throw (maybe ("unknown type: " ++ c ++ didYouMean c (spelt ++ builtin)) tooBig (tupleArity c))
      Just n
        | length ts > n -> throw ("type " ++ c ++ " expects " ++ show n ++ " arguments")
        | otherwise -> norm . TCon c <$> mapM go ts

rigid :: SType -> M.Map Name Type
rigid st = M.fromList [(v, TVar v) | v <- stypeVars st]

-- | A type of values, not a type constructor, as a signature's is; and the
-- kinds of the variables its context constrains.
valueType :: Env -> M.Map Name Type -> Context -> SType -> TC Type
valueType env vars ctx st = do
  contextKinds env ctx st
  t <- fromSType env vars st
  maybe (pure t) throw (kindError env (STFun st st))

-- | Show f where f takes a type: the variables of a context, as the type it
-- is the context of has them.
contextKinds :: Env -> Context -> SType -> TC ()
contextKinds env ctx st = forM_ ctx $ \(c, sts) -> forM_ (M.lookup c (envClasses env)) $ \ci ->
  forM_ (zip sts (clsKinds ci)) $ \case
    (STVar v, k) | v `elem` stypeVars st, k /= have -> throw
      ( "the class " ++ unqual c ++ " is over " ++ (if k == 0 then "types" else "type constructors") ++ ", and " ++ v
          ++ (if have == 0 then " is a type" else " takes " ++ show have ++ (if have == 1 then " type" else " types")) )
      where have = M.findWithDefault 0 v (stypeArities (envKinds env) st)
    _ -> pure ()

-- | The constraints of a context, over the given type variables. Each
-- constrains a type variable, as in Haskell 98; in a class with several
-- parameters, the one that chooses the instance (the others can be any
-- type, as in MonadState Int m).
contextPreds :: Env -> M.Map Name Type -> Context -> TC [Pred]
contextPreds env vars ctx = forM ctx $ \(c, sts) -> case M.lookup c (envClasses env) of
  Nothing -> do
    spelt <- gets (snd . stSpellings)
    throw ("unknown class: " ++ c ++ didYouMean c spelt)
  Just ci -> do
    unless (length sts == length (clsVars ci)) (throw (classArity c ci (length sts)))
    ts <- mapM (fromSType env vars) sts
    case ts !! clsKey ci of
      TVar _ -> pure (IsIn c ts)
      t -> throw ("a constraint is on a type variable, and this one is on " ++ prettyAtom t ++ ": " ++ showPred (IsIn c ts))

classArity :: Name -> ClassInfo -> Int -> String
classArity c ci n = "the class " ++ c ++ " takes " ++ show (length (clsVars ci)) ++ " type(s), and is given " ++ show n

-- | Refuses a type variable that a signature's forall leaves out, unless it
-- is one of those around it.
forallNames :: [Name] -> Context -> SType -> TC ()
forallNames around ctx st = case splitForall st of
  (Just vs, t) -> forM_ (take 1 (filter (`notElem` vs ++ around) (signatureVars ctx t))) (throw . unnamedByForall)
  _ -> pure ()

-- | The type variables a context mentions.
contextVars :: Context -> [Name]
contextVars ctx = nub (concatMap stypeVars (concatMap snd ctx))

-- Constructors ---------------------------------------------------------------------

lookupCon :: Env -> Name -> TC ConInfo
lookupCon env k = case M.lookup k (envCons env) of
  Just ci -> pure ci
  Nothing -> do
    spelt <- gets (fst . stSpellings)
    throw (maybe ("unknown constructor: " ++ k ++ didYouMean k [n | n <- spelt, conLike (reverse (takeWhile (/= '.') (reverse n)))]) tooBig (tupleArity k))
  where
    conLike = \case
      c : _ -> isUpper c || c == ':'
      [] -> False

tooBig :: Int -> String
tooBig n = "a tuple has at most " ++ show maxTuple ++ " elements, and this one has " ++ show n ++ ": use a record instead"

-- | Field types (lazy ones wrapped in Lazy) and result type, for given type arguments.
-- | A constructor's fields and result at these types: its type's
-- parameters, then (for one that hides types) what it hides.
conSig :: ConInfo -> [Type] -> ([Type], Type)
conSig ci targs = (map field (ciFields ci), TCon (ciType ci) (take (length (ciParams ci)) targs))
  where
    s = M.fromList (zip (ciParams ci ++ ciExists ci) targs)
    field (lz, t) = (if lz then tLazy else id) (substT s t)

-- Records ---------------------------------------------------------------------------
--
-- Fields are not functions: they live in their type, so two types can have a
-- field of the same name and neither takes a name from the program. Reading
-- a field (p.name) or updating it is only allowed when every constructor of
-- the type has it, so neither can fail at run time; building a record
-- requires every field.

-- | The field names of a constructor, in order; empty if declared without them.
conLabels :: Env -> Name -> ConInfo -> [Name]
conLabels env k ci = case M.lookup (ciType ci) (envRecords env) of
  Nothing -> []
  Just r ->
    let ls = sortOn fst [(i, l) | (l, (_, _, at)) <- M.toList (recFields r), (k', i) <- at, k' == k]
     in if length ls == length (ciFields ci) then map snd ls else []

-- | The record type of an expression of type t that has these fields. The
-- candidates are the record types with those fields visible here; when t is
-- not known yet and only one candidate exists, it is that one.
recordOf :: Env -> [Name] -> [Name] -> Type -> TC (Name, [Type], Record)
recordOf env labels cands t =
  zonkT t >>= \case
    t'@(TCon c args) | Just r <- M.lookup c (envRecords env), length args == length (recParams r) ->
      case filter (`M.notMember` recFields r) labels of
        (l : _) -> throw ("the type " ++ pretty t' ++ " has no field " ++ l)
        [] -> gets (S.member c . stOpened) >>= \opened -> case () of
         _
          | c `elem` cands || opened -> pure (c, args, r)
          | otherwise -> throw ("the fields of " ++ unqual c ++ " are not visible here: its module does not export its constructors")
    t'@(TMeta _) -> guess t'
    t'@(TApp _ _) -> guess t'
    t'@(TFun _ _) -> throw ("the type " ++ pretty t' ++ " has no field " ++ fields
                              ++ " (for composition, write f . g with spaces)")
    t' -> throw ("the type " ++ pretty t' ++ " has no field " ++ fields)
  where
    fields = intercalate ", " labels
    guess t' = case cands of
      [c] -> do
        let r = envRecords env M.! c
        args <- mapM (const fresh) (recParams r)
        unify t' (TCon c args)
        pure (c, args, r)
      [] -> throw ("no record type here has the field" ++ (if length labels > 1 then "s " else " ") ++ fields)
      cs -> throw ("the field " ++ fields ++ " belongs to " ++ intercalate " and " (map unqual cs)
                     ++ "; say which with a type annotation")

-- | A field that every constructor of the record has: its laziness, type
-- for these type arguments, and where it is in each constructor.
totalField :: Name -> [Type] -> Record -> Name -> TC (Bool, Type, [(Name, Int)])
totalField c args r l = do
  let (lz, ft, at) = recFields r M.! l
  case recCons r \\ map fst at of
    [] -> pure (lz, substT (M.fromList (zip (recParams r) args)) ft, at)
    (k : _) -> throw ("not every " ++ unqual c ++ " has the field " ++ l ++ ": " ++ unqual k
                        ++ " does not, so match on the constructor instead")

noRepeats :: String -> [Name] -> TC ()
noRepeats what ls = case [l | (i, l) <- zip [0 :: Int ..] ls, l `elem` take i ls] of
  (l : _) -> throw ("the field " ++ l ++ " is " ++ what ++ " twice")
  [] -> pure ()

-- | An expression whose value is needed now: a suspended one is forced.
inferStrict :: Env -> Expr -> TC (CExpr, Type)
inferStrict env x = do
  (c, t) <- infer env x
  zonkT t >>= \case
    TCon "Lazy" [i] -> pure (CForce c, i)
    t' -> pure (c, t')

-- | Whether reading or updating fields of a value of this type goes through
-- the fields' classes: its type is a variable, or is not known yet and
-- several record types have the fields. When only one has them, it is that
-- one.
throughClass :: Type -> [Name] -> Bool
throughClass t cands = case t of
  TVar _ -> True
  TMeta _ -> length cands > 1
  TApp _ _ -> length cands > 1
  _ -> False

-- | The record types that may be meant by fields, when the type they are read
-- of is not known: those whose constructors are visible here, or, if none of
-- them has the fields, those whose modules export them.
orOpened :: Env -> [Name] -> [Name] -> TC [Name]
orOpened env labels visible
  | not (null visible) = pure visible
  | otherwise = do
      opened <- gets stOpened
      pure [c | (c, r) <- M.toList (envRecords env), S.member c opened, all (`M.member` recFields r) labels]

inferField :: Env -> Expr -> Name -> [Name] -> TC (CExpr, Type)
inferField env x l visible = do
  cands <- orOpened env [l] visible
  (cx, tx) <- inferStrict env x
  tx' <- zonkT tx
  if throughClass tx' cands
    then do
      (cg, tg) <- inferVarRaw env (fieldGet l)
      a <- fresh
      unify tg (TFun tx' a)
      see l a (Just tx') []
      pure (CApp cg [cx], a)
    else do
      (c, t) <- inferFieldOf env cx tx' l cands
      (c, t) <$ see l t (Just tx') []

inferFieldOf :: Env -> CExpr -> Type -> Name -> [Name] -> TC (CExpr, Type)
inferFieldOf env cx tx l cands = do
  (c, args, r) <- recordOf env [l] cands tx
  (lz, t, at) <- totalField c args r l
  v <- uniq "field"
  let stored = if lz then tLazy t else t
  rows <- forM at $ \(k, i) -> do
    ci <- lookupCon env k
    let pats = [if j == i then CPVar v stored else CPWild | j <- [0 .. length (ciFields ci) - 1]]
    pure (CRow [CPCon k args pats] [] [(Nothing, CVar v (Inst [] []) stored)])
  let m = CMatch [cx] rows stored
  pure (if lz then (CForce m, t) else (m, t))

-- | @C { x = e, ... }@ is @C e ...@ with the fields in declaration order.
inferRecordCon :: Env -> Name -> [(Name, Expr)] -> TC (CExpr, Type)
inferRecordCon env k fs = do
  ci <- lookupCon env k
  let labels = conLabels env k ci
  noRepeats "given" (map fst fs)
  case [l | (l, _) <- fs, l `notElem` labels] of
    (l : _) -> throw ("the constructor " ++ unqual k ++ " has no field " ++ l)
    [] -> pure ()
  when (null labels && not (null (ciFields ci))) $
    throw ("the constructor " ++ unqual k ++ " has no field names; give its fields in order")
  case [l | l <- labels, l `notElem` map fst fs] of
    [] -> pure ()
    missing -> throw ("missing field" ++ (if length missing > 1 then "s " else " ") ++ intercalate ", " missing
                        ++ " in " ++ unqual k ++ ": every field must be given")
  infer env (foldl EApp (ECon k) [v | l <- labels, Just v <- [lookup l fs]])

-- | @r { x = v }@: one row per constructor, each rebuilding it with the new
-- values, which are computed once, before.
-- | r { f = v, ... }. As in Haskell 98, a type parameter that appears only in
-- the fields being replaced, in every constructor, can change: updating the
-- item of a Box Int with a string gives a Box String.
inferRecordUpd :: Env -> Expr -> [(Name, Expr)] -> [Name] -> TC (CExpr, Type)
inferRecordUpd env x fs visible = do
  noRepeats "changed" (map fst fs)
  cands <- orOpened env (map fst fs) visible
  (cx, tx) <- inferStrict env x
  tx' <- zonkT tx
  if throughClass tx' cands
    then do
      -- each new value is computed before the record is rebuilt
      news <- forM fs $ \(l, v) -> do
        (cs, ts) <- inferVarRaw env (fieldSet l)
        a <- fresh
        unify ts (TFun tx' (TFun a tx'))
        cv <- check env v a
        n <- uniq "new"
        pure (n, a, cv, cs)
      let rebuilt = foldl (\acc (n, a, _, cs) -> CApp cs [acc, CVar n (Inst [] []) a]) cx news
      pure (CLet [CBind n a 0 cv | (n, a, cv, _) <- news] rebuilt tx', tx')
    else inferRecordUpdOf env cx tx' fs cands

inferRecordUpdOf :: Env -> CExpr -> Type -> [(Name, Expr)] -> [Name] -> TC (CExpr, Type)
inferRecordUpdOf env cx tx fs cands = do
  (c, args, r) <- recordOf env (map fst fs) cands tx
  places <- forM fs $ \(l, _) -> (\(_, _, at) -> at) <$> totalField c args r l
  infos <- mapM (\k -> (,) k <$> lookupCon env k) (recCons r)
  let replacedAt = S.fromList (concat places)
      kept = S.fromList
        [ v | (k, ci) <- infos, (i, (_, ft)) <- zip [0 ..] (ciFields ci)
            , not (S.member (k, i) replacedAt), v <- tyVarsOf ft ]
  args' <- forM (zip (recParams r) args) $ \(p, a) -> if S.member p kept then pure a else fresh
  let ty' = TCon c args'
  news <- forM (zip fs places) $ \((l, v), at) -> do
    -- checked as if the update could change every parameter, then the kept
    -- ones are joined, so that a value of another type names the field
    free <- mapM (const fresh) args
    (lz, t, _) <- totalField c free r l
    let stored = if lz then tLazy t else t
    cv <- check env v stored
    let (_, raw, _) = recFields r M.! l
    forM_ (zip3 (recParams r) free args') $ \(p, f, a) -> when (p `elem` tyVarsOf raw) $
      unify f a `catchError` \_ -> do
        f' <- zonkT f
        a' <- zonkT a
        let keepers = [ l' | (l', (_, ft, at')) <- M.toList (recFields r)
                           , not (all (`S.member` replacedAt) at'), p `elem` tyVarsOf ft ]
            keep = case reverse keepers of
              [k] -> k ++ " keeps "
              k : ks -> L.intercalate ", " (reverse ks) ++ " and " ++ k ++ " keep "
              [] -> "the rest keeps "
        throw ("the update gives " ++ l ++ " the type " ++ pretty f' ++ ", but " ++ keep ++ unqual c
               ++ "'s " ++ pretty a' ++ ": a record update can change a type parameter only when "
               ++ "every field that uses it changes too")
    n <- uniq "new"
    pure (n, stored, cv, at)
  rows <- forM infos $ \(k, ci) -> do
    let (fts, _) = conSig ci args
        (fts', _) = conSig ci args'
        replaced = M.fromList [(i, CVar n (Inst [] []) t) | (n, t, _, at) <- news, (k', i) <- at, k' == k]
    olds <- forM (zip [0 :: Int ..] fts) $ \(i, ft) ->
      if M.member i replaced then pure (CPWild, Nothing) else do
        o <- uniq "old"
        pure (CPVar o ft, Just (CVar o (Inst [] []) ft))
    let argsE = [maybe (replaced M.! i) id old | (i, (_, old)) <- zip [0 ..] olds]
    pure (CRow [CPCon k args (map fst olds)] [] [(Nothing, CApp (CCon k args' (foldr TFun ty' fts')) argsE)])
  pure (CLet [CBind n t 0 cv | (n, t, cv, _) <- news] (CMatch [cx] rows ty') ty', ty')

-- Expressions ---------------------------------------------------------------------

extend :: Env -> [(Name, Type)] -> Env
extend env bs = env
  { envVars = foldr (\(n, t) -> M.insert n (Forall [] [] t, False)) (envVars env) bs
  , envLocal = foldr (S.insert . fst) (envLocal env) bs
  , envMono = map snd bs ++ envMono env
  , envCalls = foldr (M.delete . fst) (envCalls env) bs
  , envLocalSigs = foldr (M.delete . fst) (envLocalSigs env) bs }

litType :: Lit -> Type
litType (LInt _) = tInt
litType (LDouble _) = tDouble
litType (LChar _) = tChar
litType (LStr _) = tString

inferVarRaw :: Env -> Name -> TC (CExpr, Type)
inferVarRaw env x = inferVarAt env x []

-- | The type variables of a name's signature, in its order, with what each
-- is in the name's scheme; Nothing if it has no signature. Those of a method
-- are its class's and then its own, as in its scheme.
typeVariables :: Env -> Name -> Scheme -> Maybe [(Name, Type)]
typeVariables env x (Forall vs _ _)
  | Just order <- M.lookup x (envLocalSigs env) = Just order
  | S.member x (envLocal env) || M.member x (envCalls env) || S.member x (envUnsigned env) = Nothing
  | otherwise = Just [(v, TVar v) | v <- vs]

-- | A type argument, for a variable v of a name that takes k types: its type,
-- each _ in it a type to infer, or Nothing if it is only a _.
typeArgument :: Env -> String -> Name -> Int -> SType -> TC (Maybe Type)
typeArgument _ _ _ _ (STVar "_") = pure Nothing
typeArgument env name v k st0 = do
  st <- numbered st0
  open <- M.fromList <$> mapM (\w -> (,) w <$> fresh) [w | w@('?' : _) <- stypeVars st]
  t <- fromSType env (M.union open (envSigVars env)) st
  let have = case st of
        STCon d ts -> Just (M.findWithDefault 0 d (envTypes env) - length ts)
        STVar w -> Just (kindOf w)
        STApp (STVar w) ts | M.notMember w open -> Just (kindOf w - length ts)
        STApp _ _ -> Nothing
        _ -> Just 0
      kindOf w = M.findWithDefault 0 w (envSigKinds env)
      count n = show n ++ (if n == 1 then " type" else " types")
  forM_ have $ \h -> when (h /= k) $ throw $
    "the type variable " ++ v ++ " of " ++ name ++ (if k == 0 then " is a type" else " takes " ++ count k ++ ", as " ++ (if k == 1 then "Maybe" else "Either") ++ " does")
      ++ ", and " ++ prettyAtom t ++ (if h == 0 then " is a type" else if h < 0 then " is given too many" else " still takes " ++ count h)
  maybe (pure (Just t)) throw (kindErrorWith (envSigKinds env) env st)
  where
    numbered = \case
      STVar "_" -> STVar . ('?' :) . show <$> next
      STCon c ts -> STCon c <$> mapM numbered ts
      STFun a b -> STFun <$> numbered a <*> numbered b
      STApp h ts -> STApp <$> numbered h <*> mapM numbered ts
      t -> pure t

-- | What a type argument is given to, and the arguments, in order: f @a @b.
typeArgs :: Expr -> (Expr, [(Loc, SType)])
typeArgs = \case
  ELoc _ e | ETypeApp {} <- unLoc e -> typeArgs e
  ETypeApp e l t -> let (f, ts) = typeArgs e in (f, ts ++ [(l, t)])
  e -> (e, [])

-- | A name with type arguments, if it has any.
inferVarAt :: Env -> Name -> [(Loc, SType)] -> TC (CExpr, Type)
inferVarAt _ ('\0' : msg) _ = throw msg
inferVarAt env x _
  | x == runSTName, not (S.member x (envLocal env)) =
      throw "runST must be applied to its argument, as in runST (do ...) or runST $ do ...: \
            \Haskell gives it the type (forall s. ST s a) -> a, which no variable can have here"
inferVarAt env x tyArgs = case M.lookup x (envVars env) of
  -- a hole: its type is what the code around it says, reported once the
  -- definition it is in is checked (see reportHoles)
  Nothing | isHole x -> do
    t <- fresh
    l <- gets stLoc
    let locals = [(v, sc) | v <- S.toList (envLocal env), Just (sc, _) <- [M.lookup v (envVars env)], shownLocal v]
    see x t Nothing locals
    modify (\s -> s {stHoles = Hole l x t locals : stHoles s})
    pure (CVar x (Inst [] []) t, t)
  Nothing -> do
    spelt <- gets (fst . stSpellings)
    throw ("not in scope: " ++ x ++ didYouMean x (S.toList (envLocal env) ++ spelt))
  Just (sc@(Forall _ ps _), self) -> do
    when ("Debug.Trace." `L.isPrefixOf` x) (debugUse x)
    -- the fields a function needs: a type without them is reported with
    -- the function's type
    let needs = "\n\n" ++ unqual x ++ " needs it:\n\n    " ++ unqual x ++ " :: " ++ prettyScheme (envClasses env) sc
        fieldsNeeded = not (S.member x (envLocal env)) && '%' `notElem` x && any (\(IsIn c _) -> isJust (fieldOf c)) ps
    (t, targs, ds) <- (if fieldsNeeded then withArg (Just needs) else id) $ case (typeVariables env x sc, tyArgs) of
      (Just order, _) -> instantiateAt env (asWritten x) order tyArgs (typeArgument env (asWritten x)) sc
      (Nothing, (l, _) : _) -> withLoc l $ throw
        (asWritten x ++ " has no signature, and a type argument is for a type variable of one: give " ++ asWritten x
          ++ " a signature, or write the type with ::")
      (Nothing, []) -> instantiate sc
    see x t Nothing []
    when (x `S.member` droppers && not (S.member x (envLocal env))) $ do
      l <- gets stLoc
      let Forall vs _ st = sc
      forM_ [a | (v, a) <- zip vs targs, length (filter (== v) (tyVarsOf st)) == 1] $ \a ->
        modify (\s -> s {stDropped = (l, Right x, a) : stDropped s})
    case M.lookup x (envCalls env) of
      -- a local function moved to the top, called with the variables it uses
      Just (lifted, passed) ->
        let ft = foldr (TFun . snd) t passed
            f = CVar lifted (Inst targs ds) ft
         in pure (if null passed then f else CApp f [CVar a (Inst [] []) at | (a, at) <- passed], t)
      Nothing -> pure (CVar x (if self then SelfGroup else Inst targs ds) t, t)

-- | A name as it is written before its arguments: (+) for an operator.
asWritten :: Name -> String
asWritten x
  | not (null n), all (`elem` ("!#$%&*+./<=>?@\\^|-~:" :: String)) n = "(" ++ n ++ ")"
  | otherwise = n
  where n = unqual x

-- | A constructor, with type arguments if it has any.
inferConAt :: Env -> Name -> [(Loc, SType)] -> TC (CExpr, Type)
inferConAt env k tyArgs = do
  ci <- lookupCon env k
  let vs = ciParams ci ++ ciExists ci
      (fs, r) = conSig ci (map TVar vs)
      sc = Forall vs (ciContext ci) (foldr TFun r fs)
  -- what a constructor says of the types it hides must hold where a value
  -- is made; nothing is kept in the value, since every type the program
  -- hides there is known when it is compiled (see Hago.Specialize)
  (t, targs, _) <- instantiateAt env (asWritten k) [(v, TVar v) | v <- ciOrder ci] tyArgs (typeArgument env (asWritten k)) sc
  see k t Nothing []
  pure (CCon k targs t, t)

infer :: Env -> Expr -> TC (CExpr, Type)
infer env e = case e of
  ELoc l x -> withLoc l (infer env x)
  ETypeApp {} -> case typeArgs e of
    (f, args) | EVar x <- unLoc f -> atLoc (firstLoc f) (inferVarAt env x args) >>= forced
              | ECon k <- unLoc f -> atLoc (firstLoc f) (inferConAt env k args)
    (f, (l, _) : _) | EApp {} <- unLoc f -> withLoc l $ throw
      "a type argument goes right after the name it is for, before the other arguments, as in f @Int x"
    (_, args) -> atLoc (fst <$> listToMaybe args) $ throw
      "a type argument is for a name that has a signature, or a constructor, as in read @Int; write the type of something else with ::"
  EVar x -> inferVarRaw env x >>= forced
  ECon k -> inferConAt env k []
  ELit (LInt n) -> do
    t <- fresh
    d <- newHole (IsIn "Num" [t])
    bigLiteral n t
    pure (CNum n t d, t)
  ELit (LDouble x) -> do
    t <- fresh
    d <- literalHole (IsIn "Fractional" [t])
    pure (CFrac x t d, t)
  ELit l -> pure (CLit l, litType l)
  EApp {} -> inferApp env Nothing e
  EDo ss -> do
    m <- fresh
    d <- newHole (IsIn "Monad" [m])
    (r, cs) <- doStmts env m ss
    pure (CDo m d r cs, tApp m r)
  EAnn x st -> do
    vs <- mapM (\v -> (,) v <$> fresh) (stypeVars st)
    t <- fromSType env (M.fromList vs) st
    before <- waitingHoles
    c <- check env x t
    checkSigVars env "this type annotation" before vs []
    pure (c, t)
  EField x l cands -> inferField env x l cands
  ERecCon k fs -> inferRecordCon env k fs
  ERecUpd x fs cands -> inferRecordUpd env x fs cands
  _ -> do
    t <- fresh
    c <- check env e t
    pure (c, t)
  where
    forced (c, t) = zonkT t >>= \case
      TCon "Lazy" [i] -> pure (CForce c, i)
      _ -> pure (c, t)

-- | An integer literal too big for an Int must turn out to be of a type that
-- holds it: kept to be looked at once the types are known.
bigLiteral :: Integer -> Type -> TC ()
bigLiteral n t = when (n > toInteger (maxBound :: Int) || n < toInteger (minBound :: Int)) $ do
  l <- gets stLoc
  modify (\s -> s {stBigLiterals = (l, t, n) : stBigLiterals s})

-- | The integer types of a fixed size, with the least and the greatest of
-- each.
sizedRanges :: [(Name, (Integer, Integer))]
sizedRanges = ("Int", signed 64) : ("Data.Word.Word", unsigned 64)
    : concat [[("Data.Int.Int" ++ show b, signed b), ("Data.Word.Word" ++ show b, unsigned b)] | b <- [8, 16, 32, 64]]
  where
    signed b = (-(2 ^ (b - 1)), 2 ^ (b - 1) - 1)
    unsigned b = (0, 2 ^ b - 1)
    signed, unsigned :: Int -> (Integer, Integer)

-- | An application, and the type expected of it when it is known: the
-- result is unified with it before the lambda arguments are checked, so
-- they see what it fixes.
inferApp :: Env -> Maybe Type -> Expr -> TC (CExpr, Type)
inferApp env expected e = do
  let (f, args) = spine e
  case (unLoc f, args) of
    -- f $ x is f x: a Lazy parameter of f stays lazy
    (EVar "$", g : x : rest) | not (S.member "$" (envLocal env)) -> inferApp env expected (foldl EApp (EApp g x) rest)
    -- and so is x |> f, which fusion and inlining then see as a call
    (EVar "|>", x : g : rest) | not (S.member "|>" (envLocal env)) -> inferApp env expected (foldl EApp (EApp g x) rest)
    -- unwords and unlines of a list written out are its elements joined
    -- with ++, which makes no list: four times as fast, and the same, since
    -- they compute every element, in order
    (EVar n, [lst]) | n `elem` ["unwords", "unlines"], not (S.member n (envLocal env)), not (S.member "++" (envLocal env))
                    , Just items@(_ : _) <- writtenList lst -> do
        k <- next
        infer env (joinedWith ("%join" ++ show k ++ "_") (if n == "unwords" then " " else "\n") (n == "unlines") items)
    -- error "..." says where it is written, which a failure reports
    -- and so does Debug.Trace's todo, an error that says TODO:
    (EVar n, msg : rest) | n `elem` ["error", todoName], not (S.member n (envLocal env)), Just (file, line, col) <- firstLoc f -> do
      when (n == todoName) (atLoc (firstLoc f) (debugUse n))
      r <- fresh
      cmsg <- check env (if n == todoName then EApp (EApp (EVar "++") (ELit (LStr "TODO: "))) msg else msg) tString
      let c = CApp (CVar "errorAt" (Inst [r] []) (tString ~> tString ~> r)) [CLit (LStr (file ++ ":" ++ show line ++ ":" ++ show col)), cmsg]
      if null rest then pure (c, r) else applyTo c r rest
    -- runST's argument is its own: an error inside it says so, and not
    -- which argument of the function around it the runST is
    (EVar n, a : rest) | n == runSTName, not (S.member n (envLocal env)) -> do
      let note = "\n\nThis is the argument of runST:\n\n    runST :: (forall s. ST s a) -> a"
      (c, t) <- atLoc (firstLoc f) $ withArg (Just note) (inferRunST env a) `catchError` \(TcErr l cs m kept) ->
        throwError (TcErr l cs (if "type mismatch" `L.isPrefixOf` m then inArgument note m else m) kept)
      if null rest then pure (c, t) else applyTo c t rest
    -- error, todo and runST with the type of their result: error @Int "..."
    (ETypeApp g l st, a : rest) | EVar n <- unLoc g, n `elem` ["error", todoName, runSTName], not (S.member n (envLocal env)) -> do
      (c, t) <- inferApp env Nothing (EApp g a)
      withLoc l (typeArgument env (unqual n) "a" 0 st >>= mapM_ (unify t))
      if null rest then pure (c, t) else applyTo c t rest
    _ -> do
      (cf, tf) <- infer env f
      applyTo cf tf args
  where
    applyTo cf tf args = do
      (slots, tr) <- walk (0 :: Int) tf args
      when (any isLeftSlot slots) $ do
        forM_ expected $ \ex -> do
          tr' <- zonkT tr
          ex' <- zonkT ex
          unless (lazyMismatch tr' ex' || isLazy tr' || isLazy ex') (unify tr' ex')
        improve env
      cargs <- forM (zip [0 ..] slots) $ \(i, slot) -> either (\(a, p) -> argument i (check env a p)) pure slot
      pure (CApp cf cargs, tr)
    -- a mismatch in an argument of a function of the program's or a
    -- library's says which argument, and the function's type
    -- (and so does a constraint that arises in it and cannot hold, though it
    -- is solved later: see withArg)
    argument :: Int -> TC a -> TC a
    argument i act = case unLoc (fst (typeArgs (fst (spine e)))) of
      EVar n | not (S.member n (envLocal env)), '%' `notElem` n, Just (sc0, _) <- M.lookup n (envVars env) -> do
        -- of one being inferred, what is known by now
        sc <- case sc0 of
          Forall [] [] known -> Forall [] [] <$> zonkT known
          _ -> pure sc0
        let name = unqual n
            operator = not (null name) && all (`elem` ("!#$%&*+./<=>?@\\^|-~:" :: String)) name
            which
              | operator && length (snd (spine e)) == 2 = (if i == 0 then "the left side of " else "the right side of ") ++ name
              | otherwise = "the " ++ ordinal i ++ " argument of " ++ name
            note = "\n\nThis is " ++ which ++ ":\n\n    " ++ (if operator then "(" ++ name ++ ")" else name)
              ++ " :: " ++ prettyScheme (envClasses env) sc
        withArg (Just note) act `catchError` \(TcErr l cs m kept) ->
              throwError (TcErr l cs (if "type mismatch" `L.isPrefixOf` m then inArgument note (stringInstead n m) else m) kept)
      _ -> withArg Nothing act
    spine (EApp g a) = let (h, as) = spine g in (h, as ++ [a])
    spine x = (x, [])
    -- A lambda argument is checked after the other arguments, so in
    -- map (.name) people the type of people says which name is meant, and
    -- after the result type, so in get >>= \n -> ... the state's type is
    -- known.
    walk _ t [] = pure ([], t)
    walk i t (a : as) = do
      (p, r) <- splitArrow t
      slot <- if isLam a then pure (Left (a, p)) else Right <$> argument i (check env a p)
      (rest, tr) <- walk (i + 1) r as
      pure (slot : rest, tr)
    isLeftSlot = either (const True) (const False)
    isLam = \case
      ELoc _ x -> isLam x
      ELam _ _ -> True
      ELamCases _ -> True
      _ -> False

-- | Of a list's function given a String, the hint names Data.String's of
-- the same name, which is what was meant more often than unpack.
stringInstead :: Name -> String -> String
stringInstead n m
  | Just rest <- L.stripPrefix generic (dropTo m), modl `elem` ["", "Prelude", "Data.List", "Data.Foldable"]
  , name `elem` stringNames =
      take (length m - length (dropTo m)) m
        ++ "a String is not a list: Data.String has " ++ name ++ " for it, as S." ++ name
        ++ ", with import qualified Data.String as S; unpack turns a String into a [Char]." ++ rest
  | otherwise = m
  where
    name = unqual n
    modl = take (length n - length name - 1) n
    generic = "a String is not a list: unpack turns it into a [Char], and pack turns one back; Data.String has its functions, as S.uncons and S.length."
    dropTo t = case t of
      [] -> []
      _ | generic `L.isPrefixOf` t -> t
      _ : more -> dropTo more
    stringNames =
      [ "uncons", "null", "length", "elem", "isPrefixOf", "isSuffixOf", "isInfixOf", "stripPrefix", "stripSuffix"
      , "reverse", "replicate", "span", "break", "takeWhile", "dropWhile", "dropWhileEnd", "take", "drop"
      , "map", "filter", "any", "all" ]

-- | The elements of a list written out, [a, b, c], or of one written with
-- (:) down to [].
writtenList :: Expr -> Maybe [Expr]
writtenList e = case unLoc e of
  ECon "[]" -> Just []
  EApp f t | EApp c x <- unLoc f, ECon ":" <- unLoc c -> (x :) <$> writtenList t
  _ -> Nothing

-- | Strings joined with a separator between them, and after the last one too
-- if it ends them, as unlines does: a let of each element, in order, checked
-- as a String where it is written, and then the joins of the names, so that
-- an error in an element is of the element and not of a ++ nobody wrote.
joinedWith :: String -> String -> Bool -> [Expr] -> Expr
joinedWith prefix sep ends items = foldr bind (go names) (zip names items)
  where
    names = [prefix ++ show i | i <- [0 .. length items - 1]]
    bind (v, x) body = ELet [DBind v [Clause [] (Rhs [(Nothing, asString x)] [])]] body
    go = \case
      [v] | ends -> plus (EVar v) (ELit (LStr sep))
          | otherwise -> EVar v
      v : rest -> plus (EVar v) (plus (ELit (LStr sep)) (go rest))
      [] -> ELit (LStr "")
    plus a b = EApp (EApp (EVar "++") a) b
    asString x = case x of
      ELoc l inner -> ELoc l (EAnn inner (STCon "String" []))
      _ -> EAnn x (STCon "String" [])

-- | A use of Debug.Trace, outside it, kept for the warning that it is left
-- in the program.
debugUse :: Name -> TC ()
debugUse x = do
  m <- gets stModule
  l <- gets stLoc
  case l of
    Just here | m /= "Debug.Trace" -> modify (\s -> s {stDebug = (here, unqual x) : stDebug s})
    _ -> pure ()

-- | _, and a name that starts with _ and is not defined, are holes.
isHole :: Name -> Bool
isHole x = x == "_" || ("_" `L.isPrefixOf` x && length x > 1 && all (\c -> isAlphaNum c || c `elem` "_'") (drop 1 x))

-- | The local variables a hole shows: not those the compiler makes.
shownLocal :: Name -> Bool
shownLocal v = not ("_" `L.isPrefixOf` v) && all (`notElem` "#%") v

-- | The holes of the definition just checked, each an error with its type,
-- what is in scope there, and what fits. They are kept, and checking goes
-- on, so the holes of every definition are reported together once the
-- module is checked (see typecheckModule).
reportHoles :: Env -> [Name] -> TC ()
reportHoles env defining = do
  holes <- gets (reverse . stHoles)
  modify (\s -> s {stHoles = []})
  forM_ holes $ \(Hole l x t locals) -> do
    t' <- zonkT t
    locals' <- forM locals $ \(v, Forall vs ps lt) -> (\lt' -> (v, Forall vs ps lt')) <$> zonkT lt
    fits <- fitsFor env defining t' locals'
    -- the types not known yet, named a, b, c... apart from those written
    let named = nameMetas (t' : [lt | (_, Forall _ _ lt) <- locals'])
        shown (Forall _ ps ty) = contextText named ps ++ pretty (named ty)
        inScope = case locals' of
          [] -> ""
          _ -> "\n\nIn scope here:\n\n" ++ L.intercalate "\n" ["    " ++ v ++ " :: " ++ shown sc | (v, sc) <- L.sortOn fst locals']
        fitting = case fits of
          [] -> ""
          _ -> "\n\nWhat fits:\n\n" ++ L.intercalate "\n" ["    " ++ f | f <- fits]
    within <- gets (reverse . stIn)
    here <- gets stLoc
    let report = TcErr (maybe here Just l) within ("hole: " ++ x ++ " :: " ++ pretty (named t') ++ inScope ++ fitting) (Kept [] [])
    modify (\s -> s {stReports = report : stReports s})
  reportLost

-- | What went wrong and is looked at by nothing: a line of a do that is not
-- the last, or an action given to mapM_ and its kind, that gives an Either.
-- A failure is a value here, and nobody would know of this one. To ignore it
-- is to say so, with _ <- or void.
reportLost :: TC ()
reportLost = do
  dropped <- gets (reverse . stDropped)
  modify (\s -> s {stDropped = []})
  forM_ dropped $ \(l, by, t) -> zonkT t >>= \case
    t'@(TCon "Either" [_, r]) -> do
      within <- gets (reverse . stIn)
      here <- gets stLoc
      let gives = pretty (nameMetas [t'] t')
          nothing = case r of
            TCon "()" [] -> True
            _ -> False
          said = case by of
            Left it -> "what this line gives is lost, and it may say what went wrong: it is an " ++ gives
              ++ "\n\nHint: look at it, as in\n\n    " ++ it ++ " >>= \\case\n      Left e -> ...\n      Right " ++ (if nothing then "()" else "x") ++ " -> ...\n\n"
              ++ "or, where it does not matter, say so: _ <- " ++ it
            Right f -> asWritten f ++ " leaves out what its action gives, which may say what went wrong: it is an " ++ gives
              ++ "\n\nHint: " ++ (case lookup (unqual f) [("mapM_", "mapM"), ("forM_", "forM"), ("for_", "for"), ("traverse_", "traverse"), ("sequence_", "sequence"), ("sequenceA_", "sequenceA"), ("replicateM_", "replicateM"), ("zipWithM_", "zipWithM"), ("mapConcurrently_", "mapConcurrently"), ("forConcurrently_", "forConcurrently")] of
                    Just g -> g ++ " gives them all, or look at each in the action; "
                    Nothing -> "look at it with >>=; ")
              ++ "where it does not matter, say so with void, of Control.Monad"
      modify (\s -> s {stReports = TcErr (maybe here Just l) within said (Kept [] []) : stReports s})
    _ -> pure ()

-- | The library's functions that leave out what an action gives, of a type
-- variable that their signature has only there.
droppers :: S.Set Name
droppers = S.fromList
  ([">>", "*>", "<*", "mapM_", "forM_", "for_", "traverse_", "sequence_", "sequenceA_", "forever"]
    ++ ["Control.Monad.replicateM_", "Control.Monad.zipWithM_", "Control.Concurrent.Async.mapConcurrently_", "Control.Concurrent.Async.forConcurrently_"])

-- | What has a hole's type: local variables, then the definitions of the
-- module and of the Prelude that can be written as they are, the shortest
-- first. Each is tried, and what trying it changed undone. A hole whose
-- type is not known at all is not given any.
fitsFor :: Env -> [Name] -> Type -> [(Name, Scheme)] -> TC [String]
fitsFor env defining t locals
  | not (known t) = pure []
  | otherwise = do
    spelt <- gets (S.fromList . fst . stSpellings)
    m <- gets stModule
    -- not the definition being checked, nor the Prelude's own helpers
    -- (prim..., goPi), nor what has every type (undefined)
    let globals = [ (unqual n, sc) | (n, (sc@(Forall _ ps st), self)) <- M.toList (envVars env), not self, n `notElem` defining, not (S.member n (envLocal env))
                  , let u = unqual n, S.member u spelt, n == u || n == m ++ "." ++ u
                  , shownLocal u, not ("prim" `L.isPrefixOf` u), not (helper u), not (null ps && bare st) ]
    localFits <- filterM (fits . snd) locals
    globalFits <- filterM (fits . snd) (L.sortOn (\(n, _) -> (length n, n)) globals)
    pure (take 8 (L.nub [operatorName v | (v, _) <- localFits ++ globalFits]))
  where
    helper u = case u of
      'g' : 'o' : c : _ -> isUpper c
      _ -> False
    bare = \case
      TVar _ -> True
      _ -> False
    operatorName v = if all (`elem` ("!#$%&*+./<=>?@\\^|-~:" :: String)) v then "(" ++ v ++ ")" else v
    fits sc = do
      saved <- get
      ok <- (do
        before <- gets (length . stWanted)
        (it, _, _) <- instantiate sc
        unify it t
        -- what fits is as general as the hole: it fixes none of what the
        -- hole's type leaves open
        open <- mapM (zonkT . TMeta) (metas t)
        let general = all isMeta open && length (L.nub open) == length open
        wanted <- gets stWanted
        let new = take (length wanted - before) wanted
        -- its constraints at known types must have instances
        (general &&) . and <$> forM [p | (_, p, _) <- new] (\(IsIn c ts) -> do
          ts' <- mapM zonkT ts
          let p = IsIn c ts'
          pure (if any isRigid ts' then any ((== p) . fst) (envGivens env)
                else case keyOf env p of
                  TMeta _ -> True
                  _ -> not (null (candidates env p)))))
        `catchError` \_ -> pure False
      put saved
      pure ok
    isRigid = \case
      TVar _ -> True
      _ -> False
    isMeta = \case
      TMeta _ -> True
      _ -> False
    -- something of the type is known: a constructor or a function
    known = \case
      TCon _ _ -> True
      TFun _ _ -> True
      TVar _ -> True
      TApp f a -> known f || known a
      _ -> False

-- | Debug.Trace's todo, which says where it is written, as error does.
todoName :: Name
todoName = "Debug.Trace.todo"

-- | runST, from Control.Monad.ST, and ST, which its argument has.
runSTName, stName :: Name
runSTName = "Control.Monad.ST.runST"
stName = "Control.Monad.ST.Unsafe.ST"

-- | @runST m@. Haskell gives runST the type @(forall s. ST s a) -> a@, which
-- Hago's types cannot write, so it has a rule of its own, as GHC once had:
-- m is checked against @ST s a@ for a new rigid s, which may appear neither
-- in a (the result would be a structure of the computation's state, used
-- after it has ended) nor in the types of the variables m uses from
-- outside (a structure of another computation). Each runST thus has a state
-- of its own, nothing it makes outlives it, and it is a pure function of
-- what it uses. The state is a type variable no program can write; once the
-- module is checked it becomes (), since an ST action is an IO action at
-- run time.
inferRunST :: Env -> Expr -> TC (CExpr, Type)
inferRunST env m = do
  (sc, _) <- maybe (throw ("not in scope: " ++ runSTName)) pure (M.lookup runSTName (envVars env))
  (t, targs, ds) <- instantiate sc
  k <- next
  let sk = "s#" ++ show k
      shown = pretty . substTV (M.singleton sk (TVar "s"))
  (p, r) <- splitArrow t
  zonkT p >>= \case
    TCon c [s, _] | c == stName -> unify s (TVar sk)
    _ -> throw "runST must have the type ST s a -> a"
  -- the state is s' when the argument does not fit it, since the argument
  -- has a state of its own, often s
  cm <- check env m p `catchError` \(TcErr l cs msg kept) ->
    throwError (TcErr l cs (if sk `L.isInfixOf` msg
      then otherStates (replaceAll sk "s'" msg) ++ (if hint `L.isInfixOf` msg then "" else "\n\n" ++ hint)
      else msg) kept)
  improve env
  r' <- zonkT r
  when (sk `elem` tyVarsOf r') $
    throw ("runST's result has the type " ++ shown r' ++ ", which mentions its state s: \
           \what is made inside runST cannot be used outside it, so return what it holds instead \
           \(readSTRef, freeze)")
  outside <- forM [(n, ty) | n <- S.toList (envLocal env), Just (Forall _ _ ty, _) <- [M.lookup n (envVars env)]] $ \(n, ty) -> (,) n <$> zonkT ty
  mono <- mapM zonkT (envMono env)
  -- the variable the state reached first has the smallest type
  case sortOn (length . shown . snd) [(n, ty) | (n, ty) <- outside, sk `elem` tyVarsOf ty] of
    (n, ty) : _ -> throw ("runST's argument uses " ++ unqual n ++ ", of type " ++ shown ty ++ ", which \
                          \mentions the state s of its computation: each runST has a state of its own, so a \
                          \structure made outside it cannot be used inside")
    [] | any ((sk `elem`) . tyVarsOf) mono ->
           throw "runST's argument uses a variable from outside whose type mentions the state s of its \
                 \computation: each runST has a state of its own"
       | otherwise -> pure ()
  pure (CApp (CVar runSTName (Inst targs ds) t) [cm], r)
  where
    hint = "runST's argument must work for a state of its own, s' here, which nothing outside the runST knows"
    replaceAll old new str = case str of
      [] -> []
      _ | old `L.isPrefixOf` str -> new ++ replaceAll old new (drop (length old) str)
      ch : rest -> ch : replaceAll old new rest
    -- the state of an enclosing runST
    otherStates str = case str of
      [] -> []
      's' : '#' : rest@(d : _) | d >= '0' && d <= '9' -> 's' : otherStates (dropWhile (\c -> c >= '0' && c <= '9') rest)
      ch : rest -> ch : otherStates rest

-- | The rigid state of a runST (see 'inferRunST'), once its module is
-- checked: (), as nothing at run time depends on it.
eraseSkolems :: Type -> Type
eraseSkolems = \case
  TVar v | '#' `elem` v -> tUnit
  TCon c ts -> TCon c (map eraseSkolems ts)
  TFun a b -> TFun (eraseSkolems a) (eraseSkolems b)
  TApp f x -> tApp (eraseSkolems f) (eraseSkolems x)
  t -> t

splitArrow :: Type -> TC (Type, Type)
splitArrow t =
  zonkT t >>= \case
    TFun p r -> pure (p, r)
    t' -> do
      p <- fresh
      r <- fresh
      unify t' (TFun p r)
      pure (p, r)

check :: Env -> Expr -> Type -> TC CExpr
check env e expected = do
  ex <- zonkT expected
  case (e, ex) of
    (ELoc l x, _) -> withLoc l (check env x expected)
    (_, TCon "Lazy" [inner]) -> case e of
      EVar x -> do
        (c, t) <- inferVarRaw env x
        zonkT t >>= \case
          t'@(TCon "Lazy" _) -> unify t' ex >> pure c
          t' -> unify t' inner >> pure (CDelay inner c)
      _ -> CDelay inner <$> check env e inner
    (ELam ps body, _) -> checkLam env ps body ex
    (ELamCases cs, _) -> snd <$> tcClauses env cs ex
    (EApp {}, _) -> do
      (c, t) <- inferApp env (Just ex) e
      adapt c t ex
    -- the monad is known before the statements are checked
    (EDo ss, _) | Just m <- monadOf ex -> do
      d <- newHole (IsIn "Monad" [m])
      (r, cs) <- doStmts env m ss
      unify (tApp m r) ex
      pure (CDo m d r cs)
    (EIf c a b, _) -> CIf <$> check env c tBool <*> check env a ex <*> check env b ex <*> pure ex
    (ECase s alts, _) -> do
      -- the alternatives of a case the program writes; those the parser
      -- makes, of a pattern guard or a list comprehension, have no place
      -- (see 'checkRhs')
      let several = length alts > 1 && and [isJust (firstLoc p) | Alt p _ <- alts]
      (cs, ts) <- infer env s
      case alts of
        [_, Alt PWild _] -> sameAsBefore (firstLoc s) [("", ts)]
        _ -> pure ()
      known <- all (null . metas) <$> mapM zonkT [ex, ts]
      rows <- fmap concat . forM alts $ \(Alt p r) -> apart (known && several) $ do
        envP <- withPatSigs env [p]
        ((cp, _), (binds, guards)) <- withHidden envP (checkPat envP p ts) (\env' (_, bs) -> checkRhs several (extend env' bs) r ex) ex
        pure (CRow [cp] binds guards)
      -- a pattern binding and a pattern bound with <- are cases too
      let what = case s of
            EVar n
              | "_pb" `isPrefixOf` n -> "the pattern on the left of = does not match every value"
              | n == "_pat" -> "the pattern on the left of <- does not match every value"
            _ -> "this case does not cover every value"
          desugared = case s of
            EVar n -> "_pb" `isPrefixOf` n || n == "_pat"
            _ -> False
      sub <- gets stSub
      let noValues = case zonk sub ts of
            TCon c _ | Just r <- M.lookup c (envRecords env) -> null (recCons r)
            _ -> False
      unless (null alts && noValues) $ (if desugared then atLoc (firstLoc alts) else id) $
        if desugared
          then coveredOr env what "match it with case instead, to say what happens with the others" rows 1
          else covered env what rows 1
      pure (CMatch [cs] rows ex)
    (ELet ds b, _) -> do
      (env', binds) <- localBinds env ds
      sameAsBefore (firstLoc ds) [(n, t) | CBind n t _ _ <- binds]
      cb <- check env' b ex
      pure (CLet binds cb ex)
    _ -> do
      (c, t) <- infer env e
      adapt c t ex

-- | The qualifiers of a guard are in the program twice, in its condition and
-- around its body (see guardOf in Hago.Parser), and are checked twice, but
-- are the same: what the types of one leave open the other fixes, so that n
-- in | Just n <- read s = n has the body's type, and one that only a
-- condition after it uses has the condition's. Given where a qualifier is,
-- and the types of what it matches or defines. The types a constructor's
-- pattern hides are new each time, so a part that is one is left alone.
sameAsBefore :: Maybe Loc -> [(Name, Type)] -> TC ()
sameAsBefore at ts = forM_ at $ \l -> do
  before <- gets (M.lookup l . stQualifiers)
  case before of
    Nothing -> modify (\s -> s {stQualifiers = M.insert l ts (stQualifiers s)})
    Just us -> forM_ [(t, u) | (n, t) <- ts, Just u <- [lookup n us]] (uncurry same)
  where
    same t0 u0 = do
      t <- zonkT t0
      u <- zonkT u0
      case (t, u) of
        _ | not (any isHiddenVar (concatMap tyVarsOf [t, u])) -> unify t u
        (TCon _ xs, TCon _ ys) -> zipWithM_ same xs ys
        (TFun a b, TFun c d) -> same a c >> same b d
        (TApp f x, TApp g y) -> same f g >> same x y
        _ -> pure ()

-- | The monad of a known type m a.
monadOf :: Type -> Maybe Type
monadOf = \case
  TCon k ts@(_ : _) | k /= "Lazy" -> Just (TCon k (init ts))
  TApp f _ -> Just f
  TFun a _ -> Just (TCon "->" [a])
  _ -> Nothing

-- | Unifies the inferred type with the expected one. When both are function
-- types that differ only in which parameters are Lazy, wraps the function
-- instead, forcing or suspending those arguments: this is what lets a strict
-- function such as @insert@ be passed to @foldr@. A parameter whose type is
-- still unknown, on either side, is taken strict, so a type variable never
-- stands for @Lazy t@ just because a function was passed: in @liftA2 (:)@ the
-- list is a plain list, and in @foldr (+) 0@ the sum is a number.
adapt :: CExpr -> Type -> Type -> TC CExpr
adapt c actual expected = do
  a <- zonkT actual
  x <- zonkT expected
  if not (lazyMismatch a x)
    then unify a x >> pure c
    else do
      (params, args, r) <- go (0 :: Int) a x
      pure (CLam params r (CApp c args))
  where
    go i a0 x0 = do
      a <- zonkT a0
      x <- zonkT x0
      case (a, x) of
        (TFun aq ar, TFun xp xr) -> do
          let n = "_adapt" ++ show i
              var = CVar n (Inst [] []) xp
          arg <- case (aq, xp) of
            (TCon "Lazy" _, TCon "Lazy" _) -> unify aq xp >> pure var
            (_, TCon "Lazy" [inner]) -> unify aq inner >> pure (CForce var)
            (TCon "Lazy" [inner], _) -> unify inner xp >> pure (CDelay xp var)
            _ -> unify aq xp >> pure var
          ar' <- zonkT ar
          xr' <- zonkT xr
          if resultMismatch ar' xr'
            then do
              (ps, as, r) <- go (i + 1) ar' xr'
              pure ((n, xp) : ps, arg : as, r)
            else unify ar' xr' >> pure ([(n, xp)], [arg], xr')
        (TFun _ _, TMeta _) -> do
          p <- fresh
          r <- fresh
          unify x (TFun p r)
          go i a (TFun p r)
        (TMeta _, TFun _ _) -> do
          p <- fresh
          r <- fresh
          unify a (TFun p r)
          go i (TFun p r) x
        _ -> error "adapt: not a function"

-- | Whether a function must be wrapped to be used at the expected type.
lazyMismatch :: Type -> Type -> Bool
lazyMismatch (TFun a r1) (TFun x r2) = isLazy a /= isLazy x || resultMismatch r1 r2
lazyMismatch _ _ = False

-- | The same, for what is left after some parameters, where an unknown type
-- will be a function with strict parameters.
resultMismatch :: Type -> Type -> Bool
resultMismatch f@(TFun _ _) (TMeta _) = lazyParams f
resultMismatch (TMeta _) f@(TFun _ _) = lazyParams f
resultMismatch a x = lazyMismatch a x

lazyParams :: Type -> Bool
lazyParams (TFun p r) = isLazy p || lazyParams r
lazyParams _ = False

isLazy :: Type -> Bool
isLazy (TCon "Lazy" _) = True
isLazy _ = False

checkLam :: Env -> [Pat] -> Expr -> Type -> TC CExpr
checkLam env0 ps body ex = do
  env <- withPatSigs env0 ps
  (params, toMatch, bs, r) <- go env (0 :: Int) ps ex
  cbody <- check (extend env bs) body r
  let row = CRow [p | (_, _, p) <- toMatch] [] [(Nothing, cbody)]
      core = case toMatch of
        [] -> cbody
        _ -> CMatch [CVar n (Inst [] []) t | (n, t, _) <- toMatch] [row] r
  atLoc (firstLoc ps) $
    coveredOr env "the lambda's patterns do not match every value" "match its argument with case instead, to say what happens with the others" [row] (length toMatch)
  pure (CLam params r core)
  where
    go _ _ [] t = pure ([], [], [], t)
    go env i (p : rest) t = do
      (pt, rt) <- splitArrow t
      (params, toMatch, bs, r) <- go env (i + 1) rest rt
      case unLocP p of
        PSig q st | PVar x <- unLocP q -> do
          atLoc (firstLoc p) (patSig env st pt)
          atLoc (firstLoc q) (see x pt Nothing [])
          pure ((x, pt) : params, toMatch, (x, pt) : bs, r)
        PVar x -> do
          atLoc (firstLoc p) (see x pt Nothing [])
          pure ((x, pt) : params, toMatch, (x, pt) : bs, r)
        _ -> do
          let n = "_lam" ++ show i
          (cp, pbs) <- checkPat env p pt
          pure ((n, pt) : params, (n, pt, cp) : toMatch, pbs ++ bs, r)

checkPat :: Env -> Pat -> Type -> TC (CPat, [(Name, Type)])
checkPat env p t = do
  t' <- zonkT t
  case (p, t') of
    (PLoc l q, _) -> withLoc l (checkPat env q t')
    (PVar x, _) -> (CPVar x t', [(x, t')]) <$ see x t' Nothing []
    (PWild, _) -> pure (CPWild, [])
    (PSig q st, _) -> patSig env st t' >> checkPat env q t'
    (_, TCon "Lazy" [i]) -> do
      (cp, bs) <- checkPat env p i
      pure (CPForce cp, bs)
    (PAs x q, _) -> do
      see x t' Nothing []
      (cq, bs) <- checkPat env q t'
      pure (CPAs x t' cq, (x, t') : bs)
    (PLit (LInt n), _) -> do
      dEq <- newHole (IsIn "Eq" [t'])
      dNum <- newHole (IsIn "Num" [t'])
      bigLiteral n t'
      pure (CPNum n t' dEq dNum, [])
    (PLit (LDouble x), _) -> do
      dEq <- newHole (IsIn "Eq" [t'])
      dFrac <- literalHole (IsIn "Fractional" [t'])
      pure (CPFrac x t' dEq dFrac, [])
    (PLit l, _) -> unify t' (litType l) >> pure (CPLit l, [])
    (POr ps, _) -> do
      forM_ ps $ \q -> forM_ (take 1 (patVars q)) $ \x -> atLoc (firstLoc q) $
        throw (x ++ " is bound in one of several patterns for the same branch, which cannot bind variables, as in Haskell\n\n\
               \Write _ in its place, or a branch for each pattern. If they were to be different branches, this one lacks its ->.")
      cps <- mapM (\q -> fst <$> checkPat env q t') ps
      pure (CPOr cps, [])
    (PCon k ps, _) -> do
      ci <- lookupCon env k
      see k t' Nothing []
      when (length ps /= length (ciFields ci)) $
        throw ("constructor " ++ k ++ " expects " ++ show (length (ciFields ci)) ++ " arguments")
      targs <- mapM (const fresh) (ciParams ci)
      hidden <- if null (ciExists ci) then pure [] else openHidden k ci
      let (fs, r) = conSig ci (targs ++ hidden)
      unify t' r
      subs <- zipWithM (checkPat env) ps fs
      pure (CPCon k (targs ++ hidden) (map fst subs), concatMap snd subs)
    -- C { x = p }: the other fields are not looked at; C {} is any C
    (PRec k fps, _) -> do
      ci <- lookupCon env k
      let labels = conLabels env k ci
      noRepeats "matched" (map fst fps)
      case [l | (l, _) <- fps, l `notElem` labels] of
        (l : _) -> throw ("the constructor " ++ unqual k ++ " has no field " ++ l)
        [] -> pure ()
      let ps = if null fps then map (const PWild) (ciFields ci) else [maybe PWild id (lookup l fps) | l <- labels]
      checkPat env (PCon k ps) t'

-- | What a pattern's signature says of the type of what it matches. One for
-- a Lazy parameter may leave Lazy out: the parameter is still not computed.
patSig :: Env -> SType -> Type -> TC ()
patSig env st t0 = do
  s <- valueType env (envSigVars env) [] st
  t <- zonkT t0
  case (t, s) of
    (TCon "Lazy" [_], TCon "Lazy" _) -> unify t s
    (TCon "Lazy" [i], _) -> unify i s
    _ -> unify t s

-- | The environment with the type variables that signatures inside the
-- patterns name and nothing around does: each is the type it turns out to
-- be there, in what the patterns lead to too (ScopedTypeVariables).
withPatSigs :: Env -> [Pat] -> TC Env
withPatSigs env ps = case concatMap sigsOf ps of
  [] -> pure env
  sts -> do
    vs <- mapM (\v -> (,) v <$> fresh) [v | v <- nub (concatMap stypeVars sts), M.notMember v (envSigVars env)]
    let kinds = M.filterWithKey (\v _ -> v `elem` map fst vs) (M.unions (map (stypeArities (envKinds env)) sts))
    pure (withSigVars (M.fromList vs) kinds env)
  where
    sigsOf = \case
      PSig p st -> st : sigsOf p
      PCon _ qs -> concatMap sigsOf qs
      PRec _ fs -> concatMap (sigsOf . snd) fs
      PAs _ q -> sigsOf q
      POr qs -> concatMap sigsOf qs
      PLoc _ q -> sigsOf q
      _ -> []

-- | The types a constructor's pattern opens: new rigid variables, and its
-- context given on them for what the pattern leads to (see 'withHidden').
openHidden :: Name -> ConInfo -> TC [Type]
openHidden k ci =
  gets stHidden >>= \case
    Nothing -> throw ("a constructor that hides types, as " ++ unqual k ++ " does, is matched in a case \
                      \or a function's clause, which can use what it hides: match it there")
    Just acc -> do
      n <- next
      let sks = map (hiddenVar n) (ciExists ci)
          s = M.fromList (zip (ciExists ci) (map TVar sks))
          givens = [(IsIn c (map (substT s) ts), hiddenVar n ("d" ++ show j)) | (j, IsIn c ts) <- zip [0 :: Int ..] (ciContext ci)]
      modify (\st -> st {stHidden = Just (acc ++ [Hidden sks givens k])})
      pure (map TVar sks)

-- | Patterns, where constructors that hide types may be matched, and then
-- what they lead to, given what those constructors say of what they hide;
-- which must not leave it: the type of the result, ty, and those of the
-- variables around may not mention it.
withHidden :: Env -> TC a -> (Env -> a -> TC b) -> Type -> TC (a, b)
withHidden env pats body ty = do
  before <- waitingHoles
  saved <- gets stHidden
  modify (\st -> st {stHidden = Just []})
  p <- pats
  opened <- gets (fromMaybe [] . stHidden)
  modify (\st -> st {stHidden = saved})
  let givens = withSupers env [(g, DParam d) | h <- opened, (g, d) <- hGivens h]
      env' = env {envGivens = envGivens env ++ givens}
      skolems = concatMap hSkolems opened
  b <- body env' p
  unless (null opened) $ do
    -- what the body, and a literal in the patterns, ask of the hidden types
    -- only the match's context can give: solved here, where it is given; the rest waits as usual
    ws <- gets stWanted
    zonked <- forM ws $ \w@(h, IsIn _ ts, _) -> (,) w <$> fmap (\ts' -> not (S.member h before) && any (`elem` skolems) (concatMap tyVarsOf ts')) (mapM zonkT ts)
    let (here, rest) = L.partition snd zonked
    unless (null here) $ do
      modify (\st -> st {stWanted = map fst here})
      _ <- solve env' M.empty
      modify (\st -> st {stWanted = map fst rest ++ stWanted st})
    out <- zonkT ty
    around <- mapM zonkT (envMono env)
    forM_ opened $ \h -> forM_ (hSkolems h) $ \v ->
      when (v `elem` concatMap tyVarsOf (out : around)) $
        throw ("the type that " ++ unqual (hCon h) ++ " hides cannot leave the match that opens it: \
               \what it holds can be used there, by what " ++ unqual (hCon h) ++ "'s context says of it, \
               \but it cannot be given out (nor by a pattern binding, as let " ++ unqual (hCon h) ++ " x = e, \
               \whose variables are the match's results: match it with case)")
  pure (p, b)

-- | A right-hand side; several when it is one of several alternatives or
-- clauses of the program.
checkRhs :: Bool -> Env -> Rhs -> Type -> TC ([CBind], [(Maybe CExpr, CExpr)])
checkRhs several env (Rhs alts wheres) t = do
  (env', binds) <- localBinds env wheres
  guards <- forM alts $ \(g, e) -> do
    g' <- traverse (\x -> check env' x tBool) g
    e' <- check env' e t
    -- each guard, or the body when there is none, at its own line, for
    -- where a failure is (see 'markedAt'); the one body of the one
    -- alternative or clause is at the line of what it is in
    wanted <- gets stMarks
    let at = maybe (firstLoc e) firstLoc g
        marks = wanted && (several || length alts > 1 || isJust g)
    pure (g', if marks then maybe e' (`markedAt` e') at else e')
  pure (binds, guards)

-- | The statements of a do block in the monad m.
doStmts :: Env -> Type -> [Stmt] -> TC (Type, [CStmt])
doStmts env m = \case
  [] -> throw "empty do block"
  [SExpr e] -> do
    r <- fresh
    c <- check env e (tApp m r)
    pure (r, marked e [CSExpr r c])
  [_] -> throw "the last statement of a do block must be an expression"
  SBindPat _ _ : _ -> throw "internal: pattern bind not desugared"
  SExpr e : rest -> do
    a <- fresh
    c <- check env e (tApp m a)
    modify (\s -> s {stDropped = (startOf e, Left (called e), a) : stDropped s})
    (r, cs) <- doStmts env m rest
    pure (r, marked e (CSExpr a c : cs))
  SBind x e : rest -> do
    a <- fresh
    c <- check env e (tApp m a)
    improve env
    let env' = if x == "_" then env else extend env [(x, a)]
    (r, cs) <- doStmts env' m rest
    pure (r, marked e (CSBind x a c : cs))
  SLet ds : rest -> do
    (env', bs) <- localBinds env ds
    (r, cs) <- doStmts env' m rest
    pure (r, CSLet bs : cs)

-- | How an error writes a line of a do: what it calls, if that has a name.
called :: Expr -> String
called = \case
  ELoc _ e -> called e
  EApp (EApp f g) _ | EVar "$" <- unLoc f -> called g
  EApp f _ -> case called f of
    "it" -> "it"
    x -> if "..." `L.isSuffixOf` x then x else x ++ " ..."
  EVar x | (c : _) <- unqual x, isAlpha c, '%' `notElem` x -> unqual x
  _ -> "it"

-- | Where the first thing in it is, which an operator has to its left.
startOf :: Expr -> Maybe Loc
startOf e = listToMaybe (L.sort (everything e :: [Loc]))

-- | A statement with the mark of its line before it (see 'lineMark').
marked :: Expr -> [CStmt] -> [CStmt]
marked e cs = maybe cs (\l -> lineMark l : cs) (firstLoc e)

-- | let and where, a group of mutually recursive definitions at a time.
--
-- A group of functions whose types have variables nothing else fixes is
-- generalised and moved to the top (Go function literals cannot be
-- generic): the local variables it uses become its first parameters, and
-- each use passes them. Constraints on its own type variables become its
-- constraints; those on the types of the function around it are left to that
-- function, whose dictionaries each use passes too, if the group has
-- signatures. It stays local and monomorphic when it is a value (a lambda or
-- a \case with no constraint is a function), when one
-- constraint is on both, when it has constraints on the types around it and
-- no signature (it may be a loop that uses others, which as parameters would
-- be calls through closures, and be used at one type), or when it binds its
-- own name again inside.
-- | Refuses a signature without a definition next to it.
lonelySignatures :: M.Map Name (Loc, a, b) -> [Name] -> TC ()
lonelySignatures sigs names = case [(n, l) | (n, (l, _, _)) <- M.toList sigs, n `notElem` names] of
  (n, l) : _ -> withLoc l $ throw ("the signature of " ++ unqual n ++ " has no definition next to it")
  [] -> pure ()

-- | The constraints waiting to be solved, by hole.
waitingHoles :: TC (S.Set Int)
waitingHoles = gets (S.fromList . map (\(h, _, _) -> h) . stWanted)

-- | Whether what has just been checked against a local signature, or a type
-- annotation, is as general as it says: each of its type variables, vs, is
-- any type, on which only its context, ctx, is asked (of the constraints
-- that were not waiting before); or, if a signature around has a variable
-- of that name, that one. So Haskell 2010's local signatures are accepted,
-- and those of ScopedTypeVariables too, without a forall.
checkSigVars :: Env -> String -> S.Set Int -> [(Name, Type)] -> [Pred] -> TC ()
checkSigVars env what before vs ctx = unless (null vs) $ do
  around <- S.fromList . concatMap metas <$> mapM zonkT (envMono env)
  forM_ vs $ \(v, t) -> do
    z <- zonkT t
    same <- filterM (\(_, u) -> (== z) <$> zonkT u) (takeWhile ((/= v) . fst) vs)
    outer <- outerVar v
    case (z, same, outer) of
      (_, [], _) | anyType around z -> pure ()
      (_, _, Just o) -> unify t o `catchError` \_ -> notAny v z same
      _ -> notAny v z same
  asked around >>= \case
    Nothing -> pure ()
    -- not for any type, then, but it may be for the one around
    Just e -> do
      scoped <- filterM (fmap (anyType around) . zonkT . snd) [x | x@(v, _) <- vs, M.member v (envSigVars env)]
      let tries = map pure scoped ++ [scoped | length scoped > 1]
          go [] = throwError e
          go (xs : rest) = do
            saved <- get
            ok <- (do
              forM_ xs $ \(v, t) -> unify t (envSigVars env M.! v)
              isNothing <$> asked around) `catchError` \_ -> pure False
            unless ok (put saved >> go rest)
      go tries
  where
    outerVar v = traverse zonkT (M.lookup v (envSigVars env))
    anyType around = \case
      TMeta m -> not (S.member m around)
      _ -> False
    notAny v z same = throw (what ++ " says that " ++ v ++ " can be any type, but " ++ case (same, z) of
      ((u, _) : _, _) -> u ++ " and " ++ v ++ " have to be the same type here"
      (_, TMeta _) -> "here it is the type of something from outside, which is one type"
      (_, TVar o) -> "here it is the type " ++ pretty (TVar o) ++ " of the signature around it"
      _ -> "here it has to be " ++ pretty z)
    -- the error of the constraints on the variables that are any type, if
    -- their context does not give them: solved as they would be for a type
    -- nothing is known of, and then forgotten
    asked around = do
      saved <- get
      k <- next
      let sk v = TVar (hiddenVar k v)
          own = nub (concat [tyVarsOf t | IsIn _ ts <- ctx, t <- ts]) \\ map fst vs
      open <- fmap concat . forM vs $ \(v, t) -> zonkT t >>= \case
        TMeta m | not (S.member m around) -> [v] <$ bindMeta m (sk v)
        _ -> pure []
      now <- forM vs $ \(v, t) -> (,) v <$> zonkT t
      let s = M.fromList (now ++ [(v, sk v) | v <- own])
          givens = withSupers env [(IsIn c (map (substTV s) ts), DParam "") | IsIn c ts <- ctx]
          env' = env {envGivens = givens ++ envGivens env}
      ws <- gets (filter (\(h, _, _) -> not (S.member h before)) . stWanted)
      zws <- forM ws $ \(h, IsIn c ts, l) -> (\ts' -> (h, IsIn c ts', l)) <$> mapM zonkT ts
      let skolems = S.fromList [hiddenVar k v | v <- open]
          typesOf (_, IsIn _ ts, _) = ts
          -- and those on what a dependency ties to them, as s in MonadState s m
          reach ms =
            let on w = any (`S.member` skolems) (concatMap tyVarsOf (typesOf w)) || any (`S.member` ms) (concatMap metas (typesOf w))
                ms' = S.union ms (S.fromList [m | w <- zws, on w, length (typesOf w) > 1, m <- concatMap metas (typesOf w)])
             in if ms' == ms then filter on zws else reach ms'
          mine = reach S.empty
      modify (\st -> st {stWanted = mine})
      -- a type not known yet is left alone
      let later = M.fromList [(m, "_") | w <- zws, m <- concatMap metas (typesOf w)]
      r <- if S.null skolems then pure Nothing
           else (Nothing <$ solve env' later) `catchError` (pure . Just)
      put saved
      pure r

-- | Inside a definition with a signature: its type variables, and how many
-- types each takes, on top of those of the signatures around.
withSigVars :: M.Map Name Type -> M.Map Name Int -> Env -> Env
withSigVars vs kinds env = env
  { envSigVars = M.union vs (envSigVars env)
  , envSigKinds = M.union (M.union kinds (M.map (const 0) vs)) (envSigKinds env) }

localBinds :: Env -> [Decl] -> TC (Env, [CBind])
localBinds env0 ds = do
  let sigs = M.fromList [(n, (l, ctx, t)) | DSig l ns ctx t <- ds, n <- ns]
      binds = [(n, cs) | DBind n cs <- ds]
      names = map fst binds
      sccs = stronglyConnComp [(b, n, filter (`elem` names) (clausesRefs cs)) | b@(n, cs) <- binds]
  lonelySignatures sigs names
  foldM (group sigs) (env0, []) sccs
  where
    group sigs (env, acc) scc = do
      let members = flattenSCC scc
          ns = map fst members
      signed <- forM members $ \(n, _) -> case M.lookup n sigs of
        -- a local signature's variables are unification variables while its
        -- definition is checked, and then it must be as general as it says
        -- (checkSigVars)
        Just (l, ctx, st0) -> withLoc l $ withCtx n $ do
          let (explicit, st) = splitForall st0
              rigidly = M.fromList [(v, TVar v) | v <- stypeVars st ++ contextVars ctx]
          -- with a forall, the variables it does not name are those around
          forallNames (M.keys (envSigVars env)) ctx st0
          let outer = maybe M.empty (foldr M.delete (envSigVars env)) explicit
          preds <- map (\(IsIn c ts) -> IsIn c (map (substT outer) ts)) <$> contextPreds env rigidly ctx
          vs <- mapM (\v -> (,) v <$> fresh) (fromMaybe (filter (`elem` stypeVars st) (signatureVars ctx st)) explicit)
          t <- valueType env (M.union (M.fromList vs) outer) ctx st
          kinds <- schemeKinds env . Forall [] preds <$> fromSType env rigidly st
          pure (t, Just (l, vs, preds, (kinds, isJust explicit)))
        Nothing -> (\t -> (t, Nothing)) <$> fresh
      let tys = map fst signed
          envE = extend env (zip ns tys)
          envG = envE {envLocalSigs = M.union (M.fromList [(n, vs) | (n, (_, Just (_, vs, _, _))) <- zip ns signed]) (envLocalSigs envE)}
      before <- waitingHoles
      results <- forM (zip members signed) $ \((n, cs), (t, sig)) -> withCtx n $
        tcClauses (maybe envG (\(_, vs, _, (kinds, _)) -> withSigVars (M.fromList vs) kinds envG) sig) cs t
      -- what the dependencies fix is known before deciding what to
      -- generalise: the p of PrimMonad p (StateT Int (ST s)) is s
      improve env
      forM_ (zip ns signed) $ \(n, (_, sig)) -> forM_ sig $ \(l, vs, preds, (_, explicit)) ->
        withLoc l $ withCtx n $ checkSigVars (if explicit then env {envSigVars = foldr (M.delete . fst) (envSigVars env) vs} else env) ("the signature of " ++ n) before vs preds
      (wantedNew, wantedOld) <- gets (L.partition (\(h, _, _) -> not (S.member h before)) . stWanted)
      let wanted = [p | (_, p, _) <- wantedNew]
      zts <- mapM zonkT tys
      noValueCycles env members results zts
        [n | (n, (_, ctx, _)) <- M.toList sigs, not (null ctx)]
      envTs <- mapM zonkT (envMono env)
      -- a variable only its forall names is one too, for a type argument
      named <- mapM zonkT [t | (_, Just (_, vs, _, (_, True))) <- signed, (_, t) <- vs]
      newPreds <- mapM (\(IsIn c ts) -> IsIn c <$> mapM zonkT ts) wanted
      let bodies0 = map snd results
          envMetas = S.fromList (concatMap metas envTs)
          gen = nub [m | t <- zts ++ named, m <- metas t, not (S.member m envMetas)]
          -- what a dependency ties to those is the group's too: the s of
          -- MonadState s m, with m
          grow ms =
            let ms' = nub (ms ++ [m | p <- newPreds, not (null (metas (keyOf env p))), all (`elem` ms) (metas (keyOf env p))
                                    , t <- dependents env p, m <- metas t, not (S.member m envMetas)])
             in if length ms' == length ms then ms else grow ms'
          grown = grow gen
          -- the constraints on none of its types are of the function around
          -- it, where they are solved: what is moved to the top is given
          -- their dictionaries too (see withLifted)
          (ownNew, aroundNew) = L.partition (any (`elem` grown) . predMetas . snd) (zip wantedNew newPreds)
          predMetas (IsIn _ ts) = concatMap metas ts
          -- one on both stays with the function around
          ownOnly among p@(IsIn _ ts) = all (`elem` among) (predMetas p) && all (null . tyVarsOf) ts
          hasSignature = all (`M.member` sigs) ns
          -- a value without parameters is generalised only if its signature
          -- asks for it, as Haskell's monomorphism restriction says; but
          -- first = \case ..., with no constraint, is a function
          lambda = \case { CLam {} -> True; _ -> False }
          -- inside a match of a constructor that hides types, a function that
          -- mentions them stays where it is: its copies are made with the
          -- match's (see Hago.Specialize)
          hiddenHere = any (any isHiddenVar . tyVarsOf) (zts ++ envTs)
          liftable = not (null gen) && and [ar > 0 || M.member n sigs || lambda body && null newPreds | ((n, _), (ar, body)) <- zip members results] && (if hasSignature then all (ownOnly grown . snd) ownNew else all (ownOnly gen) newPreds)
            && not (any (`elem` ns) (coreBinders bodies0)) && not hiddenHere
          local = (envG, acc ++ [CBind n t ar body | ((n, t), (ar, body)) <- zip (zip ns tys) results])
      if not liftable then pure local else do
        -- the local variables the group uses, in a fixed order. What is bound
        -- inside with the name of one is given another, since the group's
        -- calls to itself pass the one outside
        let free = S.unions (map freeVars bodies0)
            used = nub [x | CVar x _ _ <- exprsIn bodies0, S.member x free, S.member x (envLocal env), x `notElem` ns]
        bodies <- if any (`elem` used) (coreBinders bodies0)
          then mapM (renameBinders (\x -> if x `elem` used then uniq x else pure x)) bodies0
          else pure bodies0
        passed <- forM used $ \x -> case M.lookup x (envVars env) of
          Just (Forall [] [] t, _) -> (,) x <$> zonkT t
          _ -> throw ("internal: " ++ x ++ " is not a local variable")
        vs0 <- mapM (const (uniq "l")) gen
        -- the group's own constraints, solved apart from those of the
        -- function around it
        modify (\st -> st {stWanted = map fst ownNew})
        (preds, extra) <- withCtx (unwords ns) (solveGen env (M.fromList (zip gen vs0)))
        modify (\st -> st {stWanted = wantedOld ++ map fst aroundNew ++ stWanted st})
        let vs = vs0 ++ map snd extra
        -- solving may have joined a variable to another (an instance's
        -- fresh one), so the one to bind is what it stands for now
        zipWithM_ (\m v -> zonkT (TMeta m) >>= \case
          TMeta m' -> bindMeta m' (TVar v)
          _ -> pure ()) (gen ++ map fst extra) vs
        let dicts = map (DParam . dictName) preds
        zts' <- mapM zonkT tys
        modName' <- gets stModule
        let inModule n = if modName' == "Prelude" then n else modName' ++ "." ++ n
        -- numbered among those of its name, so that most changes elsewhere
        -- leave it as it was, for a profile (see Hago.Inline's specialiseOn)
        lifted <- forM ns $ \n -> do
          taken <- gets stTaken
          let name = firstFree (`S.member` taken) [inModule n ++ "'" ++ show i | i <- [1 :: Int ..]]
          modify (\st -> st {stTaken = S.insert name taken})
          pure name
        -- inside, the group calls itself with its own type variables and the
        -- variables as they are, now parameters
        let selfCall n t = case lookup n (zip ns (zip lifted zts')) of
              Just (ln, _) ->
                let f = CVar ln (Inst (map TVar vs) dicts) (foldr (TFun . snd) t passed)
                 in if null passed then f else CApp f [CVar x (Inst [] []) xt | (x, xt) <- passed]
              Nothing -> CVar n (Inst [] []) t
            rewrite = overExprs $ \case
              CVar n (Inst [] []) t | n `elem` ns -> selfCall n t
              e -> e
        forM_ (zip4 lifted zts' bodies members) $ \(ln, t, body, (_, cs)) -> do
          let ft = foldr (TFun . snd) t passed
              (ar, body') = case rewrite body of
                -- go = \case ... too, which has no clause with arguments
                CLam ps r inner -> (length ps, CLam (passed ++ ps) r inner)
                -- a value with a signature, given the variables it uses
                other | not (null passed) -> (0, CLam passed t other)
                other -> (0, other)
          -- located where it is written, for the //line of the Go
          here' <- gets stLoc
          modify (\st -> st {stLifted = (TopBind ln vs [(dictName p, p) | p <- preds] ft (length passed + ar) body' False (maybe here' Just (firstLoc cs)), vs) : stLifted st})
        -- outside, the variables are passed through names nothing can shadow
        aliases <- forM passed $ \(x, xt) -> do
          a <- uniq "cap"
          pure ((a, xt), CBind a xt 0 (CVar x (Inst [] []) xt))
        -- what the variables of each signature are in the scheme
        sigVars <- forM [(n, vs') | (n, (_, Just (_, vs', _, _))) <- zip ns signed] $ \(n, vs') ->
          (,) n <$> mapM (\(v, t) -> (,) v <$> zonkT t) vs'
        let withAliases = extend env (map fst aliases)
            env' = withAliases
              { envVars = foldr (\(n, t) -> M.insert n (Forall vs preds t, False)) (envVars withAliases) (zip ns zts')
              , envCalls = foldr (\(n, ln) -> M.insert n (ln, map fst aliases)) (envCalls env) (zip ns lifted)
              , envMono = zts' ++ map (snd . fst) aliases ++ envMono env
              , envLocalSigs = M.union (M.fromList sigVars) (foldr M.delete (envLocalSigs withAliases) ns) }
        pure (env', acc ++ map snd aliases)

-- | Local values that may need each other to be computed are refused: a
-- top-level one is read through a cell that fails when the cycle is taken,
-- but a local one would read its Go variable before it is set. A value may
-- need what it evaluates right away, in any branch (not under a lambda or
-- in a lazy field: ones = 1 : ones is fine), and the functions it mentions,
-- which may be called (memo = map fib [0 ..], with fib reading memo), with
-- what they evaluate when called. Values of a function type (or a newtype
-- over one, as a State action) are functions, and so are those with a
-- context; cycles of functions only are recursion.
noValueCycles :: Env -> [(Name, [Clause])] -> [(Int, CExpr)] -> [Type] -> [Name] -> TC ()
noValueCycles env members results types constrained = do
  let names = S.fromList [n | (n, _) <- members, n `notElem` constrained]
      edgesOf (ar, body) t
        | ar == 0 && funLike (0 :: Int) t = []
        | ar == 0 = evaluated body
        | CLam ps _ inner <- body = filter (`notElem` map fst ps) (evaluated inner)
        | otherwise = []
      evaluated = filter (`S.member` names) . nowRefs
      graph = [(n, n, edgesOf r t) | ((n, _), r, t) <- zip3 members results types, S.member n names]
  forM_ [ns | CyclicSCC ns <- stronglyConnComp graph] $ \ns -> do
    let inCycle = [(n, cs, ar == 0 && not (funLike (0 :: Int) t)) | ((n, cs), (ar, _), t) <- zip3 members results types, n `elem` ns]
        -- the names written in the program, not those of a pattern binding
        written xs = case [x | x@(n, _, _) <- xs, not ("_" `isPrefixOf` n)] of
          [] -> xs
          ws -> ws
        vals = written [x | x@(_, _, True) <- inCycle]
        funs = [n | (n, _, False) <- inCycle, not ("_" `isPrefixOf` n)]
        joined xs = intercalate ", " (init xs) ++ (if length xs > 1 then " and " else "") ++ last xs
    case vals of
      (v, cs, _) : _ -> atLoc (firstLoc cs) $ throw $
        (case [n | (n, _, _) <- vals] of
          [_] -> v ++ " is defined in terms of itself"
          vs -> joined vs ++ " are defined in terms of each other")
          ++ (if null funs then "" else " (through " ++ joined funs ++ ")")
          ++ ", so computing " ++ (if length vals == 1 then "it" else "them") ++ " may never end; \
             \a local value can only refer to itself under a lambda or in a lazy field or argument, \
             \or if it is a function"
      [] -> pure ()
  where
    funLike depth = \case
      TFun _ _ -> True
      TCon "IO" _ -> True
      TCon c ts
        | depth < 20
        , [ci] <- [ci | ci <- M.elems (envCons env), ciType ci == c]
        , [(False, ft)] <- ciFields ci ->
            funLike (depth + 1) (substT (M.fromList (zip (ciParams ci) ts)) ft)
      _ -> False

-- | The names an expression evaluates right away, in any branch, not under a
-- lambda or a suspension, leaving out those a binding inside shadows.
nowRefs :: CExpr -> [Name]
nowRefs = \case
  CVar x _ _ -> [x]
  CApp f as -> nowRefs f ++ concatMap nowRefs as
  CLet bs b _ ->
    let bound = [n | CBind n _ _ _ <- bs]
     in filter (`notElem` bound) (concat [nowRefs x | CBind _ _ _ x <- bs] ++ nowRefs b)
  CMatch ss rows _ -> concatMap nowRefs ss ++ concat
    [ filter (`notElem` (concatMap patVarsC ps ++ [n | CBind n _ _ _ <- bs]))
        (concat [nowRefs x | CBind _ _ _ x <- bs] ++ concat [maybe [] nowRefs g ++ nowRefs e | (g, e) <- gs])
    | CRow ps bs gs <- rows ]
  CIf a b c _ -> concatMap nowRefs [a, b, c]
  CForce e -> nowRefs e
  CDo _ _ _ ss -> stmts ss
  _ -> []
  where
    stmts = \case
      [] -> []
      CSBind x _ e : rest -> nowRefs e ++ filter (/= x) (stmts rest)
      CSExpr _ e : rest -> nowRefs e ++ stmts rest
      CSLet bs : rest ->
        let bound = [n | CBind n _ _ _ <- bs]
         in filter (`notElem` bound) (concat [nowRefs x | CBind _ _ _ x <- bs] ++ stmts rest)
    patVarsC = \case
      CPVar n _ -> [n]
      CPCon _ _ qs -> concatMap patVarsC qs
      CPForce q -> patVarsC q
      CPAs n _ q -> n : patVarsC q
      _ -> []

-- | Elaborates the clauses of one function against its type.
tcClauses :: Env -> [Clause] -> Type -> TC (Int, CExpr)
tcClauses env cs t = do
  ar <- case nub [length ps | Clause ps _ <- cs] of
    [a] -> pure a
    _ -> throw "clauses with different numbers of arguments"
  if ar == 0
    then case cs of
      [Clause [] r] -> do
        (bs, alts) <- checkRhs False env r t
        atLoc (firstLoc cs) (covered env "the guards do not cover every case" [CRow [] bs alts] 0)
        pure (0, simple bs alts)
      _ -> throw "defined more than once"
    else do
      (ps, r) <- peel ar t
      let names = ["_arg" ++ show i | i <- [0 .. ar - 1]]
      known <- all (null . metas) <$> mapM zonkT (r : ps)
      rows <- fmap concat . forM cs $ \(Clause pats rhs) -> apart known $ do
        envP <- withPatSigs env pats
        (res, (bs, alts)) <- withHidden envP (zipWithM (checkPat envP) pats ps) (\env' res -> checkRhs (length cs > 1) (extend env' (concatMap snd res)) rhs r) r
        pure (CRow (map fst res) bs alts)
      let scruts = zipWith (\n p -> CVar n (Inst [] []) p) names ps
      atLoc (firstLoc cs) (covered env "the clauses do not cover every case" rows ar)
      pure (ar, CLam (zip names ps) r (CMatch scruts rows r))
  where
    simple [] [(Nothing, e)] = e
    simple bs alts = CMatch [] [CRow [] bs alts] t
    peel 0 ty = pure ([], ty)
    peel n ty = do
      (p, r) <- splitArrow ty
      (ps, res) <- peel (n - 1 :: Int) r
      pure (p : ps, res)

-- | A clause, or an alternative: when the types around it are known, what is
-- wrong in one says nothing of the others.
apart :: Bool -> TC CRow -> TC [CRow]
apart known row
  | known = recovering [] (pure <$> row)
  | otherwise = pure <$> row

-- | Brings a body of arity k up to the n arrows of its type, so methods can
-- be called uncurried whatever way their instance defines them.
etaTo :: Type -> (Int, CExpr) -> TC CExpr
etaTo t (k, body) = do
  t' <- zonkT t
  let n = arrows t'
  if k >= n
    then pure body
    else do
      let (ps, r) = splitFun n t'
          names = ["_eta" ++ show i | i <- [0 .. n - 1]]
      pure (CLam (zip names ps) r (CApp body [CVar v (Inst [] []) p | (v, p) <- zip names ps]))

-- Module --------------------------------------------------------------------------

-- | Errors without a location of their own are reported against the file.
-- | What checking a module gives the modules after it, and the program:
-- every type in it is resolved and every dictionary filled in, so it can be
-- kept and reused while the module does not change.
data Checked = Checked
  { ckVars :: M.Map Name Scheme           -- ^ top-level values, methods and foreign imports
  , ckCons :: M.Map Name ConInfo
  , ckTypes :: M.Map Name Int
  , ckClasses :: M.Map Name ClassInfo
  , ckInsts :: M.Map (Name, Name) InstHead
  , ckRecords :: M.Map Name Record
  , ckData :: M.Map Name DataInfo
  , ckForeign :: M.Map Name Foreign
  , ckInstInfos :: [InstInfo]
  , ckBinds :: [TopBind]
  , ckDebug :: [(Loc, Name)]              -- ^ where Debug.Trace is used, to warn that it is left
  , ckUnsigned :: S.Set Name              -- ^ the top-level definitions without a signature, which take no type arguments
  , ckBroken :: S.Set Name                -- ^ those whose type is not known, since they have an error: they have every type, and what uses them is not said to be wrong
  }
  deriving (Show, Data)

instance Semigroup Checked where
  a <> b = Checked
    { ckVars = M.union (ckVars a) (ckVars b)
    , ckCons = M.union (ckCons a) (ckCons b)
    , ckTypes = M.union (ckTypes a) (ckTypes b)
    , ckClasses = M.union (ckClasses a) (ckClasses b)
    , ckInsts = M.union (ckInsts a) (ckInsts b)
    , ckRecords = M.union (ckRecords a) (ckRecords b)
    , ckData = M.union (ckData a) (ckData b)
    , ckForeign = M.union (ckForeign a) (ckForeign b)
    , ckInstInfos = ckInstInfos a ++ ckInstInfos b
    , ckBinds = ckBinds a ++ ckBinds b
    , ckDebug = ckDebug a ++ ckDebug b
    , ckUnsigned = S.union (ckUnsigned a) (ckUnsigned b)
    , ckBroken = S.union (ckBroken a) (ckBroken b)
    }

instance Monoid Checked where
  mempty = Checked M.empty M.empty M.empty M.empty M.empty M.empty M.empty M.empty [] [] [] S.empty S.empty

-- | Checks one module against what the modules before it give (its imports
-- among them). Errors without a location of their own are reported against
-- the module's file.
--
-- The errors of every definition, clause and alternative are reported
-- together, in the order of the source, and the holes with them: whoever
-- corrects them, a person or an agent, does it in one go. With them comes what
-- is known of the module all the same, if anything, for the modules that
-- import it to be checked too.
--
-- The classes of the fields the module declares or uses are made here, if
-- no module before made them, and so are the instances for its records
-- (see fieldClass).
-- | A module of the file; with marks, its bodies have the marks of their
-- lines (see 'markedAt'), which only the program's own files need: a
-- failure is not reported at a line of the library.
--
-- The types before whose constructors their modules export (opened) are
-- those deriving via can look into.
--
-- The last of what it gives is for an editor, if it is asked for (looking).
typecheckModule :: Bool -> Bool -> FilePath -> Name -> ([Name], [Name]) -> M.Map Name [Name] -> S.Set Name -> Checked -> [Decl] -> (Maybe String, Maybe Checked, [Seen])
typecheckModule looking marks file m spelt visible opened before ds =
  case runStateT (tcModule (file == "<interactive>") m opened before' (ds ++ fieldInstances ds)) (initialSt marks m spelt visible opened looking) of
    Left e@(TcErr _ _ _ kept) -> (Just (said (e : kpReports kept)), Nothing, kpSeen kept)
    Right (ck, st) -> case stReports st of
      [] -> (Nothing, Just (whole ck) {ckDebug = reverse (stDebug st)}, seenSoFar st)
      -- what is typed at the prompt goes in several definitions, each with its
      -- error: the first is enough
      errors | file == "<interactive>", others@(_ : _) <- filter (not . isHoleErr) (reverse errors) -> (Just (said (take 1 others)), Nothing, seenSoFar st)
             | otherwise -> (Just (said errors), Just (whole ck) {ckBinds = []}, seenSoFar st)
  where
    whole ck = ck {ckClasses = M.union (ckClasses ck) made, ckVars = M.union (ckVars ck) methods}
    -- in the order of the source, and no more than can be read at once
    said errors = L.intercalate errorSeparator (take most texts ++ ["and " ++ show (length texts - most) ++ " errors more" | length texts > most])
      where texts = nub (map (formatErr file) (L.sortOn (\(TcErr l _ _ _) -> fmap (\(_, line, col) -> (line, col)) l) errors))
    most = 12
    isHoleErr (TcErr _ _ why _) = "hole: " `L.isPrefixOf` why
    made = fieldClasses (fieldsIn ds) `M.difference` ckClasses before
    methods = M.fromList [(n, sc) | ci <- M.elems made, (n, sc) <- clsMethods ci]
    before' = before {ckClasses = M.union (ckClasses before) made, ckVars = M.union (ckVars before) methods}

-- | The fields a module declares, reads, updates or names in a context:
-- one pass, which does not look inside names.
fieldsIn :: [Decl] -> [Name]
fieldsIn ds = nub ([l | DData d <- ds, ConDecl _ _ ls <- ddCons d, l <- ls] ++ used ds)
  where
    used :: Data b => b -> [Name]
    used x = case (cast x :: Maybe String, cast x :: Maybe Expr, cast x :: Maybe (Name, [SType])) of
      (Just _, _, _) -> []
      (_, Just (EField _ l _), _) -> l : concat (gmapQ used x)
      (_, Just (ERecUpd _ fs _), _) -> map fst fs ++ concat (gmapQ used x)
      (_, _, Just (c, _)) -> maybe [] pure (fieldOf c)
      _ -> concat (gmapQ used x)

-- | The class of each field: { l :: a } r, r determining a, with a method
-- that reads the field and one that replaces it.
fieldClasses :: [Name] -> M.Map Name ClassInfo
fieldClasses ls = M.fromList
  [ (fieldClass l, ClassInfo ["r", "a"] [0, 0] 0 []
      [(fieldGet l, Forall ["r", "a"] [p] (TFun r a)), (fieldSet l, Forall ["r", "a"] [p] (TFun r (TFun a r)))] [] [])
  | l <- ls, let r = TVar "r"; a = TVar "a"; p = IsIn (fieldClass l) [r, a] ]

-- | An instance of a field's class for each record type of the module and
-- each field every constructor of it has: r.l and r { l = v }.
fieldInstances :: [Decl] -> [Decl]
fieldInstances ds =
  [ DInstance (Just (ddLoc d)) [] (fieldClass l) [STCon (ddName d) (map STVar (ddParams d)), st]
      [ DBind (fieldGet l) [Clause [PVar "r"] (Rhs [(Nothing, EField (EVar "r") l [ddName d])] [])]
      , DBind (fieldSet l) [Clause [PVar "r", PVar "v"] (Rhs [(Nothing, ERecUpd (EVar "r") [(l, EVar "v")] [ddName d])] [])] ]
  | DData d <- ds, ddForeign d == Nothing, not (null (ddCons d))
  , l <- nub [l' | ConDecl _ _ ls <- ddCons d, l' <- ls]
  , all (\(ConDecl _ _ ls) -> l `elem` ls) (ddCons d)
  , (_, st) : _ <- [[f | ConDecl _ fs ls <- ddCons d, (l', f) <- zip ls fs, l' == l]] ]

-- | The whole program, from what every module gives.
programOf :: Checked -> Program
programOf ck = Program
  { progData = M.union builtinData (ckData ck)
  , progCons = M.union builtinCons (ckCons ck)
  , progForeign = ckForeign ck
  , progClasses = ckClasses ck
  , progInsts = ckInstInfos ck
  , progBinds = ckBinds ck
  , progSubst = IM.empty
  , progSolved = IM.empty
  , progCopies = M.empty
  }

-- | Whether Go can have a function of this name and type: its arguments and
-- results are types that Go has too, or slices of them.
exportable :: M.Map Name DataInfo -> String -> Type -> TC ()
exportable datas g t = do
  unless (goName g) $
    throw ("Go exports a name that starts with a capital letter, with letters and digits, and " ++ show g ++ " is not one: foreign export go \"Total\" total :: ...")
  when (g `elem` ["List", "Cons", "IO", "IOStep"] || M.member g datas && g `notElem` monoidTypes || M.member g builtinData || take 3 g == "Tup" && all isDigit (drop 3 g)) $
    throw ("the Go that hago writes has a type " ++ g ++ " already: export the function with another name")
  mapM_ (\p -> unless (slice p) (no "takes" p)) ps
  unless (result r') (no "gives" r')
  where
    (ps, r) = splitFun (arrows t) t
    r' = case r of
      TCon "IO" [x] -> x
      x -> x
    goName = \case
      c : cs -> isUpper c && isAscii c && all (\x -> isAlphaNum x && isAscii x) cs
      [] -> False
    one = \case
      TCon c [] | c `elem` ["Int", "Integer", "Double", "Bool", "Char", "String"] -> True
      TCon c _ | Just di <- M.lookup c datas, Just s <- diForeign di -> not ("rt_" `isInfixOf` s)
      _ -> False
    slice = \case
      TCon "[]" [x] -> one x
      x -> one x
    result = \case
      TCon "()" [] -> True
      TCon "Maybe" [x] -> slice x
      TCon "Either" [TCon "String" [], x] -> x == TCon "()" [] || slice x
      TCon c xs | Just _ <- tupleArity c -> all slice xs
      x -> slice x
    no does x = throw ("Go cannot have " ++ g ++ ", which " ++ does ++ " " ++ prettyAtom x
      ++ "\n\nWhat goes to Go and comes from it is an Int, Integer, Double, Bool, Char or String, a number of Data.Int or Data.Word, a ByteString, \
         \another type of Go's (foreign import go type), or a list of these, which is a slice; and a result can be a tuple, several results; \
         \a Maybe, one and a bool; or an Either String, one and an error. For anything else, a String that Data.Json writes and reads.")

builtinData :: M.Map Name DataInfo
builtinData = M.fromList [("[]", DataInfo ["a"] [0] ["[]", ":"] False Nothing), ("Bool", DataInfo [] [] ["False", "True"] False Nothing)]

-- | Resolves every unification variable and fills in every dictionary.
closeUp :: Subst -> IM.IntMap Dict -> Checked -> Checked
closeUp sub solved = everywhere (eraseSkolems . zonk sub) . everywhere fill
  where
    fill = \case
      DHole h | Just d <- IM.lookup h solved -> fillAll d
      d -> d
    fillAll = \case
      DHole h | Just d <- IM.lookup h solved -> fillAll d
      DInst i ts ds -> DInst i ts (map fillAll ds)
      DSuper d s -> DSuper (fillAll d) s
      d -> d

-- | Whether a constraint could be both instances.
overlappingHeads :: Int -> InstHead -> InstHead -> Bool
overlappingHeads key a b = overlap (ihHead a !! key) (ihHead b !! key)

instanceText :: Name -> InstHead -> String
instanceText c ih = unwords (unqual c : map prettyAtom (ihHead ih))

-- | A type as part of a Go name: T Int is T_Int, [Maybe a] List_Maybe_a.
typeTag :: Type -> String
typeTag = \case
  TCon k [] -> tyconId k
  TCon k ts -> tyconId k ++ concatMap (("_" ++) . typeTag) ts
  TFun a b -> "Fn_" ++ typeTag a ++ "_" ++ typeTag b
  TApp f x -> typeTag f ++ "_" ++ typeTag x
  TVar v -> v
  _ -> "x"

tyconId :: Name -> String
tyconId = \case
  "[]" -> "List"
  "()" -> "Unit"
  "->" -> "Fn"
  k | Just n <- tupleArity k -> "Tup" ++ show n
  k -> k

keyClass :: Name
keyClass = "Data.HashTable.Key"

-- | Whether a type is a key of a hash table, by the instances of Key and
-- the type variables the context makes keys.
isKey :: Env -> [Name] -> Type -> Bool
isKey env givens = \case
  TVar v -> v `elem` givens
  t@(TCon k _) ->
    or [ and [isKey env givens (substTV s p) | IsIn g [p] <- ihCtx ih, g == keyClass]
       | ih <- instancesFor env keyClass k, [h] <- [ihHead ih], Just s <- [matchHead M.empty h t] ]
  _ -> False
  where
    matchHead s h t = case (h, t) of
      (TVar v, _) -> case M.lookup v s of
        Nothing -> Just (M.insert v t s)
        Just t' | t' == t -> Just s
        _ -> Nothing
      (TCon a as, TCon b bs) | a == b, length as == length bs -> foldM (\s' (x, y) -> matchHead s' x y) s (zip as bs)
      (TFun a b, TFun c d) -> matchHead s a c >>= \s' -> matchHead s' b d
      _ -> Nothing

-- | At hago repl's prompt (the first argument) the expression typed, it, is
-- generalised even when it is a plain value, so that :type shows its
-- constraints; printing it defaults them.
tcModule :: Bool -> Name -> S.Set Name -> Checked -> [Decl] -> TC Checked
tcModule interactive modName' opened before ds = do
  let datas = [d | DData d <- ds]
      ownTypes = M.fromList [(ddName d, length (ddParams d)) | d <- datas]
      types = M.unions [builtinTypes, ckTypes before, ownTypes]
      kinds = dataKinds (M.fromList [(n, diKinds di) | (n, di) <- M.toList (ckData before), any (> 0) (diKinds di)]) [d | DData d <- ds]
      envD = Env M.empty (M.union builtinCons (ckCons before)) types kinds M.empty M.empty [] (ckRecords before) S.empty [] M.empty M.empty M.empty S.empty M.empty
  -- data types
  checked <- forM datas $ \d -> atLoc (Just (ddLoc d)) $ withCtx (ddName d) $ do
    let n = ddName d
        ps = ddParams d
    when (ddNewtype d) $ case ddCons d of
      [ConDecl _ [(False, _)] _] -> pure ()
      [ConDecl _ [(True, _)] _] -> throw "the field of a newtype cannot be lazy"
      _ -> throw "a newtype has one constructor with one field"
    cs <- forM (zip [0 ..] (ddCons d)) $ \(i, ConDecl k fields labels) -> do
      noRepeats ("declared in " ++ unqual k) labels
      -- the types an existential constructor hides are variables of its
      -- fields too, and its context speaks of them
      let (hidden, hctx) = fromMaybe ([], []) (lookup k (ddExists d))
          vars = M.fromList [(p, TVar p) | p <- ps ++ hidden]
      -- together, since a parameter is one thing in all of them
      mapM_ throw (kindError envD (foldr (STFun . snd) (STCon n (map STVar ps)) fields))
      fts <- mapM (\(lz, st) -> (,) lz <$> fromSType envD vars st) fields
      preds <- forM hctx $ \(c, sts) -> IsIn c <$> mapM (fromSType envD vars) sts
      pure (k, ConInfo n ps fts i hidden preds (fromMaybe ps (lookup k (ddOrder d))), labels)
    -- a field in several constructors must be the same in all of them
    let uses = M.fromListWith (flip (++)) [(l, [(k, j, f)]) | (k, ci, ls) <- cs, (j, l, f) <- zip3 [0 ..] ls (ciFields ci)]
    fields <- forM (M.toList uses) $ \(l, us) -> case nub [f | (_, _, f) <- us] of
      [(lz, t)] -> pure (l, (lz, t, [(k, j) | (k, j, _) <- us]))
      _ -> throw ("the field " ++ l ++ " has different types in different constructors")
    -- a type with no constructors is a record of none, so that a case with
    -- no alternatives (case v of {}) is known to cover it
    let record = [(n, Record ps [k | (k, _, _) <- cs] (M.fromList fields)) | not (null fields) || (null cs && ddForeign d == Nothing)]
    pure ([(k, ci) | (k, ci, _) <- cs], record)
  let userCons = concatMap fst checked
      ownRecords = M.fromList (concatMap snd checked)
      cons = M.unions [builtinCons, ckCons before, M.fromList userCons]
      dataInfos = M.fromList
          [ (ddName d, DataInfo (ddParams d) ks [k | ConDecl k _ _ <- ddCons d] (ddNewtype d) (ddForeign d))
             | d <- datas
             , let ks = M.findWithDefault (map (const 0) (ddParams d)) (ddName d) kinds ]
      envC = envD {envCons = cons, envRecords = M.union (ckRecords before) ownRecords}
      knownData = M.union dataInfos (ckData before)
      -- a newtype, or a data type of one constructor with one strict field,
      -- which is the same and erased the same way (Hago.Newtype)
      isWrapper = \case
        STCon n _ -> isJust (wrapperField n [])
        _ -> False
      -- the type such a wrapper applied to these types wraps
      wrapperField n args = case M.lookup n knownData of
        Just di | diForeign di == Nothing, [k] <- diCons di, Just ci <- M.lookup k cons, [(False, t)] <- ciFields ci ->
          Just (substTV (M.fromList (zip (diParams di) args)) t)
        _ -> Nothing
      -- the wrappers a type is made of, through the wrappers in it
      wrapped seen = \case
        TCon n args
          | n `elem` seen -> [n]
          | Just t <- wrapperField n args -> n : wrapped (n : seen) t ++ concatMap (wrapped seen) args
          | otherwise -> concatMap (wrapped seen) args
        _ -> []
  -- classes
  let classDecls = [(sup, c, vs, deps, body) | DClass sup c vs deps body <- ds]
      -- a variable's kind is what the methods apply it to, or, in a class
      -- without methods that mention it (class (Alternative m, Monad m) =>
      -- MonadPlus m), what its superclasses take
      kindOf sup body v = maximum (0 : [M.findWithDefault 0 v (stypeArities kinds st) | DSig _ _ _ st <- body]
        ++ [k | (s, sts) <- sup, Just ci <- [M.lookup s (ckClasses before)], (STVar v', k) <- zip sts (clsKinds ci), v' == v])
  keys <- fmap M.fromList . forM classDecls $ \(_, c, vs, deps, _) -> withCtx c $ do
    forM_ (take 1 (vs \\ nub vs)) $ \v -> throw ("the class parameter " ++ v ++ " appears twice")
    k <- case (vs, deps) of
      ([_], []) -> pure 0
      (_, [([d], rest)]) | d `elem` vs, L.sort (d : rest) == L.sort vs -> pure (length (takeWhile (/= d) vs))
      _ -> throw "a class with several parameters needs one functional dependency, from one of them to all the others, as in | m -> s"
    pure (c, k)
  let envK = envC {envClasses = M.union (ckClasses before) (M.fromList [(c, ClassInfo vs (map (kindOf sup body) vs) (keys M.! c) [] [] [] []) | (sup, c, vs, _, body) <- classDecls])}
  classes <- fmap M.fromList . forM classDecls $ \(sup, c, vs, _, body) -> withCtx c $ do
    let ownKinds = map (kindOf sup body) vs
        key = keys M.! c
        vmap = M.fromList [(v, TVar v) | v <- vs]
    supers <- contextPreds envK vmap sup
    forM_ supers $ \(IsIn s sts) ->
      forM_ (zip sts (clsKinds (envClasses envK M.! s))) $ \case
        (TVar v, k) | lookup v (zip vs ownKinds) == Just k -> pure ()
        (TVar _, _) -> throw ("superclass " ++ s ++ " is over a different kind")
        _ -> throw "a superclass must constrain the class variables"
    let supNames = [s | IsIn s _ <- supers]
    forM_ (take 1 (supNames \\ nub supNames)) $ \n -> throw ("the superclass " ++ n ++ " appears twice")
    methods <- fmap concat . forM [(l, ns, ctx, st) | DSig l ns ctx st <- body] $ \(l, ns, ctx, st0) -> withLoc l $ withCtx (unwords ns) $ do
      forallNames vs ctx st0
      let (explicit, st) = splitForall st0
          own = fromMaybe (filter (\v -> v `notElem` vs && v `elem` stypeVars st) (signatureVars ctx st)) explicit
          rigidly = M.union (rigid st) (M.fromList [(v, TVar v) | v <- own])
      forM_ [v | v <- own, v `elem` vs] $ \v ->
        throw ("the forall of " ++ unwords (map unqual ns) ++ " names " ++ v ++ ", which is the class's: a forall names only the method's own type variables")
      t <- valueType envK rigidly ctx st
      mpreds <- contextPreds envK rigidly ctx
      when (any (\(IsIn _ pts) -> any (`elem` map TVar vs) pts) mpreds) (throw "a method cannot constrain the class variable again")
      pure [(n, Forall (vs ++ own) (IsIn c (map TVar vs) : mpreds) t) | n <- ns]
    let defaults = [n | DBind n _ <- body]
    forM_ defaults $ \n -> unless (n `elem` map fst methods) (throw (n ++ " is not a method of " ++ c))
    let uses = [(n, nub (filter (`elem` map fst methods) (clausesRefs cs))) | DBind n cs <- body]
    pure (c, ClassInfo vs ownKinds key supers methods defaults uses)
  let envCl = envK {envClasses = M.union (ckClasses before) classes}
  -- the instances of deriving newtype and via: their types, and the one
  -- whose instance each takes
  let shapes = shapesOf (S.union opened (S.fromList (map ddName datas))) cons
  derived <- forM [(l, ctx, c, sts, via) | DVia l ctx c sts via <- ds] $ \(l, ctx, c, sts, via) -> atLoc (Just l) $ withCtx ("deriving " ++ unqual c) $ do
    ci <- maybe (throw ("unknown class: " ++ c)) pure (M.lookup c (envClasses envCl))
    unless (length sts == length (clsVars ci)) (throw (classArity c ci (length sts)))
    -- a clause has the class without its last type, which is the one declared
    when (isNothing ctx && clsKey ci /= length sts - 1) $
      throw ("the type that chooses an instance of " ++ unqual c ++ " is not its last one, so say where the new type goes: deriving "
        ++ (if isNothing via then "newtype" else "via ...") ++ " instance " ++ unqual c ++ " ...")
    let kind = clsKinds ci !! clsKey ci
    (n, args) <- case sts !! clsKey ci of
      STCon n args -> pure (n, if isNothing ctx then take (length args - kind) args else args)
      _ -> throw "an instance type must be a type constructor applied to types"
    let sts' = [if i == clsKey ci then STCon n args else st | (i, st) <- zip [0 ..] sts]
        vars = M.fromList [(v, TVar v) | st <- sts', v <- stypeVars st]
    from <- case via of
      Nothing -> mapM (fromSType envCl vars) args >>= wrappedType shapes n
      Just st -> fromSType envCl vars st
    forM_ (takesMore envCl from) $ \k -> when (k /= kind) $
      throw ("the class " ++ unqual c ++ " is over types that still take " ++ show kind ++ " argument(s), and " ++ pretty from ++ " takes " ++ show k)
    head' <- fromSType envCl vars (STCon n args)
    when (from == head') $ throw ("the instance of " ++ pretty from ++ " would be taken from itself")
    pure ((Just l, fromMaybe [] ctx, c, sts', []), (from, isNothing ctx))
  -- instance heads
  writtenInsts <- forM ([(l, ctx, c, sts, body) | DInstance l ctx c sts body <- ds] ++ map fst derived) $ \(l, ctx, c, sts, body) -> atLoc l $ withCtx ("instance " ++ unqual c) $ do
    ci <- maybe (throw ("unknown class: " ++ c)) pure (M.lookup c (envClasses envCl))
    -- a Go map compares its keys with ==, which is identity for the types
    -- kept as pointers, so the keys are the types the library chose, and
    -- types that wrap them, which are erased (checked below)
    when (c == keyClass && modName' /= "Data.HashTable" && not (any isWrapper (take 1 sts))) $
      throw "only Data.HashTable gives instances of Key, and a module only for a type that wraps a key \
            \(a newtype, or a data type of one constructor with one field that is not Lazy): \
            \the keys are the types Go compares by value (Int, Char, String, Bool, (), Symbol and tuples of them), \
            \and Go would compare others by identity; use one of those as the key, a type that wraps one, or a Data.Map"
    unless (length sts == length (clsVars ci)) (throw (classArity c ci (length sts)))
    let vars = M.fromList [(v, TVar v) | st <- sts, v <- stypeVars st]
    ts <- mapM (fromSType envCl vars) sts
    let keyT = ts !! clsKey ci
    -- a type constructor applied to types: distinct variables, as Haskell
    -- 98 asks, or any types (FlexibleInstances), as instance C (T Int)
    (k, args) <- case keyT of
      TCon k args -> pure (k, args)
      TFun a b -> pure ("->", [a, b])
      _ -> throw "an instance type must be a type constructor applied to types"
    let vs = nub (concatMap tyVarsOf args)
        flexible = not (all isTVar args && length vs == length args)
        kind = clsKinds ci !! clsKey ci
        arity = M.findWithDefault 0 k (envTypes envCl)
    unless (length args + kind == arity) $
      throw ("the instance type must take " ++ show kind ++ " more argument(s) to match the class")
    mapM_ (contextKinds envCl ctx) sts
    preds <- contextPreds envCl vars ctx
    -- the other types may use variables the chosen type does not fix: each
    -- use fixes them, as Field1 (a, c) (b, c) a b, whose b is what a lens
    -- puts in the pair's first
    let rest = nub (concat [tyVarsOf t | (i, t) <- zip [0 ..] ts, i /= clsKey ci]) \\ vs
    -- a flexible instance is known by its type too: T Int and T Bool are two
    let (key, ident)
          | flexible = (k ++ " " ++ unwords (map prettyAtom args), "inst_" ++ c ++ "_" ++ tyconId k ++ concatMap (("_" ++) . typeTag) args)
          | otherwise = (k, "inst_" ++ c ++ "_" ++ tyconId k)
    pure ((c, key), InstHead ident (vs ++ rest) preds ts, ts, (l, body))
  case [key | (key, n) <- M.toList (M.fromListWith (+) ([(key, 1 :: Int) | (key, _, _, _) <- writtenInsts] ++ [(key, 1) | key <- M.keys (ckInsts before)])), n > 1] of
    ((c, k) : _) -> throw ("duplicate instance " ++ c ++ " " ++ k)
    [] -> pure ()
  -- two instances a constraint could both be: there is no choosing between
  -- them (no OverlappingInstances), so the second is refused
  let allHeads = [(c, ih) | ((c, _), ih) <- M.toList (ckInsts before)] ++ [(c, ih) | ((c, _), ih, _, _) <- writtenInsts]
  forM_ writtenInsts $ \((c, _), ih, _, (l, _)) ->
    case [ih' | (c', ih') <- allHeads, c' == c, ihId ih' /= ihId ih, overlappingHeads (keyPos envCl c) ih ih'] of
      ih' : _ -> atLoc l $ throw ("the instance " ++ instanceText c ih ++ " overlaps " ++ instanceText c ih'
        ++ ": a constraint could be either, and Hago does not choose between instances")
      [] -> pure ()
  -- a deriving clause does not write its instance's context
  let ofDerived = zip (drop (length writtenInsts - length derived) writtenInsts) (map snd derived)
      vias = M.fromList [(ihId ih, from) | ((_, ih, _, _), (from, _)) <- ofDerived]
      envW = envCl {envInsts = M.union (ckInsts before) (M.fromList [(key, ih) | (key, ih, _, _) <- writtenInsts])}
  contexts <- inferContexts envW
    [ (ihId ih, l, IsIn c [if i == keyPos envCl c then from else t | (i, t) <- zip [0 ..] (ihHead ih)], drop 1 (map fst (withSupers envW [(IsIn c (ihHead ih), DParam "")])), instanceText c ih)
    | (((c, _), ih, _, (l, _)), (from, True)) <- ofDerived ]
  let instDecls = [(key, maybe ih (\ctx -> ih {ihCtx = ctx}) (M.lookup (ihId ih) contexts), ts, b) | (key, ih, ts, b) <- writtenInsts]
  let ownInsts = M.fromList [(key, ih) | (key, ih, _, _) <- instDecls]
      env0 = envCl {envInsts = M.union (ckInsts before) ownInsts}
  -- a type that wraps another is a key when what it wraps is one, given
  -- the instance's context, and it does not contain itself, which would
  -- keep it a struct
  when (modName' /= "Data.HashTable") $
    forM_ [(ih, l) | ((c, _), ih, _, (l, _)) <- instDecls, c == keyClass] $ \(ih, l) -> atLoc l $
      case ihHead ih of
        [TCon n args] | Just field <- wrapperField n args -> do
          when (n `elem` wrapped [] field) $
            throw ("the type " ++ unqual n ++ " contains itself, so it is not erased and Go would compare it by identity")
          let givens = [v | IsIn g [TVar v] <- ihCtx ih, g == keyClass]
          let vs = nub (tyVarsOf field)
              context = case [v | v <- vs, v `notElem` givens] of
                [v] -> "Key " ++ v ++ " => "
                more -> "(" ++ intercalate ", " ["Key " ++ v | v <- more] ++ ") => "
          unless (isKey env0 givens field) $
            throw ("a type of one field is a key when what it wraps is one, and " ++ unqual n ++ " wraps " ++ pretty field
              ++ ", which is not a key"
              ++ (if isKey env0 vs field then " unless the instance says so: write instance " ++ context ++ "Key " ++ prettyAtom (TCon n args) else ""))
        _ -> pure ()
  -- foreign imports, signatures and bindings
  -- where each foreign export is (see 'Hago.Parser.withExports')
  let exportLocs = M.fromList [(v, l) | DBind _ cs <- ds, ELoc l (EApp (EVar v) (ELoc _ (EVar _))) <- exportCalls cs]
      exportCalls cs = concat [spine e | Clause [] (Rhs [(_, e)] []) <- cs]
      spine = \case
        ELoc _ e -> spine e
        EApp (EApp (ECon ":") e) rest -> e : spine rest
        _ -> []
  foreigns <- forM [(q, s, n, st) | DForeign q s n st <- ds] $ \(q, s, n, st) -> withCtx n $ do
    t <- fromSType env0 (rigid st) st
    case (stripPrefix exportSymbol s, t) of
      (Just g, TFun what _) -> atLoc (M.lookup n exportLocs) $ do
        when (modName' == "Main") $
          throw "Main is a program, which nothing in Go can import: what is exported to Go goes in a module with a name of its own, which is a Go package then"
        when (length [() | DForeign _ s' _ _ <- ds, s' == s] > 1) $ throw (g ++ " is exported twice")
        exportable (M.union dataInfos (ckData before)) g what
      _ -> pure ()
    pure (n, (Forall (stypeVars st) [] t, Foreign s (stypeVars st) t (arrows t) q Nothing))
  embeds <- forM [(l, p, n, st) | DEmbed l p n st <- ds] $ \(l, p, n, st) -> withLoc l $ withCtx n $ do
    t <- fromSType env0 (rigid st) st
    let contents = (`elem` [TCon "String" [], TCon "Data.ByteString.ByteString" []])
    case t of
      TCon "[]" [TCon "(,)" [TCon "String" [], c]] | contents c -> pure ()
      _ | contents t -> pure ()
      _ -> throw ("what a file embeds as cannot be " ++ pretty t
        ++ "\n\nA file is a String or Data.ByteString's ByteString; the files of a directory, or that match a pattern, are a list of \
           \each one's path and contents, [(String, String)] or [(String, ByteString)].")
    pure (n, (Forall [] [] t, Foreign "" [] t 0 False (Just (Embed l p []))))
  let sigs = M.fromList [(n, (l, ctx, st)) | DSig l ns ctx st <- ds, n <- ns]
      binds = [(n, cs) | DBind n cs <- ds]
      names = map fst binds
      methodSchemes = [(m, sc) | ci <- M.elems classes, (m, sc) <- clsMethods ci]
      beforeVars = [(n, (sc, False)) | (n, sc) <- M.toList (ckVars before)]
  case [n | (n, k) <- M.toList (M.fromListWith (+) [(n, 1 :: Int) | n <- names ++ map fst methodSchemes]), k > 1] of
    (n : _) -> throw ("in " ++ n ++ ": defined more than once")
    [] -> pure ()
  modify (\st -> st {stTaken = S.fromList names})
  lonelySignatures sigs names
  sigSchemes <- fmap concat . forM (M.toList sigs) $ \(n, (l, ctx, st0)) -> recovering [] $ fmap pure $ withLoc l $ withCtx n $ do
    forallNames [] ctx st0
    -- a variable only in the context is fixed by a dependency, as s in
    -- MonadState s m => m ()
    let vs = signatureVars ctx st0
        st = snd (splitForall st0)
        vars = M.fromList [(v, TVar v) | v <- vs]
    t <- valueType env0 vars ctx st
    preds <- contextPreds env0 vars ctx
    pure (n, Forall vs preds t)
  let env1 = env0
        { envVars = M.fromList ([(n, (sc, False)) | (n, sc) <- M.toList primSchemes]
            ++ beforeVars
            ++ [(n, (sc, False)) | (n, (sc, _)) <- foreigns ++ embeds]
            ++ [(n, (anything, False)) | n <- M.keys unknownSigs]
            ++ [(n, (sc, False)) | (n, sc) <- sigSchemes]
            ++ [(n, (sc, False)) | (n, sc) <- methodSchemes])
        , envUnsigned = S.union (ckUnsigned before) (S.fromList unsignedNames) }
      unsigned = [b | b@(n, _) <- binds, n `M.notMember` sigs]
      -- those whose signature is wrong have every type, so that their uses
      -- are not errors too, and their definitions are not checked
      unknownSigs = sigs `M.difference` M.fromList sigSchemes
      unsignedNames = map fst unsigned
      sccs = stronglyConnComp [(b, n, filter (`elem` unsignedNames) (clausesRefs cs)) | b@(n, cs) <- unsigned]
      signedNames = M.keys unknownSigs ++ S.toList (ckBroken before)
  (env2, groupBinds, broken) <- foldM group (env1, [], signedNames) (zip [1 :: Int ..] sccs)
  let definition cs = recoveringIf (not (any (`elem` broken) (clausesRefs cs)))
  -- bindings with signatures
  signedBinds <- fmap concat . forM [b | b@(n, _) <- binds, n `M.member` sigs, n `M.notMember` unknownSigs] $ \(n, cs) -> definition cs [] $ fmap pure $ withCtx n $ do
    let (_, _, st0) = sigs M.! n
        st = snd (splitForall st0)
        Forall vs preds _ = M.fromList sigSchemes M.! n
    t <- fromSType env0 (rigid st) st
    let envG = withSigVars (M.fromList [(v, TVar v) | v <- vs]) (schemeKinds env0 (Forall vs preds t)) (withGivens env2 preds)
    (ar, body) <- tcClauses envG cs t
    reportHoles envG [n]
    _ <- solve envG M.empty
    pure (topBind n vs preds t ar body)
  -- default methods, as ordinary constrained functions
  defaultBinds <- fmap concat . forM classDecls $ \(_, c, _, _, body) -> do
    let ci = classes M.! c
    fmap concat . forM [(m, cs) | DBind m cs <- body] $ \(m, cs) -> definition cs [] $ fmap pure $ withCtx (c ++ "." ++ m) $ do
      let Forall vs preds t = M.fromList (clsMethods ci) M.! m
          envG = withSigVars (M.fromList [(v, TVar v) | v <- vs]) (schemeKinds env0 (Forall vs preds t)) (withGivens env2 preds)
      body' <- tcClauses envG cs t >>= etaTo t
      reportHoles envG []
      _ <- solve envG M.empty
      pure ((topBind (defaultName c m) vs preds t (arrows t) body') {tbShared = False})
  -- instance bodies
  insts <- fmap concat . forM instDecls $ \((c, _), ih, heads, (l, body)) -> recovering [] $ fmap pure $ atLoc l $ withCtx ("instance " ++ showPred (IsIn c heads)) $ do
    let ci = envClasses envCl M.! c
        headMap = M.fromList (zip (clsVars ci) heads)
        defined = M.fromListWith (flip (++)) [(m, cs) | DBind m cs <- body]
        self = DInst (ihId ih) (map TVar (ihVars ih)) (map (DParam . dictName) (ihCtx ih))
        signatures = M.fromList [(m, (sl, ctx, st)) | DSig sl ms ctx st <- body, m <- ms]
    forM_ (M.keys defined) $ \m -> unless (m `elem` map fst (clsMethods ci)) (throw (m ++ " is not a method of " ++ c ++ notMethodHint c m))
    lonelySignatures signatures (M.keys defined)
    -- a method it does not define has to have a default, and the defaults
    -- used cannot only use each other (== and /=, show and showsPrec): that
    -- would fail, or never end, when the method is called
    let via = M.lookup (ihId ih) vias
        missing = [m | isNothing via, (m, _) <- clsMethods ci, not (M.member m defined)]
        noDefault = filter (`notElem` clsDefaults ci) missing
        -- of two or more: a default that only calls itself, as one that
        -- recurses on a list, ends on its own
        loops = [filter (`elem` ms) missing | CyclicSCC ms@(_ : _ : _) <- stronglyConnComp
                  [(m, m, filter (`elem` missing) (fromMaybe [] (lookup m (clsDefaultUses ci)))) | m <- missing, m `elem` clsDefaults ci]]
        shown = map (parenthesised . unqual)
        parenthesised v = if all (`elem` ("!#$%&*+./<=>?@\\^|-~:" :: String)) v then "(" ++ v ++ ")" else v
        here' x = if modName' == "Prelude" then x else modName' ++ "." ++ x
        -- a definition at the top of the module named as a missing method
        -- is likely one indented as if it were not in the instance
        atTop ms = case [m | m <- ms, here' (unqual m) `elem` [n | DBind n _ <- ds]] of
          m : _ -> "\n\nHint: " ++ parenthesised (unqual m) ++ " is defined at the top of the module, not in the instance: \
                   \to define it in the instance, indent it under the instance's where."
          [] -> ""
    unless (null noDefault) $
      throw ("this instance does not define " ++ joinAnd (shown noDefault) ++ ", which "
        ++ (if length noDefault == 1 then "has" else "have") ++ " no default" ++ atTop noDefault)
    forM_ (take 1 loops) $ \ms ->
      throw ("this instance defines none of " ++ joinAnd (shown ms) ++ ", whose defaults use each other: \
             \it has to define at least one of them" ++ atTop ms)
    methods <- flip fromMaybe (viaMethods shapes env2 ci ih c <$> via) $ forM [(m, written, methodFor (ihVars ih) (length (clsVars ci)) sc) | (m, sc@(Forall written _ _)) <- clsMethods ci] $ \(m, written, Forall mvs mps mt) -> definition (fromMaybe [] (M.lookup m defined)) (m, Nothing) $ withCtx m $ do
      let own = drop (length (clsVars ci)) mvs
          mpreds = drop 1 mps
          t = norm (substT headMap mt)
          envG = withSigVars scope scopeKinds (withGivens env2 (ihCtx ih ++ mpreds))
          -- the instance's type variables, and the method's, as its class
          -- names them
          scope = M.union (M.fromList [(v, TVar v) | v <- ihVars ih]) (M.fromList (drop (length (clsVars ci)) (zip written (map TVar mvs))))
          scopeKinds = schemeKinds env0 (Forall [] (IsIn c heads : ihCtx ih ++ mpreds) t) `kindsOf` scope
          kindsOf ks = M.mapMaybe (\case { TVar v -> M.lookup v ks; _ -> Nothing })
      case M.lookup m defined of
        Just cs -> do
          named <- maybe (pure M.empty) (\(sl, ctx, st) -> withLoc sl (instanceSig envG m t ctx st)) (M.lookup m signatures)
          let envS = withSigVars named (schemeKinds env0 (Forall [] (IsIn c heads : ihCtx ih ++ mpreds) t) `kindsOf` named) envG
          body' <- tcClauses envS cs t >>= etaTo t
          reportHoles envS []
          _ <- solve envS M.empty
          pure (m, Just body')
        Nothing
          | m `elem` clsDefaults ci -> do
              let n = arrows t
                  (ps, r) = splitFun n t
                  argNames = ["_arg" ++ show i | i <- [0 .. n - 1]]
                  dm = CVar (defaultName c m) (Inst (heads ++ map TVar own) (self : map (DParam . dictName) mpreds)) t
              pure (m, Just (if n == 0 then dm else CLam (zip argNames ps) r (CApp dm [CVar a (Inst [] []) p | (a, p) <- zip argNames ps])))
          | otherwise -> pure (m, Nothing)
    supers <- forM (clsSupers ci) $ \(IsIn s sts) -> do
      let envG = withGivens env2 (ihCtx ih)
      d <- newHole (IsIn s (map (substT headMap) sts))
      _ <- solve envG M.empty
      pure (s, d)
    pure (InstInfo (ihId ih) c (ihVars ih) (ihCtx ih) heads methods supers l)
  -- main must be an IO action, of any result, which is dropped (Haskell's
  -- main :: IO t)
  let mainLoc = case [l | DBind "main" (Clause _ (Rhs ((_, ELoc l _) : _) _) : _) <- ds] of
        (l : _) -> Just l
        [] -> Nothing
  when (modName' == "Main") $ case M.lookup "main" (envVars env2) of
    -- not said of what has other errors: it may be a module without its header
    Nothing -> gets stReports >>= \kept -> when (null kept) (throw "no main defined")
    Just (sc, _) -> atLoc mainLoc $ withCtx "main" $ do
      (t, _, _) <- instantiate sc
      r <- fresh
      unify t (tIO r)
      modify (\s -> s {stWanted = []})
  let allBinds = groupBinds ++ signedBinds ++ defaultBinds
      byName = M.fromList [(tbName b, b) | b <- allBinds]
      -- where each binding is written, for the //line of the Go: the first
      -- place inside its clauses
      locs = M.fromList ([(n, l) | DBind n cs <- ds, Just l <- [firstLoc cs]]
        ++ [(defaultName c m, l) | DClass _ c _ _ body <- ds, DBind m cs <- body, Just l <- [firstLoc cs]])
      located b = b {tbLoc = M.lookup (tbName b) locs}
      order = flattenSCCs (stronglyConnComp
        [(n, n, filter (`M.member` byName) (clausesRefs cs)) | (n, cs) <- binds])
      defaults = [tbName b | b <- defaultBinds]
  st <- get
  -- an integer literal too big for an Int, once its type is known: Go
  -- would refuse the constant, so Hago says so first
  forM_ (reverse (stBigLiterals st)) $ \(l, t, n) -> do
    let t' = zonk (stSub st) t
        range = case t' of
          TCon c [] -> lookup c sizedRanges
          _ -> Nothing
        doesNotFit lo hi = "the literal " ++ show n ++ " does not fit in a" ++ ['n' | take 1 (pretty t') == "I"] ++ " " ++ pretty t' ++ ", which goes from " ++ show lo ++ " to " ++ show hi
    case range of
      _ | t' `elem` [TCon "Integer" [], tDouble, TCon "Float" []] -> pure ()
      Just (lo, hi)
        | n >= toInteger (minBound :: Int), n <= hi -> pure ()
        | otherwise -> atLoc l . throw $ doesNotFit lo hi
            ++ (if t' == tInt then ": give it the type Integer, as in (" ++ show n ++ " :: Integer)" else "")
      Nothing -> atLoc l . throw $
        "the literal " ++ show n ++ " does not fit in an Int, which is what fromInteger takes to make " ++ (case t' of { TVar _ -> "any"; _ -> "a" })
          ++ " " ++ pretty t' ++ " of it"
  -- Values are computed in order when the program starts, so values whose
  -- computations need each other cannot be. A function-typed value is
  -- exempt: it starts as a function that computes it on its first call.
  let sub = stSub st
      allData = M.unions [dataInfos, ckData before, builtinData]
      funLike :: Int -> Type -> Bool
      funLike depth t = depth < 20 && case zonk sub t of
        TFun _ _ -> True
        TCon "IO" _ -> True
        TCon c ts
          -- a newtype, or a data type with one constructor and one strict
          -- field, which means the same and is erased the same way
          | Just di <- M.lookup c allData, [k] <- diCons di
          , Just ci <- M.lookup k cons, [(False, ft)] <- ciFields ci ->
              funLike (depth + 1) (substT (M.fromList (zip (ciParams ci) ts)) ft)
        _ -> False
      isValue b = tbArity b == 0 && null (tbDicts b)
      -- what computing a binding certainly needs: values, and the functions it
      -- calls, with what they certainly need when called. A cycle that only
      -- may be taken (through a branch, or a function given to another) is
      -- computed on demand (see 'lazyValues' in CodeGen), and fails when the
      -- program runs if it is taken.
      edges b
        | isValue b && funLike 0 (tbType b) = []
        | isValue b = needs (tbBody b)
        | CLam _ _ inner <- tbBody b = needs inner
        | otherwise = []
      needs e = [n | (n, k) <- certainRefs e, Just b' <- [M.lookup n byName], k >= tbArity b']
      cycles = [ns | CyclicSCC ns <- stronglyConnComp
                 [(n, n, edges b) | (n, b) <- M.toList byName]]
      sourceOrder = map fst binds
  forM_ cycles $ \ns -> do
    let vals = [n | n <- sourceOrder, n `elem` ns, isValue (byName M.! n)]
        bindLoc n = listToMaybe [l | (m, cs) <- binds, m == n, Just l <- [firstLoc cs]]
    case vals of
      v : _ -> atLoc (bindLoc v) $ throw $
        (case vals of
          [_] -> unqual v ++ " is defined in terms of itself, so computing it never ends"
          _ -> intercalate ", " (map unqual (init vals)) ++ " and " ++ unqual (last vals)
                 ++ " are defined in terms of each other, so computing them never ends")
          ++ "; a value can only refer to itself under a lambda, in a lazy field or argument, \
             \in a branch of an if or a case, or if it is a function"
      [] -> pure ()
  let prog = withLifted (M.union classes (ckClasses before)) (reverse (stLifted st)) Program
        { progData = dataInfos
        , progCons = M.fromList userCons
        , progForeign = M.fromList [(n, f) | (n, (_, f)) <- foreigns ++ embeds]
        , progClasses = classes
        , progInsts = insts
        , progBinds = map (located . (byName M.!)) (order ++ defaults)
        , progSubst = stSub st
        , progSolved = stSolved st
        , progCopies = M.empty
        }
      own n = not (M.member n (ckVars before) || M.member n primSchemes)
  pure $ closeUp (stSub st) (stSolved st) Checked
    { ckVars = M.map fst (M.filterWithKey (\n _ -> own n) (envVars env2))
    , ckCons = progCons prog
    , ckTypes = ownTypes
    , ckClasses = classes
    , ckInsts = ownInsts
    , ckRecords = ownRecords
    , ckData = progData prog
    , ckForeign = progForeign prog
    , ckInstInfos = progInsts prog
    , ckBinds = progBinds prog
    , ckDebug = []
    , ckUnsigned = S.fromList unsignedNames
    , ckBroken = S.filter (`M.notMember` ckVars before) (S.fromList broken)
    }
  where
    isTVar (TVar _) = True
    isTVar _ = False
    anything = Forall ["a"] [] (TVar "a")
    group (env, acc, broken) (gi, scc) = do
      let members = flattenSCC scc
      checked <- recoveringIf (not (any (`elem` broken) (clausesRefs (concatMap snd members)))) Nothing (Just <$> tcGroup (env, acc) (gi, scc))
      pure $ case checked of
        Just (env', acc') -> (env', acc', broken)
        Nothing -> (env {envVars = foldr (\(n, _) -> M.insert n (anything, False)) (envVars env) members}, acc, map fst members ++ broken)
    tcGroup (env, acc) (gi, scc) = do
      let members = flattenSCC scc
      tys <- mapM (const fresh) members
      -- Main's main is an action, which fixes the monad of main = pure ()
      forM_ (zip members tys) $ \((n, _), t) ->
        when (modName' == "Main" && n == "main") (fresh >>= unify t . tIO)
      let envG = env {envVars = foldr (\((n, _), t) -> M.insert n (Forall [] [] t, True)) (envVars env) (zip members tys), envMono = tys ++ envMono env}
      results <- forM (zip members tys) $ \((n, cs), t) -> withCtx n (tcClauses envG cs t)
      reportHoles envG (map fst members)
      -- the monomorphism restriction: a group of plain values is not
      -- generalised over its constraints, which are defaulted instead
      let restricted = all ((== 0) . fst) results && not (interactive && map (unqual . fst) members == ["it"])
      when restricted (void (solve env M.empty))
      zts <- mapM zonkT tys
      let ms = nub (concatMap metas zts)
          vs = ["t" ++ show gi ++ "_" ++ show i | i <- [1 .. length ms]]
          gen = M.fromList (zip ms vs)
      (preds, extra) <- if restricted then pure ([], []) else withCtx (unwords (map fst members)) (solveGen env gen)
      let vs' = vs ++ map snd extra
      -- what each variable stands for after solving, which may have joined
      -- it to another (see localBinds)
      zipWithM_ (\m v -> zonkT (TMeta m) >>= \case
        TMeta m' -> bindMeta m' (TVar v)
        _ -> pure ()) (ms ++ map fst extra) vs'
      zts' <- mapM zonkT tys
      let env' = env {envVars = foldr (\((n, _), t) -> M.insert n (Forall vs' preds t, False)) (envVars env) (zip members zts')}
      pure (env', acc ++ [topBind n vs' preds t ar body | (((n, _), t), (ar, body)) <- zip (zip members zts') results])

-- | What the type variables of a method's signature in an instance are,
-- given the method's type there, which the signature must be, or a more
-- general one, asking nothing the instance and the class do not give.
instanceSig :: Env -> Name -> Type -> Context -> SType -> TC (M.Map Name Type)
instanceSig env m t ctx st0 = do
  forallNames (M.keys (envSigVars env)) ctx st0
  let (explicit, st) = splitForall st0
      outer = maybe M.empty (foldr M.delete (envSigVars env)) explicit
  vs <- M.fromList <$> mapM (\v -> (,) v <$> fresh) (filter (`M.notMember` outer) (signatureVars ctx st0))
  ts <- valueType env (M.union vs outer) ctx st
  before <- get
  unify ts t `catchError` \_ -> do
    put before
    throw ("the signature of " ++ asWritten m ++ " is not the type it has in this instance:\n\n    " ++ asWritten m ++ " :: " ++ pretty t)
  named <- mapM zonkT vs
  asked <- contextPreds env (M.fromList [(v, TVar v) | v <- signatureVars ctx st0]) ctx
  forM_ asked $ \(IsIn c pts) -> do
    p <- IsIn c <$> mapM zonkT (map (substT (M.union named outer)) pts)
    when (any (isVar . keyOf env) [p] && p `notElem` map fst (envGivens env)) $
      throw ("the signature of " ++ asWritten m ++ " asks for " ++ showPred p ++ ", which neither the class nor the instance's context gives")
  pure named
  where
    isVar = \case
      TVar _ -> True
      _ -> False

-- | Adds the local functions moved to the top. Each also takes the type
-- variables and the dictionaries of the functions around it that it
-- mentions, or that the lifted functions it calls need; every call passes
-- them as they are.
withLifted :: M.Map Name ClassInfo -> [(TopBind, [Name])] -> Program -> Program
withLifted classes lifted prog = everywhere passExtras prog {progBinds = progBinds prog ++ map complete lifted}
  where
    sub = progSubst prog
    own = M.fromList [(tbName b, vs) | (b, vs) <- lifted]
    direct = M.fromList
      [ (tbName b, nub (tyVarsOf (zonk sub (tbType b)) ++ concatMap (tyVarsOf . zonk sub) (everything (tbBody b) :: [Type])
            ++ concat [tyVarsOf t | IsIn _ ts <- map snd (tbDicts b) ++ dictExtras M.! tbName b, t <- ts]))
      | (b, _) <- lifted ]
    calls = M.fromList [(tbName b, nub [x | CVar x _ _ <- exprsIn (tbBody b), M.member x own]) | (b, _) <- lifted]
    -- the state of a runST around is not one: it becomes () (see eraseSkolems)
    extras = fixpoint (\n vs -> filter ('#' `notElem`) vs \\ (own M.! n)) direct
    -- what each needs of its own, or the functions it calls need
    fixpoint :: Eq a => (Name -> [a] -> [a]) -> M.Map Name [a] -> M.Map Name [a]
    fixpoint without needs = go (M.map (const []) needs)
      where
        go cur =
          let next' = M.mapWithKey (\n xs -> without n (nub (xs ++ concat [cur M.! g | g <- calls M.! n]))) needs
           in if next' == cur then cur else go next'
    -- the dictionaries it uses that are not its parameters, by the
    -- constraint each is of
    dictExtras = fixpoint (\n ps -> [p | p <- ps, dictName p `notElem` ownDicts M.! n]) (M.fromList
      [ (tbName b, [p | d <- nub (concatMap dictParams (everything (tbBody b))), d `notElem` map fst (tbDicts b), Just p <- [M.lookup d around]])
      | (b, _) <- lifted ])
    ownDicts = M.fromList [(tbName b, map fst (tbDicts b)) | (b, _) <- lifted]
    dictParams = \case
      DParam d -> [d]
      DHole h -> maybe [] dictParams (IM.lookup h (progSolved prog))
      DInst _ _ ds -> concatMap dictParams ds
      DSuper d _ -> dictParams d
    -- every constraint a definition of the module is given, by its dictionary
    around = M.fromList ([d | b <- progBinds prog ++ map fst lifted, d <- tbDicts b]
      ++ [ (dictName p, p) | inst <- progInsts prog, Just ci <- [M.lookup (instClass inst) classes], (_, sc) <- clsMethods ci
         , let Forall _ ps _ = methodFor (instVars inst) (length (clsVars ci)) sc, p <- instCtx inst ++ drop 1 ps ])
    complete (b, vs) = b {tbParams = vs ++ extras M.! tbName b, tbDicts = tbDicts b ++ [(dictName p, p) | p <- dictExtras M.! tbName b]}
    passExtras = \case
      CVar x (Inst ts ds) t | Just ex <- M.lookup x extras -> CVar x (Inst (ts ++ map TVar ex) (ds ++ map (DParam . dictName) (dictExtras M.! x))) t
      e -> e

topBind :: Name -> [Name] -> [Pred] -> Type -> Int -> CExpr -> TopBind
topBind n vs preds t ar body =
  TopBind n vs [(dictName p, p) | p <- preds] t ar body (ar == 0 && null vs && null preds) Nothing

defaultName :: Name -> Name -> Name
defaultName c m = "_dm_" ++ c ++ "_" ++ m

-- | Refuses a match that some value gets through: Hago has no partial
-- functions, and a pattern match that fails is one.
covered :: Env -> String -> [CRow] -> Int -> TC ()
covered env what rows n = coveredOr env what "add a case for it, or one that matches anything (_) at the end" rows n

-- | The same, with what to suggest when a value is missing.
coveredOr :: Env -> String -> String -> [CRow] -> Int -> TC ()
coveredOr env what suggestion rows n = do
  sub <- gets stSub
  let total (CRow ps bs gs) =
        let binders = S.fromList ([x | CPVar x _ <- everything ps] ++ [x | CPAs x _ _ <- everything ps] ++ [x | CBind x _ _ _ <- bs])
            global x = not (S.member x (envLocal env) || S.member x binders)
         in guardsTotal global (everywhere (zonk sub) gs)
      flagged = [(ps, total r) | r@(CRow ps _ _) <- rows]
  case uncovered (siblingsIn env) n flagged of
    Nothing -> pure ()
    Just ws ->
      let guarded = not (and (map snd flagged))
          -- when only the guards can fail, the values do not matter
          onlyGuards = guarded && all isAny ws
          isAny = \case
            WAny -> True
            _ -> False
          value
            | null ws || onlyGuards = ""
            | otherwise = ": nothing matches " ++ unwords (map (showWitness (length ws > 1)) ws)
          what' = if onlyGuards then "the guards do not cover every case" else what
          hint
            | guarded = "\nadd an otherwise at the end: guards are known to cover everything only when one is otherwise, or when \
                        \they complement each other, as c and not c, even and odd, or comparisons of the same values \
                        \covering <, == and > do"
            | null ws = ""
            | otherwise = "\n" ++ suggestion
       in throw (what' ++ value ++ hint)

-- | Why a method Haskell has is not one in Hago, and what to write instead.
notMethodHint :: Name -> Name -> String
notMethodHint "Num" m
  | m `elem` ["abs", "signum"] =
      "\n\nHint: in Hago Num is a ring, without abs and signum, which only make sense with an order: \
      \they are functions on every type with Ord and Num. For a type without an order, such as an \
      \expression tree, define a function of its own."
notMethodHint _ _ = ""

-- | The constructors of a constructor's type, in order, with their arities.
siblingsIn :: Env -> Name -> [(Name, Int)]
siblingsIn env k = case M.lookup k (envCons env) of
  Nothing -> []
  Just ci ->
    map snd (sortOn fst [(ciTag ci', (c, length (ciFields ci'))) | (c, ci') <- M.toList (envCons env), ciType ci' == ciType ci])

-- | The first source location inside.
firstLoc :: Data a => a -> Maybe Loc
firstLoc x = case (cast x, cast x) of
  (Just (ELoc l _), _) -> Just l
  (_, Just (PLoc l _)) -> Just l
  _ -> listToMaybe (catMaybes (gmapQ firstLoc x))

-- Approximate references (ignores shadowing), used only for dependency order.
clausesRefs :: [Clause] -> [Name]
clausesRefs cs = nub (concat [rhsRefs r | Clause _ r <- cs])

rhsRefs :: Rhs -> [Name]
rhsRefs (Rhs alts ws) = concat [maybe [] exprRefs g ++ exprRefs e | (g, e) <- alts] ++ declsRefs ws

declsRefs :: [Decl] -> [Name]
declsRefs ds = concat [clausesRefs cs | DBind _ cs <- ds]

exprRefs :: Expr -> [Name]
exprRefs = \case
  EVar x -> [x]
  EApp a b -> exprRefs a ++ exprRefs b
  ELam _ b -> exprRefs b
  ELamCases cs -> clausesRefs cs
  ELet ds b -> declsRefs ds ++ exprRefs b
  EIf a b c -> concatMap exprRefs [a, b, c]
  ECase s alts -> exprRefs s ++ concat [rhsRefs r | Alt _ r <- alts]
  EDo ss -> concatMap stmtRefs ss
  EOpSeq e0 rest -> exprRefs e0 ++ concat [op : exprRefs x | ((op, _), x) <- rest]
  EAnn x _ -> exprRefs x
  ETypeApp x _ _ -> exprRefs x
  EField x _ _ -> exprRefs x
  ERecCon _ fs -> concatMap (exprRefs . snd) fs
  ERecUpd x fs _ -> exprRefs x ++ concatMap (exprRefs . snd) fs
  ELoc _ x -> exprRefs x
  _ -> []
  where
    stmtRefs (SBind _ e) = exprRefs e
    stmtRefs (SBindPat _ e) = exprRefs e
    stmtRefs (SLet ds) = declsRefs ds
    stmtRefs (SExpr e) = exprRefs e
