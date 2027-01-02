{-# LANGUAGE DeriveDataTypeable #-}
{-# LANGUAGE LambdaCase #-}

-- | The type checker's monad: unification, instantiation, and the solver
-- that turns class constraints into dictionaries.
module Hago.TcMonad where

import Control.Monad
import Control.Monad.Except
import Control.Monad.State
import Data.Char (isAlpha, isDigit)
import Data.Data (Data)
import qualified Data.IntMap as IM
import qualified Data.IntSet as IS
import Data.List (intercalate, isInfixOf, isPrefixOf, nub, sortOn, (\\))
import qualified Data.Map as M
import Data.Maybe (isJust, isNothing)
import qualified Data.Set as S
import Hago.Core
import Hago.Syntax (Loc, Name, fieldOf, showLoc, tupleArity, unqual)

-- | An instance: its name, its type variables (those of the type that
-- chooses it first), its context, and its types, one per class parameter.
data InstHead = InstHead {ihId :: Name, ihVars :: [Name], ihCtx :: [Pred], ihHead :: [Type]}
  deriving (Show, Data)

data Env = Env
  { envVars :: M.Map Name (Scheme, Bool)   -- ^ scheme, and whether it is a recursive group member
  , envCons :: M.Map Name ConInfo
  , envTypes :: M.Map Name Int             -- ^ type constructors and their arity
  , envKinds :: M.Map Name [Int]           -- ^ how many arguments each parameter of a data type takes, where one takes any
  , envClasses :: M.Map Name ClassInfo
  , envInsts :: M.Map (Name, Name) InstHead
      -- ^ by class and type constructor; an instance whose type is not the
      -- constructor applied to distinct variables (FlexibleInstances), by
      -- the constructor and that type, as "T Int" (see 'instancesFor')
  , envGivens :: [(Pred, Dict)]            -- ^ constraints available as dictionary parameters
  , envRecords :: M.Map Name Record        -- ^ the fields of each record type
  , envLocal :: S.Set Name                 -- ^ the local variables in scope
  , envMono :: [Type]                      -- ^ the types of everything not generalised yet
  , envCalls :: M.Map Name (Name, [(Name, Type)])
      -- ^ local functions moved to the top: the new name, and the variables passed to it
  , envSigVars :: M.Map Name Type
      -- ^ the type variables of the signatures around, by the name written (see 'checkSigVars')
  , envSigKinds :: M.Map Name Int          -- ^ how many types each of those takes
  , envUnsigned :: S.Set Name              -- ^ the definitions at the top of a module without a signature
  , envLocalSigs :: M.Map Name [(Name, Type)]
      -- ^ the local definitions with a signature: its type variables, in its
      -- order, and what each is in the definition's scheme (see 'instantiateAt')
  }

-- | A record type: its constructors, and each field's laziness, type (over
-- the type's parameters) and position in the constructors that have it.
data Record = Record {recParams :: [Name], recCons :: [Name], recFields :: M.Map Name (Bool, Type, [(Name, Int)])}
  deriving (Show, Data)

data St = St
  { stNext :: Int
  , stSub :: Subst
  , stWanted :: [(Int, Pred, Maybe Loc)]   -- ^ constraints waiting to be solved, by hole, with where they arose
  , stSolved :: IM.IntMap Dict
  , stLoc :: Maybe Loc                     -- ^ the innermost expression or pattern being checked
  , stLifted :: [(TopBind, [Name])]        -- ^ local functions moved to the top, with their own type variables
  , stTaken :: S.Set Name                  -- ^ the names at the top of the module, those moved there among them
  , stModule :: Name                       -- ^ the module being checked, which names what it moves to the top
  , stSpellings :: ([Name], [Name])        -- ^ how each value, and each type or class, in scope at the top can be written, to suggest
  , stHoles :: [Hole]                      -- ^ the holes of the definition being checked, last first
  , stArg :: Maybe String                  -- ^ which argument of which function is being checked, for an error to say
  , stArgOf :: IM.IntMap String            -- ^ that, for each waiting constraint that arose in an argument
  , stLiterals :: IS.IntSet                -- ^ the constraints of the literals with a decimal point, for an error's hint
  , stTypeArgs :: IS.IntSet                -- ^ the constraints on what a type argument fixes, for an error's hint
  , stSayType :: IM.IntMap String          -- ^ for a constraint of a name with a signature, the name with a type argument for it: read @T
  , stHidden :: Maybe [Hidden]
    -- ^ what the patterns being checked open of constructors that hide types;
    -- Nothing where none may be matched (a lambda's patterns)
  , stBigLiterals :: [(Maybe Loc, Type, Integer)] -- ^ the integer literals too big for an Int, with their types, which must not be Int
  , stQualifiers :: M.Map Loc [(Name, Type)]
    -- ^ the types of what the qualifiers of a guard match or define, by where
    -- they are, for the second time they are checked (see 'sameAsBefore')
  , stIn :: [Name]                         -- ^ the definitions being checked, innermost first
  , stReports :: [TcErr]                   -- ^ the holes and the errors kept so far, last first: errors once the module is checked
  , stDropped :: [(Maybe Loc, Either String Name, Type)]
    -- ^ what an action gives that nothing will look at, in the definition being checked, last first: where,
    -- the line of a do, for an error to say, or the function that leaves it out, and its type (see 'reportLost')
  , stDebug :: [(Loc, Name)]               -- ^ the uses of Debug.Trace, last first, for a warning
  , stMarks :: Bool                        -- ^ whether bodies get the marks of their lines (see 'markedAt')
  , stFields :: M.Map Name [Name]          -- ^ the record types whose fields are visible here, by field
  , stOpened :: S.Set Name                 -- ^ the types whose constructors their modules export: their fields can be used
                                           --   where the type is known, though this module does not import the constructors
  , stSeen :: Maybe [Seen]                 -- ^ what an editor can ask of, last first, if one is to
  }

-- | A name in the source, for an editor: where it is, its internal name, its
-- type there; of a field, the type it is of; and of a hole, the local
-- variables in scope.
data Seen = Seen {snLoc :: Loc, snName :: Name, snType :: Type, snOf :: Maybe Type, snLocals :: [(Name, Scheme)]}

-- | Keeps a name where the checker is, if an editor is to ask.
see :: Name -> Type -> Maybe Type -> [(Name, Scheme)] -> TC ()
see x t of' locals = modify $ \s -> case (stSeen s, stLoc s) of
  (Just seen, Just l) -> s {stSeen = Just (Seen l x t of' locals : seen)}
  _ -> s

-- | What was seen, with what is known of the types by now.
seenSoFar :: St -> [Seen]
seenSoFar s = [n {snType = z (snType n), snOf = z <$> snOf n, snLocals = [(v, Forall vs ps (z t)) | (v, Forall vs ps t) <- snLocals n]} | n <- concat (stSeen s)]
  where z = zonk (stSub s)

-- | What a pattern of an existential constructor opens: the rigid type
-- variables that stand for what it hides, the constraints its context gives
-- on them with the names of their dictionaries, and the constructor.
data Hidden = Hidden {hSkolems :: [Name], hGivens :: [(Pred, Name)], hCon :: Name}

-- | The name of the rigid variable for the hidden type v of the n-th
-- pattern that opens one, which errors show as v ('pretty').
hiddenVar :: Int -> Name -> Name
hiddenVar n v = "ex'" ++ show n ++ "'" ++ v

isHiddenVar :: Name -> Bool
isHiddenVar = isPrefixOf "ex'"

-- | The state checking starts from.
initialSt :: Bool -> Name -> ([Name], [Name]) -> M.Map Name [Name] -> S.Set Name -> Bool -> St
initialSt marks m spelt fields opened looking = St
  { stNext = 0, stSub = IM.empty, stWanted = [], stSolved = IM.empty, stLoc = Nothing, stLifted = [], stTaken = S.empty
  , stModule = m, stSpellings = spelt, stHoles = [], stArg = Nothing, stArgOf = IM.empty, stLiterals = IS.empty, stTypeArgs = IS.empty, stSayType = IM.empty, stHidden = Nothing, stBigLiterals = [], stQualifiers = M.empty, stIn = []
  , stReports = [], stDropped = [], stDebug = [], stFields = fields, stOpened = opened, stMarks = marks
  , stSeen = if looking then Just [] else Nothing }

-- | A hole, _ or _name where an expression goes: where, its name, its type,
-- and the local variables in scope there.
data Hole = Hole (Maybe Loc) Name Type [(Name, Scheme)]

-- | An error: where, inside which definitions (outermost first), and what.
data TcErr = TcErr (Maybe Loc) [Name] String Kept

-- | What was known when an error was thrown, which the state loses: the
-- errors kept (see 'recovering'), and what an editor can ask of.
data Kept = Kept {kpReports :: [TcErr], kpSeen :: [Seen]}

type TC = StateT St (Either TcErr)

throw :: String -> TC a
throw msg = do
  l <- gets stLoc
  kept <- gets (\s -> Kept (stReports s) (seenSoFar s))
  throwError (TcErr l [] msg kept)

-- | Checks a part of the module that others do not need checked to be: if it
-- fails its error is kept, checking goes on with something in its place, and
-- they are all reported together (see typecheckModule). An error after others
-- of the same part is not kept, since it may only come from them.
recovering :: a -> TC a -> TC a
recovering = recoveringIf True

-- | The same, unless the part uses something whose type is not known because
-- it has an error itself: then it may only be wrong for that.
recoveringIf :: Bool -> a -> TC a -> TC a
recoveringIf sound other act = act `catchError` \(TcErr l cs m kept) -> do
  before <- gets stReports
  within <- gets (reverse . stIn)
  here <- gets stLoc
  modify (\s -> s { stReports = if length (kpReports kept) > length before then kpReports kept else if not sound && not ("not in scope: " `isPrefixOf` m) then before else TcErr (maybe here Just l) (within ++ cs) m (Kept [] []) : before
                  , stSeen = kpSeen kept <$ stSeen s })
  pure other

withCtx :: Name -> TC a -> TC a
withCtx n act
  -- the name the parser gives a pattern binding is no help in a message
  | take 3 (unqual n) == "_pb" = act
  | otherwise = do
      modify (\s -> s {stIn = n : stIn s})
      r <- act `catchError` \(TcErr l cs m kept) -> throwError (TcErr l (n : cs) m kept)
      modify (\s -> s {stIn = drop 1 (stIn s)})
      pure r

-- | Checks an argument, saying which one it is to the errors of the
-- constraints that arise in it, which are solved later (see newHole).
withArg :: Maybe String -> TC a -> TC a
withArg note act = do
  old <- gets stArg
  modify (\s -> s {stArg = note})
  r <- act
  modify (\s -> s {stArg = old})
  pure r

-- | An error that says which argument it is in: after its first line, unless
-- it says so already.
inArgument :: String -> String -> String
inArgument note m
  | "\n\nThis is " `isInfixOf` m = m
  | otherwise = let (headline, details) = break (== '\n') m in headline ++ note ++ details

withLoc :: Loc -> TC a -> TC a
withLoc l act = do
  old <- gets stLoc
  modify (\s -> s {stLoc = Just l})
  r <- act
  modify (\s -> s {stLoc = old})
  pure r

atLoc :: Maybe Loc -> TC a -> TC a
atLoc = maybe id withLoc

-- | file:line:col: in f, in g: message. Without a location, the file alone.
formatErr :: FilePath -> TcErr -> String
formatErr file (TcErr l cs m _) =
  maybe file showLoc l ++ ": " ++ (if null cs then "" else "in " ++ intercalate ", in " (map unqual cs) ++ ": ") ++ m

next :: TC Int
next = do
  n <- gets stNext
  modify (\s -> s {stNext = n + 1})
  pure n

fresh :: TC Type
fresh = TMeta <$> next

-- | A local name no program can write.
uniq :: String -> TC Name
uniq prefix = (("_" ++ prefix) ++) . show <$> next

zonkT :: Type -> TC Type
zonkT t = gets (\s -> zonk (stSub s) t)

bindMeta :: Int -> Type -> TC ()
bindMeta m t = modify (\s -> s {stSub = IM.insert m t (stSub s)})

-- | Makes two types the same. When they differ inside, the error names the
-- innermost types that differ, and the whole ones (see unifyIn).
unify :: Type -> Type -> TC ()
unify x y = unifyIn (x, y) x y

unifyIn :: (Type, Type) -> Type -> Type -> TC ()
unifyIn whole x y = do
  x' <- zonkT x
  y' <- zonkT y
  go x' y'
  where
    inner = unifyIn whole
    go (TMeta m) (TMeta n) | m == n = pure ()
    go (TMeta m) t = bindVar m t (selfHolding (TMeta m) t)
    go t (TMeta m) = bindVar m t (selfHolding t (TMeta m))
    go (TVar a) (TVar b) | a == b = pure ()
    go (TCon c ts) (TCon d us) | c == d, length ts == length us = zipWithM_ inner ts us
    go (TFun a b) (TFun c d) = inner a c >> inner b d
    -- f a against a known application: f takes the constructor with one argument fewer
    go (TApp f a) (TApp g b) = inner f g >> inner a b
    go (TApp f a) (TCon c us@(_ : _)) = inner f (TCon c (init us)) >> inner a (last us)
    go (TCon c us@(_ : _)) (TApp f a) = inner (TCon c (init us)) f >> inner (last us) a
    go (TApp f a) (TFun b r) = inner f (TCon "->" [b]) >> inner a r
    go (TFun b r) (TApp f a) = inner (TCon "->" [b]) f >> inner r a
    go _ _ = do
      x' <- zonkT x
      y' <- zonkT y
      wx <- zonkT (fst whole)
      wy <- zonkT (snd whole)
      mismatch (wx, wy) x' y' (mismatchHint x' y')
    mismatch (wx, wy) x' y' hints =
      let wholeTypes
            | (wx, wy) == (x', y') = ""
            | otherwise = "\n\nThe whole types:\n\n    expected: " ++ shown wy wx ++ "\n         got: " ++ shown wx wy
          -- two types of the same name, from different modules, are told
          -- apart, and so is a hidden type from a variable of its name
          shown a b
            | pretty a /= pretty b = pretty a
            | hidden a = "the hidden " ++ pretty a
            | otherwise = prettyWith id a
       in throw ("type mismatch: expected " ++ shown y' x' ++ ", got " ++ shown x' y' ++ wholeTypes ++ hints)
    -- what turns one into the other, for mixes common enough to name
    mismatchHint got want = case hint of
      "" -> ""
      h -> "\n\nHint: " ++ h
      where
        hint
          | hidden got || hidden want =
              let v = pretty (if hidden got then got else want)
               in v ++ " here is a type a constructor's pattern hides (an existential type): it is known only inside \
                  \the match that opens it, which can use it as the constructor's context says, but cannot give it out."
          | isString got && listLike want || isString want && listLike got =
              "a String is not a list: unpack turns it into a [Char], and pack turns one back; \
              \Data.String has its functions, as S.uncons and S.length."
          | TCon "Maybe" [t] <- got, t == want =
              article got ++ " is not " ++ article want ++ ": in Hago head, last, (!!), lookup, read, maximum and digitToInt give a Maybe, \
              \which is Nothing when there is no value. Match it with case, or give a default with fromMaybe."
          | TCon "Maybe" [t] <- want, t == got = "Just turns a value into " ++ article want ++ "."
          | got == tInt, want == tDouble = "fromIntegral turns an Int into a Double."
          | TCon "Integer" [] <- got, want == tInt = "fromIntegral turns an Integer into an Int, which has 64 bits."
          | got == tInt, TCon "Integer" [] <- want = "fromIntegral turns an Int into an Integer."
          | got == tDouble, want == tInt = "round, truncate, floor and ceiling turn a Double into an Int."
          | want == TCon "String" [], got `elem` [tInt, tDouble, tBool, tChar] = "show turns " ++ article got ++ " into a String."
          | TCon "IO" [t] <- got, t == want =
              "an action is not its result: in a do block, x <- action runs it and names what it gives."
          | TCon "IO" [t] <- want, t == got = "pure turns a value into an action that gives it."
          | TFun _ _ <- got, resultOf got == want = "a function is not its result: is an argument missing?"
          | TFun _ _ <- want, notFun got = "this is a value, where a function is expected: is it given too many arguments?"
          | otherwise = partHint got want
    article (TVar v) = "the " ++ v ++ " in it"
    article t = let w = pretty t in (if take 1 w `elem` map pure "AEIOU" then "an " else "a ") ++ w
    resultOf = \case
      TFun _ r -> resultOf r
      t -> t
    notFun = \case
      TFun _ _ -> False
      TMeta _ -> False
      TVar _ -> False
      _ -> True
    hidden = \case
      TVar v -> isHiddenVar v
      _ -> False
    isString t = t == TCon "String" []
    listLike = \case
      TCon "[]" [_] -> True
      TApp _ _ -> True
      _ -> False
    bindVar m t holds
      | m `elem` metas t = holds
      | otherwise = bindMeta m t
    -- one of the types, not known yet, is a part of the other, so it would
    -- hold itself: an element where its list goes, a pair where one of its
    -- parts does. What is not known is named, so that the part is seen
    selfHolding got want = do
      wx <- zonkT (fst whole)
      wy <- zonkT (snd whole)
      let named = nameMetas [want, got, wy, wx]
          (got', want') = (named got, named want)
      mismatch (named wx, named wy) got' want' $ case mismatchHint got' want' of
        "" | TFun a _ <- got', a == want' ->
          "\n\nHint: a function is given here to itself, or to one that takes what it takes: is it missing its argument?"
        "" -> "\n\nHint: the " ++ pretty (if got' `partOf` want' then got' else want') ++ " in both is the same type, which cannot hold itself: \
              \is something missing around one of them, or one too many around the other?"
        h -> h
    partOf t = \case
      u | u == t -> True
      TCon _ ts -> any (partOf t) ts
      TFun a b -> partOf t a || partOf t b
      TApp f a -> partOf t f || partOf t a
      _ -> False
    -- one is a part of the other: an element and its list, a pair and what
    -- is in it
    partHint got want
      | TCon "[]" [t] <- want, t == got =
          "this is one value, where a list of them is expected: [x] is the list of x alone, and x : xs puts x before the list xs."
      | TCon "[]" [t] <- got, t == want =
          "this is a list, where one of its elements is expected; what joins two lists is ++."
      | TCon c ts <- got, Just n <- tupleArity c, want `elem` ts =
          "this is a " ++ tuple n ++ ", where only " ++ part ts want ++ " is expected: give that alone, or take the "
            ++ tuple n ++ " apart with a pattern."
      | TCon c ts <- want, Just n <- tupleArity c, got `elem` ts =
          "this is only " ++ part ts got ++ " of the " ++ tuple n ++ " that is expected."
      | otherwise = ""
    tuple n = if n == 2 then "pair" else "tuple"
    part :: [Type] -> Type -> String
    part ts t
      | length (filter (== t) ts) > 1 = "one part"
      | otherwise = "the " ++ ordinal (length (takeWhile (/= t) ts)) ++ " part"

-- | The types left unknown in some types, and the type variables the
-- compiler names, as type variables a, b, c... apart from those written.
nameMetas :: [Type] -> Type -> Type
nameMetas ts = go
  where
    internal v = "_" `isPrefixOf` v || '#' `elem` v
    used = S.fromList (filter (not . internal) (concatMap tyVarsOf ts))
    pool = [v | v <- map pure ['a' .. 'z'] ++ ["t" ++ show i | i <- [1 :: Int ..]], not (S.member v used)]
    names = M.fromList (zip (nub (concatMap unknowns ts)) pool)
    unknowns = \case
      TMeta m -> [Left m]
      TVar v | internal v -> [Right v]
      TCon _ as -> concatMap unknowns as
      TFun a b -> unknowns a ++ unknowns b
      TApp f a -> unknowns f ++ unknowns a
      _ -> []
    go = \case
      TMeta m -> maybe (TMeta m) TVar (M.lookup (Left m) names)
      TVar v | internal v -> maybe (TVar v) TVar (M.lookup (Right v) names)
      TCon c as -> TCon c (map go as)
      TFun a b -> TFun (go a) (go b)
      TApp f a -> TApp (go f) (go a)
      other -> other

metas :: Type -> [Int]
metas = \case
  TMeta m -> [m]
  TCon _ ts -> concatMap metas ts
  TFun a b -> metas a ++ metas b
  TApp f x -> metas f ++ metas x
  TVar _ -> []

substT :: M.Map Name Type -> Type -> Type
substT = substTV

-- | A new constraint to solve; returns the hole its dictionary will fill.
newHole :: Pred -> TC Dict
newHole p = do
  h <- next
  modify (\s -> s {stWanted = (h, p, stLoc s) : stWanted s, stArgOf = maybe id (IM.insert h) (stArg s) (stArgOf s)})
  pure (DHole h)

-- | The constraint of a literal with a decimal point, which an error about
-- it says.
literalHole :: Pred -> TC Dict
literalHole p = do
  d <- newHole p
  case d of
    DHole h -> modify (\s -> s {stLiterals = IS.insert h (stLiterals s)})
    _ -> pure ()
  pure d

-- | Fresh type variables for the scheme, and a hole for each constraint.
instantiate :: Scheme -> TC (Type, [Type], [Dict])
instantiate (Forall vs ps t) = do
  ms <- mapM (const fresh) vs
  let s = M.fromList (zip vs ms)
  ds <- mapM (\(IsIn c pts) -> newHole (IsIn c (map (substT s) pts))) ps
  pure (substT s t, ms, ds)

-- | The same, for a name used with type arguments, f @t: given the name as
-- errors write it, its type variables in the order its signature has them,
-- what each is in the scheme, and the arguments, read by the function. A
-- constraint on a type given so is reported where the argument is.
instantiateAt :: Env -> String -> [(Name, Type)] -> [(Loc, a)] -> (Name -> Int -> a -> TC (Maybe Type)) -> Scheme -> TC (Type, [Type], [Dict])
instantiateAt env name order args typeOf sc@(Forall vs ps t) = do
  ms <- mapM (const fresh) vs
  let s = M.fromList (zip vs ms)
      takes = length order
      shown = "\n\n    " ++ name ++ " :: " ++ prettyScheme (envClasses env) sc
      kinds = schemeKinds env sc
  forM_ (take 1 (drop takes args)) $ \(l, _) -> withLoc l . throw $ case map fst order of
    [] -> name ++ " takes no type argument, as its type has no variables:" ++ shown
    ovs -> name ++ " takes " ++ show takes ++ (if takes == 1 then " type argument, for " else " type arguments, for ") ++ joinAnd ovs
      ++ ", and this is one more:" ++ shown
  given <- forM (zip order args) $ \((v, vt), (l, a)) -> withLoc l $ do
    ty <- typeOf v (maximum (0 : [k | u <- typeKeys vt, Just k <- [M.lookup u kinds]])) a
    forM_ ty $ \ty' -> unify ty' (substT s vt)
    pure [(u, l) | isJust ty, u <- tyVarsOf vt]
  let at = M.fromList (concat given)
      position v = length (takeWhile ((/= TVar v) . snd) order)
  ds <- forM ps $ \(IsIn c pts) -> do
    let p = IsIn c (map (substT s) pts)
        -- the type that chooses the instance, if it is given, or else another
        places = [l | u <- tyVarsOf (keyOf env (IsIn c pts)) ++ concatMap tyVarsOf pts, Just l <- [M.lookup u at]]
    case places of
      l : _ -> do
        d <- withLoc l (withArg (Just ("\n\n" ++ name ++ " needs it:" ++ shown)) (newHole p))
        onHole d (\h st -> st {stTypeArgs = IS.insert h (stTypeArgs st)})
        pure d
      [] -> do
        d <- newHole p
        case keyOf env (IsIn c pts) of
          TVar v | i <- position v, i < takes ->
            onHole d (\h st -> st {stSayType = IM.insert h (name ++ concat (replicate i " @_") ++ " @T") (stSayType st)})
          _ -> pure ()
        pure d
  pure (substT s t, ms, ds)
  where
    onHole d f = case d of
      DHole h -> modify (f h)
      _ -> pure ()

-- | How many types each type variable of a scheme takes, where it takes any:
-- those it is applied to, or those the class or the data type it is given to
-- says. A type not known yet counts as a variable (see 'typeKeys').
schemeKinds :: Env -> Scheme -> M.Map Name Int
schemeKinds env (Forall _ ps t) = M.unionsWith max (go t : map pred' ps)
  where
    pred' (IsIn c ts) = M.unionsWith max (given (maybe [] clsKinds (M.lookup c (envClasses env))) ts : map go ts)
    given ks ts = M.fromListWith max [(u, k) | (k, v) <- zip ks ts, k > 0, u <- typeKeys v]
    go = applied (0 :: Int)
    applied n = \case
      TApp f x -> M.unionWith max (applied (n + 1) f) (go x)
      TCon c ts -> M.unionsWith max (given (M.findWithDefault [] c (envKinds env)) ts : map go ts)
      TFun a b -> M.unionWith max (go a) (go b)
      v -> M.fromList [(u, n) | n > 0, u <- typeKeys v]

-- | The name of a type variable, or one for a type not known yet.
typeKeys :: Type -> [Name]
typeKeys = \case
  TVar v -> [v]
  TMeta m -> ["?" ++ show m]
  _ -> []

-- | An environment where the given constraints, and their superclasses, are
-- available as dictionary parameters.
withGivens :: Env -> [Pred] -> Env
withGivens env ps = env {envGivens = withSupers env [(p, DParam (dictName p)) | p <- ps]}

-- | Given constraints, and their superclasses, each with its dictionary.
withSupers :: Env -> [(Pred, Dict)] -> [(Pred, Dict)]
withSupers env = concatMap close
  where
    close (p@(IsIn c ts), d) =
      (p, d) : concat
        [ close (IsIn s (map (substT sub) sts), DSuper d s)
        | Just ci <- [M.lookup c (envClasses env)]
        , let sub = M.fromList (zip (clsVars ci) ts)
        , IsIn s sts <- clsSupers ci ]

-- | The position of the type that chooses an instance of the class: the
-- only one in a class with one parameter, the one the others depend on in
-- a class with several.
keyPos :: Env -> Name -> Int
keyPos env c = maybe 0 clsKey (M.lookup c (envClasses env))

keyOf :: Env -> Pred -> Type
keyOf env (IsIn c ts) = ts !! keyPos env c

-- | The types the key determines.
dependents :: Env -> Pred -> [Type]
dependents env (IsIn c ts) = [t | (i, t) <- zip [0 ..] ts, i /= keyPos env c]

showPred :: Pred -> String
showPred p = concat (predTexts id [p])

-- | Constraints as written: a class with its types (Show a), and the fields
-- a type has together ({ name :: String, age :: Int } r), each type
-- through the function given.
predTexts :: (Type -> Type) -> [Pred] -> [String]
predTexts f = \case
  [] -> []
  IsIn c [r, a] : rest | Just l <- fieldOf c ->
    let on q = case q of
          IsIn c' [r', a'] | Just l' <- fieldOf c', r' == r -> Just (l', a')
          _ -> Nothing
        fields = (l, a) : [la | Just la <- map on rest]
     in ("{ " ++ intercalate ", " [l' ++ " :: " ++ pretty (f a') | (l', a') <- fields] ++ " } " ++ prettyAtom (f r))
          : predTexts f [q | q <- rest, isNothing (on q)]
  IsIn c ts : rest -> unwords (unqual c : map (prettyAtom . f) ts) : predTexts f rest

-- | Whether only a signature shows all of a constructor: its context, when it
-- hides types, or the order of its type variables, which type arguments
-- follow, when it is not that of its type's parameters.
bySignature :: ConInfo -> Bool
bySignature ci = not (null (ciExists ci)) || ciOrder ci /= ciParams ci

-- | A constructor's signature, as a data type with where declares it: K ::
-- Show b => a -> b -> T a. The types with a constructor that needs it are
-- shown so (see 'bySignature').
conSignature :: Name -> [Name] -> Name -> ConInfo -> String
conSignature t params k ci =
  named ++ " :: " ++ forallText id (ciOrder ci) (ciContext ci) whole ++ contextText id (ciContext ci) ++ pretty whole
  where
    whole = foldr TFun (TCon t (map TVar params)) [if lz then TCon "Lazy" [ft] else ft | (lz, ft) <- ciFields ci]
    base = unqual k
    named = case base of
      c : _ | not (isAlpha c) -> "(" ++ base ++ ")"
      _ -> base

-- | The forall a type is shown with when its variables, which type arguments
-- follow, are not in the order it shows them: "forall b a. ", or "". The
-- names the compiler gives those of a definition without a signature, which
-- takes none, have no order.
forallText :: (Name -> Name) -> [Name] -> [Pred] -> Type -> String
forallText shown vs ps t
  | null vs || shownOrder == vs || any made vs = ""
  | otherwise = "forall " ++ unwords (map shown vs) ++ ". "
  where
    shownOrder = nub (preds ps ++ tyVarsOf t)
    preds = \case
      [] -> []
      IsIn c [r, a] : rest | Just _ <- fieldOf c ->
        let (same, others) = span' (\case { IsIn c' [r', _] -> isJust (fieldOf c') && r' == r; _ -> False }) rest
         in concatMap tyVarsOf (a : [a' | IsIn _ [_, a'] <- same] ++ [r]) ++ preds others
      IsIn _ ts : rest -> concatMap tyVarsOf ts ++ preds rest
    span' p xs = (filter p xs, filter (not . p) xs)
    made = \case
      '_' : _ -> True
      't' : ds | (_ : _, '_' : is@(_ : _)) <- span isDigit ds -> all isDigit is
      _ -> False

-- | A context as written: "", "Eq a => ", "(Eq a, Show a) => ".
contextText :: (Type -> Type) -> [Pred] -> String
contextText f ps = case predTexts f ps of
  [] -> ""
  [p] -> p ++ " => "
  qs -> "(" ++ intercalate ", " qs ++ ") => "

-- | Chooses the instance's types for a constraint whose key is its type:
-- those of the key, and fresh ones for the variables only the context
-- fixes. The dependency makes the other types the instance's.
byInstance :: Env -> InstHead -> Pred -> TC (M.Map Name Type)
byInstance env ih p@(IsIn c _) = case keyOf env (IsIn c (ihHead ih)) of
  TCon _ hs | all isVar hs -> do
    let keyVars = tyVarsOf (keyOf env (IsIn c (ihHead ih)))
        kts = case keyOf env p of
          TCon _ ts -> ts
          _ -> []
    others <- mapM (\v -> (,) v <$> fresh) (filter (`notElem` keyVars) (ihVars ih))
    let s = M.fromList (zip keyVars kts ++ others)
    zipWithM_ unify (dependents env p) (map (substT s) (dependents env (IsIn c (ihHead ih))))
    pure s
  -- a flexible instance's type: the constraint's must be it, with its
  -- variables standing for whatever is in their place
  hk -> do
    s <- M.fromList <$> mapM (\v -> (,) v <$> fresh) (ihVars ih)
    unify (substT s hk) (keyOf env p)
    zipWithM_ unify (dependents env p) (map (substT s) (dependents env (IsIn c (ihHead ih))))
    pure s
  where
    isVar = \case
      TVar _ -> True
      _ -> False

-- | The instances of a class for a type constructor: the one for the
-- constructor applied to variables, or those for it applied to types
-- (FlexibleInstances), whose keys follow its name and a space.
instancesFor :: Env -> Name -> Name -> [InstHead]
instancesFor env c k =
  [ ih | ((c', k'), ih) <- M.toList (M.takeWhileAntitone (<= (c, k ++ "!")) (M.dropWhileAntitone (< (c, k)) (envInsts env)))
  , c' == c, k' == k || (k ++ " ") `isPrefixOf` k' ]

-- | The instances that may be the one for a constraint, as far as its type
-- is known: a type not known yet may be anything.
candidates :: Env -> Pred -> [InstHead]
candidates env p@(IsIn c _) = case keyOf env p of
  TCon kc _ -> [ih | ih <- instancesFor env c kc, mayMatch (keyOf env (IsIn c (ihHead ih))) (keyOf env p)]
  TFun _ _ -> [ih | ih <- instancesFor env c "->", mayMatch (keyOf env (IsIn c (ihHead ih))) (keyOf env p)]
  _ -> []

-- | Whether an instance's type (its variables stand for anything) may be a
-- type whose unknown parts (unification variables) may be anything.
mayMatch :: Type -> Type -> Bool
mayMatch h t = case (h, t) of
  (TVar _, _) -> True
  (_, TMeta _) -> True
  (TCon a as, TCon b bs) -> a == b && length as == length bs && and (zipWith mayMatch as bs)
  (TFun a b, TFun c d) -> mayMatch a c && mayMatch b d
  (TApp f x, TApp g y) -> mayMatch f g && mayMatch x y
  (_, TApp _ _) -> True
  _ -> False

-- | Whether two instances' types are the same for some types in place of
-- their variables: then a constraint could be either, and both cannot be.
overlap :: Type -> Type -> Bool
overlap a b = case go M.empty (rename "l" a) (rename "r" b) of
    Just _ -> True
    Nothing -> False
  where
    rename tag = substTV' (\v -> TVar (tag ++ v))
    substTV' f = \case
      TVar v -> f v
      TCon k ts -> TCon k (map (substTV' f) ts)
      TFun x y -> TFun (substTV' f x) (substTV' f y)
      TApp x y -> TApp (substTV' f x) (substTV' f y)
      x -> x
    go s x y = case (walk s x, walk s y) of
      (TVar v, t) -> bind s v t
      (t, TVar v) -> bind s v t
      (TCon k xs, TCon k' ys) | k == k', length xs == length ys -> foldM (\s' (x', y') -> go s' x' y') s (zip xs ys)
      (TFun x1 x2, TFun y1 y2) -> go s x1 y1 >>= \s' -> go s' x2 y2
      (TApp x1 x2, TApp y1 y2) -> go s x1 y1 >>= \s' -> go s' x2 y2
      _ -> Nothing
    walk s = \case
      TVar v | Just t <- M.lookup v s -> walk s t
      t -> t
    bind s v t
      | t == TVar v = Just s
      | v `elem` tyVarsOf (resolve s t) = Nothing
      | otherwise = Just (M.insert v t s)
    resolve s = \case
      TVar v | Just t <- M.lookup v s -> resolve s t
      TCon k ts -> TCon k (map (resolve s) ts)
      TFun x y -> TFun (resolve s x) (resolve s y)
      TApp x y -> TApp (resolve s x) (resolve s y)
      t -> t

-- | Applies the functional dependencies of the waiting constraints whose
-- key is known by now, so what they fix is known while checking goes on:
-- after n <- get, with MonadState Int m given, n is an Int.
improve :: Env -> TC ()
improve env = do
  ws <- gets stWanted
  forM_ [(p, l) | (_, p@(IsIn _ (_ : _ : _)), l) <- ws] $ \(p, l) -> atLoc l (go (8 :: Int) p)
  where
    -- the one instance a constraint can be fixes what its context's
    -- dependencies fix too: PrimMonad p (StateT Int (ST s)) is PrimMonad p
    -- (ST s), so p is s (the depth only stops an instance that leads back
    -- to itself)
    go fuel (IsIn c ts) = when (fuel > 0) $ do
      p <- IsIn c <$> mapM zonkT ts
      let k = keyOf env p
      case [g | (g@(IsIn gc _), _) <- envGivens env, gc == c, keyOf env g == k] of
        g : _ -> zipWithM_ unify (dependents env p) (dependents env g)
        [] -> case candidates env p of
          [ih] -> do
            s <- instanceFor env ih p
            forM_ [IsIn c' (map (substT s) pts) | IsIn c' pts@(_ : _ : _) <- ihCtx ih] (go (fuel - 1))
          _ -> pure ()

-- | Solves every waiting constraint. Constraints on a type constructor are
-- reduced with instances; those on a variable come from the givens; those
-- left on a unification variable are generalised when the variable is in
-- the map (and returned), and defaulted otherwise.
solve :: Env -> M.Map Int Name -> TC [Pred]
solve env gen = fst <$> solveGen env gen

-- | The same, also returning the unification variables generalised because
-- a functional dependency ties them to those in the map: in
-- MonadState s m, generalising m generalises s. The caller binds them, as
-- it binds those in the map.
solveGen :: Env -> M.Map Int Name -> TC ([Pred], [(Int, Name)])
solveGen env gen0 = do
  (ps, extra) <- loop gen0 []
  pure (nub ps, extra)
  where
    loop gen deferred = do
      ws <- gets stWanted
      modify (\s -> s {stWanted = []})
      if null ws
        then finish gen deferred
        else do
          ds <- concat <$> mapM step ws
          loop gen (deferred ++ ds)
    -- a constraint that cannot hold says which argument it arose in, and
    -- so do those its instance asks for
    step w@(h, _, _) = do
      note <- gets (IM.lookup h . stArgOf)
      case note of
        Nothing -> withArg Nothing (step' w)
        Just n -> withArg (Just n) (step' w) `catchError` \(TcErr l cs m kept) ->
          throwError (TcErr l cs (if "no instance" `isPrefixOf` m || fieldError m then inArgument n m else m) kept)
    fieldError m = any (`isInfixOf` takeWhile (/= '\n') m) [" has no field ", "has the type", "not every "]
    step' (h, IsIn c ts, l) = atLoc l $ do
      p <- IsIn c <$> mapM zonkT ts
      visible <- gets stFields
      opened <- gets stOpened
      let k = keyOf env p
      case [(g, d) | (g@(IsIn gc _), d) <- envGivens env, gc == c, keyOf env g == k] of
        -- the dependency fixes the other types to the given's
        (g, d) : _ -> do
          zipWithM_ unify (dependents env p) (dependents env g)
          solved h d >> pure []
        [] -> case (k, candidates env p) of
          (TMeta _, _) -> pure [(h, p, l)]
          -- a field is read only where its type's constructors are visible
          (TCon kc _, [_]) | Just f <- fieldOf c, kc `notElem` M.findWithDefault [] f visible, not (S.member kc opened) ->
            throw ("the fields of " ++ unqual kc ++ " are not visible here: its module does not export its constructors")
          (_, [ih]) -> do
            s <- instanceFor env ih p
            subs <- mapM (\(IsIn c' pts) -> newHole (IsIn c' (map (substT s) pts))) (ihCtx ih)
            solved h (DInst (ihId ih) [s M.! v | v <- ihVars ih] subs)
            pure []
          -- several instances may be it (T Int and T Bool for T _): wait
          -- until what is not known yet is (see finish)
          (_, _ : _ : _) -> pure [(h, p, l)]
          (TVar v, _) | Just f <- fieldOf c ->
            throw ("nothing says that " ++ pretty (TVar v) ++ " has a field " ++ f ++ ": add " ++ showPred p ++ " to the type signature")
          (TVar _, _) -> throw ("no instance for (" ++ showPred p ++ "): add it to the type signature")
          (t, _) | Just f <- fieldOf c -> throw (fieldMissing env visible f t)
          (TCon f [], _) | c == "Enum", f `elem` ["Double", "Float"] ->
            throw ("no instance for Enum " ++ f ++ ": a range of floating-point numbers is not exact; map over a range of Int instead, as in map (\\i -> fromIntegral i / 10) [0 .. 10]")
          _ | c == "Data.HashTable.Key" ->
                throw ("no instance for " ++ showPred p ++ ": the keys of a hash table are the types Go compares \
                       \by value (Int, Char, String, Bool, (), Symbol and tuples of them), and the types of one field \
                       \that wrap one and give their own instance Key; use a Data.Map for other keys")
          _ -> do
            literal <- gets (IS.member h . stLiterals)
            typeArg <- gets (IS.member h . stTypeArgs)
            throw ("no instance for " ++ showPred p ++ (if typeArg then "" else instanceHint literal p))
    finish gen deferred = do
      -- two waiting constraints of a class on the same type agree on the rest
      let tied = [(h, p) | (h, p@(IsIn _ (_ : _ : _)), _) <- deferred]
      forM_ tied $ \(h, p@(IsIn c _)) -> forM_ [q | (h', q@(IsIn c' _)) <- tied, h' > h, c' == c] $ \q -> do
        k1 <- zonkT (keyOf env p)
        k2 <- zonkT (keyOf env q)
        when (k1 == k2) $ zipWithM_ unify (dependents env p) (dependents env q)
      deferred' <- forM deferred $ \(h, IsIn c ts, l) -> do
        ts' <- mapM zonkT ts
        pure (h, IsIn c ts', l)
      let stillMeta = [(h, p, m, l) | (h, p, l) <- deferred', TMeta m <- [keyOf env p]]
          known = [(h, p, l) | (h, p, l) <- deferred', not (isMetaT (keyOf env p))]
          -- waiting between instances (FlexibleInstances): T _ for T Int and T Bool
          (between, resolvedNow) = span' (\(_, p, _) -> length (candidates env p) > 1) known
      -- defaulting may have resolved some of them already
      unless (null resolvedNow) $ modify (\s -> s {stWanted = resolvedNow ++ stWanted s})
      gen' <- close gen stillMeta
      let (generalised, ambiguous) = span' (\(_, _, m, _) -> M.member m gen') stillMeta
      preds <- forM generalised $ \(h, IsIn c ts, _, _) -> do
        let p = IsIn c (map (toVars gen') ts)
        solved h (DParam (dictName p))
        pure p
      forM_ (nub [m | (_, _, m, _) <- ambiguous]) $ \m -> do
        let cs = nub [c | (_, IsIn c _, m', _) <- ambiguous, m' == m]
            (l, first) = case [(l', h) | (h, _, m', l') <- ambiguous, m' == m] of
              (l', h) : _ -> (l', Just h)
              [] -> (Nothing, Nothing)
        visible <- gets stFields
        case (defaultFor cs, [f | c <- cs, Just f <- [fieldOf c]]) of
          (Just t, _) -> bindMeta m t
          (Nothing, f : _) -> atLoc l (throw ("the field " ++ f ++ " belongs to " ++ (case M.findWithDefault [] f visible of { [] -> "several record types"; rs -> joinAnd (map unqual rs) })
            ++ ", and nothing here says which; say it with a type annotation"))
          (Nothing, []) -> do
            say <- gets (\s -> first >>= \h -> IM.lookup h (stSayType s))
            atLoc l (throw ("ambiguous type: nothing fixes the type with " ++ intercalate ", " cs
              ++ maybe "" (\t -> "\n\nHint: a type argument says which it is, " ++ t ++ " for a type T, or an annotation, (e :: T).") say))
      unless (null ambiguous) $
        modify (\s -> s {stWanted = [(h, p, l) | (h, p, _, l) <- ambiguous] ++ stWanted s})
      -- those between instances wait for what the rest fixes; when nothing
      -- more is fixed, nothing will say which instance it is
      case between of
        (_, p@(IsIn c _), l) : _ | null ambiguous && null resolvedNow ->
          atLoc l (throw ("ambiguous type: " ++ showPred p ++ " could be " ++ intercalate " or "
            [unwords (unqual c : map prettyAtom (ihHead ih)) | ih <- candidates env p] ++ "; a type annotation says which"))
        _ -> modify (\s -> s {stWanted = between ++ stWanted s})
      let extra = M.toList (M.difference gen' gen)
      (rest, extra') <- if null ambiguous && null resolvedNow && null between then pure ([], []) else loop gen' []
      pure (preds ++ rest, extra ++ extra')
    -- the variables a generalised constraint's key determines are generalised too
    close gen ds = do
      let new = nub [m | (_, p, k, _) <- ds, M.member k gen, t <- dependents env p, m <- metas t, not (M.member m gen)]
      if null new
        then pure gen
        else do
          vs <- mapM (const (uniq "f")) new
          close (M.union gen (M.fromList (zip new vs))) ds
    toVars gen = \case
      TMeta m | Just v <- M.lookup m gen -> TVar v
      TCon c ts -> TCon c (map (toVars gen) ts)
      TFun a b -> TFun (toVars gen a) (toVars gen b)
      TApp f x -> tApp (toVars gen f) (toVars gen x)
      t -> t
    solved :: Int -> Dict -> TC ()
    solved h d = modify (\s -> s {stSolved = IM.insert h d (stSolved s)})
    span' :: (a -> Bool) -> [a] -> ([a], [a])
    span' p xs = (filter p xs, filter (not . p) xs)
    isMetaT (TMeta _) = True
    isMetaT _ = False

-- | Haskell's defaulting, extended to () for constraints that only ask for
-- equality, order or showing.
defaultFor :: [Name] -> Maybe Type
defaultFor cs
  | any (`elem` ["Fractional", "Floating", "RealFrac", "RealFloat"]) cs = Just tDouble
  | any (`elem` ["Num", "Integral", "Real"]) cs = Just tInt
  | all (`elem` ["Eq", "Ord", "Show"]) cs = Just tUnit
  | otherwise = Nothing

pretty :: Type -> String
pretty = prettyWith unqual

-- | A type with its constructors' names written as the function gives
-- them: id writes them qualified, as two types of the same name in
-- different modules need.
prettyWith :: (Name -> String) -> Type -> String
prettyWith named = go (0 :: Int)
  where
    go _ (TVar v)
      | isHiddenVar v = drop 1 (dropWhile isDigit (drop 3 v))
      | otherwise = v
    go _ (TMeta _) = "_"
    go _ (TCon "[]" [t]) = "[" ++ go 0 t ++ "]"
    go _ (TCon c ts) | take 2 c == "(,", length ts == length c - 1 = "(" ++ intercalate ", " (map (go 0) ts) ++ ")"
    go p (TCon "->" [a]) = paren (p > 1) ("(->) " ++ go 2 a)
    go p (TCon c ts) | take 2 c == "(,", not (null ts) = paren (p > 1) (unwords (c : map (go 2) ts))
    go _ (TCon c []) = named c
    go p (TCon c ts) = paren (p > 1) (unwords (named c : map (go 2) ts))
    go p (TFun a b) = paren (p > 0) (go 1 a ++ " -> " ++ go 0 b)
    go p (TApp f x) = paren (p > 1) (go 1 f ++ " " ++ go 2 x)
    paren True s = "(" ++ s ++ ")"
    paren False s = s

prettyAtom :: Type -> String
prettyAtom t = case t of
  TCon "[]" [_] -> pretty t
  TCon c ts | Just n <- tupleArity c, length ts == n -> pretty t
  TCon _ (_ : _) -> "(" ++ pretty t ++ ")"
  TFun _ _ -> "(" ++ pretty t ++ ")"
  TApp _ _ -> "(" ++ pretty t ++ ")"
  _ -> pretty t

-- | A type with its constraints, as GHCi shows it: variables renamed in
-- the order they appear, a, b, c... for types and f, g, h... for type
-- constructors (m for a monad), and no constraint a superclass of another.
-- The constraints go in the order of the scheme's variables, so that from
-- left to right each variable first appears where the order type arguments
-- are given in has it.
prettyScheme :: M.Map Name ClassInfo -> Scheme -> String
prettyScheme = prettySchemeWith unqual

prettySchemeWith :: (Name -> String) -> M.Map Name ClassInfo -> Scheme -> String
prettySchemeWith shown classes (Forall vars ps t) =
  forallText (\v -> M.findWithDefault v v names) vars kept t ++ context ++ prettyWith shown (rename t)
  where
    order = nub (varsOf t ++ concat [concatMap varsOf ts | IsIn _ ts <- ps] ++ vars)
    applied = nub (heads t ++ concat [concatMap heads ts | IsIn _ ts <- ps])
    monads = [v | IsIn c [TVar v] <- ps, unqual c == "Monad"]
    names = M.fromList (pick order [] )
    pick [] _ = []
    pick (v : vs) used =
      let pool
            | v `elem` monads = ["m", "n"] ++ constructorNames
            | v `elem` applied = constructorNames
            | otherwise = map pure ['a' .. 'e'] ++ ["a" ++ show i | i <- [1 :: Int ..]]
          name = head' [x | x <- pool, x `notElem` used]
       in (v, name) : pick vs (name : used)
    constructorNames = ["f", "g", "h"] ++ ["f" ++ show i | i <- [1 :: Int ..]]
    head' xs = case xs of
      x : _ -> x
      [] -> "t"
    rename = \case
      TVar v -> TVar (M.findWithDefault v v names)
      TCon c ts -> TCon c (map rename ts)
      TFun a b -> TFun (rename a) (rename b)
      TApp f x -> TApp (rename f) (rename x)
      other -> other
    varsOf = \case
      TVar v -> [v]
      TCon _ ts -> concatMap varsOf ts
      TFun a b -> varsOf a ++ varsOf b
      TApp f x -> varsOf f ++ varsOf x
      _ -> []
    heads = \case
      TApp (TVar v) x -> v : heads x
      TApp f x -> heads f ++ heads x
      TCon _ ts -> concatMap heads ts
      TFun a b -> heads a ++ heads b
      _ -> []
    -- the classes a class implies, itself not included
    supers c = case M.lookup c classes of
      Nothing -> []
      Just ci -> let direct = [d | IsIn d _ <- clsSupers ci] in direct ++ concatMap supers direct
    implied (IsIn c ts) = or [c `elem` supers d | IsIn d ts' <- ps, ts' == ts, d /= c]
    position (IsIn _ ts) = case concatMap varsOf ts of
      v : _ -> length (takeWhile (/= v) (vars ++ order))
      [] -> 0
    kept = sortOn position (nub (filter (not . implied) ps))
    context = contextText rename kept

-- | byInstance, saying which field has another type than the one wanted,
-- when the dependency of a field's class fails.
instanceFor :: Env -> InstHead -> Pred -> TC (M.Map Name Type)
instanceFor env ih p = byInstance env ih p `catchError` \e -> case p of
  IsIn c [r, a] | Just f <- fieldOf c, [_, has] <- ihHead ih -> do
    r' <- zonkT r
    a' <- zonkT a
    throw ("the field " ++ f ++ " of " ++ pretty r' ++ " has the type " ++ pretty has ++ ", and here it must be " ++ pretty a')
  _ -> throwError e

-- | Why a type has no instance of a field's class: it has no such field, or
-- not every constructor has it; and which visible types have it.
fieldMissing :: Env -> M.Map Name [Name] -> Name -> Type -> String
fieldMissing env visible f t = case t of
  TCon k _ | Just r <- M.lookup k (envRecords env), Just (_, _, at) <- M.lookup f (recFields r) ->
    "not every " ++ unqual k ++ " has the field " ++ f ++ ": " ++ intercalate ", " (map unqual (recCons r \\ map fst at))
      ++ " does not, so match on the constructor instead"
  _ -> pretty t ++ " has no field " ++ f ++ case [unqual k | k <- M.findWithDefault [] f visible, total k] of
    [] -> ""
    [k] -> "\n\n" ++ k ++ " has it."
    ks -> "\n\nThe types that have it: " ++ joinAnd ks ++ "."
  where
    total k = case M.lookup k (envRecords env) of
      Just r | Just (_, _, at) <- M.lookup f (recFields r) -> null (recCons r \\ map fst at)
      _ -> False

-- | first, second, third... from 0.
ordinal :: Int -> String
ordinal i = case i of
  0 -> "first"
  1 -> "second"
  2 -> "third"
  3 -> "fourth"
  4 -> "fifth"
  _ -> show (i + 1) ++ "th"

-- | a, b and c.
joinAnd :: [String] -> String
joinAnd = \case
  [] -> ""
  [x] -> x
  xs -> intercalate ", " (init xs) ++ " and " ++ last xs

-- | Why a common class is missing for a type, and what was likely meant.
instanceHint :: Bool -> Pred -> String
instanceHint literal (IsIn c ts) = case (unqual c, ts) of
  (cls, [t])
    | cls `elem` ["Num", "Fractional", "Integral", "Real", "RealFrac", "Floating"], nonNumber t ->
        hint (what t ++ " is used as a number here (a literal such as 3, or +, -, * or / on it), and it is not one. \
              \Is a number in the wrong place, or are the arguments in the wrong order?")
    | cls == "Fractional", literal, t `elem` [tInt, TCon "Integer" []] ->
        hint ("a number with a decimal point is fractional, and an " ++ pretty t ++ " is not: leave the point out, \
              \or make the type a Double.")
    | cls `elem` ["Fractional", "Floating", "RealFrac"], t `elem` [tInt, TCon "Integer" []] ->
        hint ("/ divides fractional numbers: div divides " ++ pretty t ++ "s, and fromIntegral turns one into a Double.")
    | cls `elem` ["Show", "Eq", "Ord"], TFun _ _ <- t ->
        hint ("a function cannot be " ++ (if cls == "Show" then "shown" else "compared") ++ ": is an argument missing?")
  _ -> ""
  where
    hint h = "\n\nHint: " ++ h
    what = \case
      TCon "[]" _ -> "a list"
      TCon k _ | tupleArity k /= Nothing -> "a tuple"
      t -> let w = pretty t in (if take 1 w `elem` map pure "AEIOU" then "an " else "a ") ++ w
    nonNumber = \case
      TCon k _ -> k `elem` ["[]", "String", "Bool", "Char", "Maybe", "Either", "()", "IO"] || tupleArity k /= Nothing
      TFun _ _ -> True
      _ -> False
