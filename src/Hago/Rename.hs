{-# LANGUAGE LambdaCase #-}

-- | Resolves names across modules. Every top-level name becomes an internal
-- name qualified by its module ("Geometry.Shapes.area"), so the rest of the
-- compiler sees one flat program. The Prelude keeps its names unqualified,
-- and Main's main is "main".
--
-- Scoping: a name means the nearest thing that has it. Locals shadow
-- everything, a module's own definitions shadow what it imports, and of what
-- it imports, 'nearest' says which: what an import lists, then what the
-- program's own modules give, then the library's and the packages', then the
-- Prelude. Two of the same distance with different meanings are ambiguous.
-- Instances are global, as in Haskell.
module Hago.Rename (Table (..), Renamed (..), builtins, renameModule, moduleQualify, Spelled, tableOf, imported) where

import Control.Monad
import Data.Char (isAlphaNum, isUpper)
import Data.List (intercalate, nub, sort)
import Hago.Suggest (didYouMean)
import qualified Data.Map as M
import Data.Maybe (fromMaybe)
import qualified Data.Set as S
import Hago.Syntax

-- | What a module defines at the top, by surface name.
data Table = Table
  { tVals :: M.Map Name Name               -- ^ functions, constructors, methods, foreign imports
  , tTypes :: M.Map Name Name              -- ^ data types and classes
  , tChildren :: M.Map Name [Name]         -- ^ a type's constructors, a class's methods
  }

data Scope = Scope
  { scOwnVals :: M.Map Name Name
  , scOwnTypes :: M.Map Name Name
  , scVals :: M.Map Name [Name]            -- ^ unqualified imports, possibly ambiguous
  , scTypes :: M.Map Name [Name]
  , scQVals :: M.Map (Name, Name) Name     -- ^ (module or alias, name)
  , scQTypes :: M.Map (Name, Name) Name
  , scFields :: M.Map Name [Name]          -- ^ a field name to the record types that have it, if their constructors are visible
  , scLocals :: S.Set Name
  , scLoc :: Maybe Loc
  , scModule :: Name
  , scPrelude :: Table                     -- ^ what the Prelude exports, for a name an import of it leaves out
  }

type Rn = Either String

moduleQualify :: Name -> Name -> Name
moduleQualify m x
  | m == "Prelude" = x
  | m == "Main" && x == "main" = "main"
  | otherwise = m ++ "." ++ x

tableOf :: Module -> Table
tableOf m = Table vals types children
  where
    q = moduleQualify (modName m)
    ds = modDecls m
    vals = M.fromList [(n, q n) | n <- valueNames]
    types = M.fromList [(n, q n) | n <- [ddName d | DData d <- ds] ++ [t | DType t _ _ <- ds] ++ [c | DClass _ c _ _ _ <- ds]]
    valueNames = nub $
      [n | DBind n _ <- ds] ++ [n | DSig _ ns _ _ <- ds, n <- ns] ++ [n | DForeign _ _ n _ <- ds] ++ [n | DEmbed _ _ n _ <- ds]
        ++ [k | DData d <- ds, ConDecl k _ _ <- ddCons d] ++ methods
    methods = [n | DClass _ _ _ _ body <- ds, DSig _ ns _ _ <- body, n <- ns]
    children = M.fromList $
      [(ddName d, [k | ConDecl k _ _ <- ddCons d]) | DData d <- ds]
        ++ [(c, [n | DSig _ ns _ _ <- body, n <- ns]) | DClass _ c _ _ body <- ds]

-- | The part of a table a module lets others see: its own names, the names
-- it imports, and whole modules it imports (@module M@). Children maps a
-- type's internal name to its constructors or methods.
exportsOf :: M.Map Name [Name] -> [(Import, (M.Map Name Name, M.Map Name Name))] -> Table -> Module -> Rn Table
exportsOf children brought ownT m = case modExports m of
  -- but for what stands for the foreign exports, which no one can write
  Nothing -> pure ownT {tVals = M.filterWithKey (\n _ -> ' ' `notElem` n) (tVals ownT)}
  Just items -> do
    picked <- mapM pick items
    vals <- merge (concatMap fst picked)
    -- the program starts at Main's main, which its export list must have
    when (modName m == "Main" && not (M.member "main" vals)) $
      failExport "main is not in it, and the program starts at main: add it, as in module Main (main) where"
    types <- merge (concatMap snd picked)
    pure (Table vals types (M.map (\i -> M.findWithDefault [] i children) types))
  where
    unq = nearest brought
    -- own names shadow imported ones, as inside the module
    lookupIn ownMap impMap x = case M.lookup x ownMap of
      Just i -> pure (Just i)
      Nothing -> case nub (M.findWithDefault [] x impMap) of
        [] -> pure Nothing
        [i] -> pure (Just i)
        is -> failExport (x ++ " is ambiguous: it could be " ++ intercalate " or " (sort is))
    val = lookupIn (tVals ownT) (unq fst)
    typ = lookupIn (tTypes ownT) (unq snd)
    notDefined x = failExport (x ++ " is not in scope")
    failExport msg = Left (showLoc (modLoc m) ++ ": in the export list of " ++ modName m ++ ": " ++ msg)
    pick = \case
      IVar x -> val x >>= maybe (notDefined x) (\i -> pure ([(x, i)], []))
      IType x sub -> typ x >>= \case
        Nothing -> notDefined x
        Just i -> do
          let kids = case sub of
                SubNone -> []
                SubAll -> M.findWithDefault [] i children
                SubSome ns -> ns
          vs <- forM kids (\k -> fmap ((,) k) <$> val k)
          pure ([v | Just v <- vs], [(x, i)])
      IModule q
        | q == modName m -> pure (M.toList (tVals ownT), M.toList (tTypes ownT))
        | otherwise -> case [bs | (imp, bs) <- brought, not (impQualified imp), fromMaybe (impModule imp) (impAs imp) == q] of
            [] -> failExport ("module " ++ q ++ " is not imported, or only qualified")
            bss -> pure (concatMap (M.toList . fst) bss, concatMap (M.toList . snd) bss)
    merge = foldM add M.empty
    add acc (k, v) = case M.lookup k acc of
      Just v' | v' /= v -> failExport ("two things named " ++ k ++ " are exported: " ++ v' ++ " and " ++ v)
      _ -> pure (M.insert k v acc)

-- | What an import brings, after its list or hiding clause.
imported :: Import -> Table -> (M.Map Name Name, M.Map Name Name)
imported imp t = (M.filterWithKey keepV (tVals t), M.filterWithKey keepT (tTypes t))
  where
    named items = (S.fromList (concatMap valsOf items), S.fromList [x | IType x _ <- items])
    valsOf = \case
      IVar x -> [x]
      IType x SubAll -> M.findWithDefault [] x (tChildren t)
      IType _ (SubSome ns) -> ns
      IType _ SubNone -> []
      IModule _ -> []
    (onlyV, onlyT) = maybe (S.empty, S.empty) named (impOnly imp)
    -- as the Report says, hiding (C) hides a constructor named C too
    (hideV, hideT) = let (vs, ts) = named (impHiding imp) in (S.union vs (S.fromList [x | IType x SubNone <- impHiding imp]), ts)
    keepV k _ = maybe True (const (S.member k onlyV)) (impOnly imp) && not (S.member k hideV)
    keepT k _ = maybe True (const (S.member k onlyT)) (impOnly imp) && not (S.member k hideT)

-- | What each unqualified name can mean, of the imports that bring it those
-- nearest: one that lists it, then the program's own modules, then the
-- library's and the packages', then the Prelude.
nearest :: [(Import, (M.Map Name Name, M.Map Name Name))] -> ((M.Map Name Name, M.Map Name Name) -> M.Map Name Name) -> M.Map Name [Name]
nearest brought f = M.map snd (M.fromListWith closest
  [(k, (distance imp, [v])) | (imp, bs) <- brought, not (impQualified imp), (k, v) <- M.toList (f bs)])
  where
    distance imp
      | impOnly imp /= Nothing = 0 :: Int
      | impOwn imp = 1
      | impModule imp /= "Prelude" = 2
      | otherwise = 3
    closest (d, is) (d', is')
      | d < d' = (d, is)
      | d > d' = (d', is')
      | otherwise = (d, is ++ is')

-- | What renaming a module gives the modules after it.
data Renamed = Renamed
  { rnExports :: M.Map Name Table             -- ^ what each module exports
  , rnChildren :: M.Map Name [Name]           -- ^ a type's or class's internal name to its constructors or methods
  , rnFields :: M.Map Name [(Name, [Name])]   -- ^ a field name to the record types that have it, and their constructors
  }

instance Semigroup Renamed where
  a <> b = Renamed (M.union (rnExports a) (rnExports b)) (M.union (rnChildren a) (rnChildren b)) (M.unionWith (++) (rnFields a) (rnFields b))

instance Monoid Renamed where
  mempty = Renamed M.empty M.empty M.empty

-- | Renames one module, given what the modules before it give: its
-- dependencies come first, so what a module exports, which can include what
-- it imports, is known before anyone imports it. Returns the declarations
-- and what the module gives.
-- | The declarations renamed, what the module gives the ones after it, and
-- every way a value in scope at its top can be written, for errors to
-- suggest.
renameModule :: Renamed -> Module -> Rn ([Decl], Renamed, ([Name], [Name]), M.Map Name [Name], Spelled)
renameModule before m = do
  let ownTable = tableOf m
      q = moduleQualify (modName m)
      ownChildren = M.fromList [(i, M.findWithDefault [] k (tChildren ownTable)) | (k, i) <- M.toList (tTypes ownTable)]
      ownFields = M.fromListWith (++)
        [ (lab, [(q (ddName d), map q ks)])
        | DData d <- modDecls m
        , let ks = [k | ConDecl k _ _ <- ddCons d], lab <- nub (concat [ls | ConDecl _ _ ls <- ddCons d]) ]
      children = M.union (rnChildren before) ownChildren
      fields = M.unionWith (++) (rnFields before) ownFields
  brought <- importsOf (rnExports before) m
  exports <- (if modName m == "Prelude" then withBuiltins else id) <$> exportsOf children brought ownTable m
  (ds, spelt, visibleFields, spelled) <- renameDecls (M.insert (modName m) exports (rnExports before)) brought fields ownTable m
  let given = if modName m == "Prelude" then M.union ownChildren (tChildren builtins) else ownChildren
  pure (ds, Renamed (M.singleton (modName m) exports) given ownFields, spelt, visibleFields, spelled)

-- | What the Prelude exports besides what it defines: the compiler's own
-- types, Bool's constructors, and the primitives a program calls. Their
-- internal names are their names, as the Prelude's are.
builtins :: Table
builtins = Table (same ["True", "False", "putStrLn", "putStr", "getLine", "error", "pack", "unpack", "ord", "chr"])
  (same ["Int", "Integer", "Double", "Float", "Bool", "Char", "String", "IO"]) (M.singleton "Bool" ["False", "True"])
  where
    same ns = M.fromList [(n, n) | n <- ns]

withBuiltins :: Table -> Table
withBuiltins t = Table (M.union (tVals t) (tVals builtins)) (M.union (tTypes t) (tTypes builtins)) (M.union (tChildren t) (tChildren builtins))

-- | Each import of a module, with what it brings.
importsOf :: M.Map Name Table -> Module -> Rn [(Import, (M.Map Name Name, M.Map Name Name))]
importsOf exportTables m = do
  let explicitPrelude = any ((== "Prelude") . impModule) (modImports m)
      implicit = [Import "Prelude" False Nothing Nothing [] False ("", 0, 0) | modName m /= "Prelude", not explicitPrelude]
  forM (modImports m ++ implicit) $ \imp -> case M.lookup (impModule imp) exportTables of
    Nothing -> Left (showLoc (impLoc imp) ++ ": unknown module " ++ impModule imp)
    Just t -> case missing t (fromMaybe [] (impOnly imp)) of
      -- as GHC: a name the module does not export is an error in an import
      -- list, and not in a hiding clause
      x : _ -> Left (showLoc (impLoc imp) ++ ": module " ++ impModule imp ++ " does not export " ++ x ++ instead t x)
      [] -> pure (imp, imported imp t)
  where
    -- one close to it, or all there are, which are what to look at next
    instead t x
      | near@(_ : _) <- didYouMean x names = near
      | null names || length listed > 600 = ""
      | otherwise = "\n\nHint: it exports " ++ listed
      where
        -- a constructor is imported with its type
        names = M.keys (tTypes t) ++ [n | n <- M.keys (tVals t), not (any isUpper (take 1 n))]
        listed = intercalate ", " names
    missing t = concatMap $ \case
      IVar x -> [x | not (M.member x (tVals t))]
      IType x sub
        | not (M.member x (tTypes t)) -> [x]
        | SubSome ns <- sub -> [n ++ " (of " ++ x ++ ")" | n <- ns, n `notElem` M.findWithDefault [] x (tChildren t)]
        | otherwise -> []
      IModule x -> ["module " ++ x]

-- | The fields of a record type can be used wherever one of its constructors
-- is in scope, qualified or not: a type exported abstractly keeps them hidden.
renameDecls :: M.Map Name Table -> [(Import, (M.Map Name Name, M.Map Name Name))] -> M.Map Name [(Name, [Name])] -> Table -> Module -> Rn ([Decl], ([Name], [Name]), M.Map Name [Name], Spelled)
renameDecls exportTables brought fields ownTable m = do
  let prelude = M.findWithDefault (Table M.empty M.empty M.empty) "Prelude" exportTables
      unq = nearest brought
      qual f = M.fromList $
        [((alias, k), v) | (imp, bs) <- brought, let alias = fromMaybe (impModule imp) (impAs imp), (k, v) <- M.toList (f bs)]
          ++ [(("Prelude", k), v) | (k, v) <- M.toList (f (tVals prelude, tTypes prelude))]
          ++ [((modName m, k), v) | (k, v) <- M.toList (f (tVals ownTable, tTypes ownTable))]
      scope = Scope
        { scOwnVals = tVals ownTable
        , scOwnTypes = tTypes ownTable
        , scVals = unq fst
        , scTypes = unq snd
        , scQVals = qual fst
        , scQTypes = qual snd
        , scFields = M.map (\ts -> [t | (t, ks) <- ts, any (`S.member` visible) ks]) fields
        , scLocals = S.empty
        , scLoc = Nothing
        , scModule = modName m
        , scPrelude = prelude
        }
      visible = S.fromList (M.elems (tVals ownTable) ++ concat (M.elems (unq fst)) ++ M.elems (qual fst))
  ds <- together (map (topDecl scope) (modDecls m))
  pure (ds, spellings scope, scFields scope, spelledIn scope)

-- | What is wrong in each declaration, all of it.
together :: [Rn a] -> Rn [a]
together rs = case [e | Left e <- rs] of
  [] -> sequence rs
  errors -> Left (intercalate errorSeparator (nub errors))

-- | The ways the values in scope, and the types and classes, can be written:
-- unqualified, and qualified by each module or alias that brings them.
spellings :: Scope -> ([Name], [Name])
spellings sc =
  ( M.keys (scOwnVals sc) ++ M.keys (scVals sc) ++ [q ++ "." ++ n | (q, n) <- M.keys (scQVals sc)]
  , M.keys (scOwnTypes sc) ++ M.keys (scTypes sc) ++ [q ++ "." ++ n | (q, n) <- M.keys (scQTypes sc)] )

-- | The same, with the internal name of each: of the values, and of the
-- types and classes. Of what is ambiguous, any.
type Spelled = (M.Map Name Name, M.Map Name Name)

spelledIn :: Scope -> Spelled
spelledIn sc = (of' (scOwnVals sc) (scVals sc) (scQVals sc), of' (scOwnTypes sc) (scTypes sc) (scQTypes sc))
  where of' owns brought qualified = M.unions [owns, M.mapMaybe (\is -> case is of { i : _ -> Just i; [] -> Nothing }) brought, M.fromList [(q ++ "." ++ n, i) | ((q, n), i) <- M.toList qualified]]

-- Resolution ----------------------------------------------------------------------

failAt :: Scope -> String -> Rn a
failAt sc msg = Left (maybe "" ((++ ": ") . showLoc) (scLoc sc) ++ msg)

resolveVal :: Scope -> Name -> Rn Name
resolveVal sc x
  | S.member x (scLocals sc) = pure x
  | otherwise = case splitQual x of
      (Nothing, n) -> case M.lookup n (scOwnVals sc) of
        Just i -> pure i
        Nothing -> pick n (M.findWithDefault [] n (scVals sc))
      (Just q, n) -> case M.lookup (q, n) (scQVals sc) of
        Just i -> pure i
        -- the Prelude also reaches the primitives and built-in constructors
        Nothing | q == "Prelude" -> pure n
        Nothing -> failAt sc ("not in scope: " ++ x ++ didYouMean x [q' ++ "." ++ n' | (q', n') <- M.keys (scQVals sc), q' == q])
  where
    pick n = \case
      -- a field used as a function, as Haskell's are
      [] | Just (_ : _) <- M.lookup n (scFields sc) ->
        failAt sc (n ++ " is a field, not a function: write r." ++ n ++ " to read it, or (." ++ n ++ ") for the function")
      -- the Prelude's, left out by its import: the name is the Prelude's
      -- internal one, so the type checker would find it
      [] | Just _ <- leftOut sc tVals n -> failAt sc (notImported n)
      [] -> pure n   -- unknown: the type checker reports it
      is -> case nub is of
        [i] -> pure i
        -- the Prelude's names are unqualified inside the compiler
        is' -> failAt sc ("ambiguous name " ++ n ++ ": it could be " ++ intercalate " or " (sort (map fromPrelude is')) ++ hidePrelude n is')

resolveType :: Scope -> Name -> Rn Name
resolveType sc x = case splitQual x of
  (Nothing, n) -> case M.lookup n (scOwnTypes sc) of
    Just i -> pure i
    Nothing -> case nub (M.findWithDefault [] n (scTypes sc)) of
      [] | Just _ <- leftOut sc tTypes n -> failAt sc (notImported n)
      [] -> pure n
      [i] -> pure i
      is -> failAt sc ("ambiguous type " ++ n ++ ": it could be " ++ intercalate " or " (sort is))
  (Just q, n) -> case M.lookup (q, n) (scQTypes sc) of
    Just i -> pure i
    Nothing | q == "Prelude" -> pure n
    Nothing -> failAt sc ("not in scope: " ++ x ++ didYouMean x [q' ++ "." ++ n' | (q', n') <- M.keys (scQTypes sc), q' == q])

-- | A name the Prelude exports, in a module whose import of it leaves it out.
leftOut :: Scope -> (Table -> M.Map Name Name) -> Name -> Maybe Name
leftOut sc f n
  | scModule sc == "Prelude" = Nothing
  | otherwise = M.lookup n (f (scPrelude sc))

notImported :: Name -> String
notImported n = "not in scope: " ++ n ++ ", which the import of Prelude leaves out; write Prelude." ++ n ++ ", or import it"

own :: Scope -> Name -> Name
own sc = moduleQualify (scModule sc)

-- | A method's internal name, from its class's.
methodOf :: Name -> Name -> Name
methodOf cls m = maybe m (\q -> q ++ "." ++ m) (fst (splitQual cls))

-- Declarations --------------------------------------------------------------------

topDecl :: Scope -> Decl -> Rn Decl
topDecl sc = \case
  DData d -> do
    let sc' = sc {scLoc = Just (ddLoc d)}
    cons' <- forM (ddCons d) $ \(ConDecl k fs ls) ->
      ConDecl (own sc k) <$> mapM (\(lz, t) -> (,) lz <$> rnType sc' t) fs <*> pure ls
    derivs <- mapM (resolveType sc') (ddDeriving d)
    exists <- forM (ddExists d) $ \(k, (vs, ctx)) -> (,) (own sc k) . (,) vs <$> rnContext sc' ctx
    pure (DData d {ddName = own sc (ddName d), ddCons = cons', ddDeriving = derivs, ddExists = exists, ddOrder = [(own sc k, vs) | (k, vs) <- ddOrder d]})
  DType n ps t -> DType (own sc n) ps <$> rnType sc t
  DSig l ns ctx t -> let sc' = sc {scLoc = Just l} in DSig l (map (own sc) ns) <$> rnContext sc' ctx <*> rnType sc' t
  DBind n cs -> DBind (own sc n) <$> mapM (rnClause sc) cs
  DClass sup c vs deps body -> do
    sup' <- rnContext sc sup
    body' <- forM body $ \case
      DSig l ns ctx t -> let sc' = sc {scLoc = Just l} in DSig l (map (own sc) ns) <$> rnContext sc' ctx <*> rnType sc' t
      DBind n cs -> DBind (own sc n) <$> mapM (rnClause sc) cs
      -- a method's fixity, by the method's own name
      DFixity a p ops -> pure (DFixity a p [M.findWithDefault op op (scOwnVals sc) | op <- ops])
      d -> pure d
    pure (DClass sup' (own sc c) vs deps body')
  DInstance l ctx c ts body -> do
    let sc' = sc {scLoc = l}
    c' <- resolveType sc' c
    ctx' <- rnContext sc' ctx
    t' <- mapM (rnType sc') ts
    body' <- forM body $ \case
      DBind n cs -> DBind (methodOf c' n) <$> mapM (rnClause sc) cs
      DSig sl ns cx st -> let sc'' = sc {scLoc = Just sl} in DSig sl (map (methodOf c') ns) <$> rnContext sc'' cx <*> rnType sc'' st
      d -> pure d
    pure (DInstance l ctx' c' t' body')
  DDeriving l ctx c t -> do
    let sc' = sc {scLoc = l}
    DDeriving l <$> rnContext sc' ctx <*> resolveType sc' c <*> rnType sc' t
  DVia l ctx c ts via -> do
    let sc' = sc {scLoc = Just l}
    DVia l <$> traverse (rnContext sc') ctx <*> resolveType sc' c <*> mapM (rnType sc') ts <*> traverse (rnType sc') via
  DFixity a p ops -> pure (DFixity a p [M.findWithDefault op op (scOwnVals sc) | op <- ops])
  DForeign q s n t -> DForeign q s (own sc n) <$> rnType sc t
  d@DExport {} -> pure d -- the parser leaves none (withExports)
  DEmbed l p n t -> DEmbed l p (own sc n) <$> rnType sc {scLoc = Just l} t

rnContext :: Scope -> Context -> Rn Context
rnContext sc = mapM (\(c, ts) -> (,) <$> resolveType sc c <*> mapM (rnType sc) ts)

rnType :: Scope -> SType -> Rn SType
rnType sc = \case
  STVar v -> pure (STVar v)
  STCon c ts -> STCon <$> resolveType sc c <*> mapM (rnType sc) ts
  STFun a b -> STFun <$> rnType sc a <*> rnType sc b
  STApp h ts -> STApp <$> rnType sc h <*> mapM (rnType sc) ts
  STForall vs ctx t -> STForall vs <$> rnContext sc ctx <*> rnType sc t

-- Expressions -----------------------------------------------------------------------

bind :: Scope -> [Name] -> Scope
bind sc ns = sc {scLocals = foldr S.insert (scLocals sc) ns}

rnPat :: Scope -> Pat -> Rn Pat
rnPat sc = \case
  PCon k ps -> PCon <$> resolveVal sc k <*> mapM (rnPat sc) ps
  PAs x p -> PAs x <$> rnPat sc p
  PRec k fs -> PRec <$> resolveVal sc k <*> mapM (\(l, p) -> (,) l <$> rnPat sc p) fs
  POr ps -> POr <$> mapM (rnPat sc) ps
  PSig p t -> PSig <$> rnPat sc p <*> rnType sc t
  PLoc l p -> PLoc l <$> rnPat sc {scLoc = Just l} p
  p -> pure p

rnClause :: Scope -> Clause -> Rn Clause
rnClause sc (Clause ps r) = Clause <$> mapM (rnPat sc) ps <*> rnRhs (bind sc (concatMap patVars ps)) r

rnRhs :: Scope -> Rhs -> Rn Rhs
rnRhs sc (Rhs alts ws) = do
  (sc', ws') <- rnLocals sc ws
  alts' <- forM alts $ \(g, e) -> (,) <$> traverse (rnExpr sc') g <*> rnExpr sc' e
  pure (Rhs alts' ws')

-- | let and where: the bound names are visible in every binding and the body.
rnLocals :: Scope -> [Decl] -> Rn (Scope, [Decl])
rnLocals sc ds = do
  let sc' = bind sc [n | DBind n _ <- ds]
  ds' <- forM ds $ \case
    DBind n cs -> DBind n <$> mapM (rnClause sc') cs
    DSig l ns ctx t -> let sc'' = sc' {scLoc = Just l} in DSig l ns <$> rnContext sc'' ctx <*> rnType sc'' t
    d -> pure d
  pure (sc', ds')

rnExpr :: Scope -> Expr -> Rn Expr
rnExpr sc = \case
  -- what is wrong with the name is said by the type checker, with the
  -- errors of the rest of the module
  EVar x -> pure (EVar (either wrongName id (resolveVal sc {scLoc = Nothing} x)))
  ECon k -> ECon <$> resolveVal sc k
  ELit l -> pure (ELit l)
  EApp f a -> EApp <$> rnExpr sc f <*> rnExpr sc a
  ELam ps b -> ELam <$> mapM (rnPat sc) ps <*> rnExpr (bind sc (concatMap patVars ps)) b
  ELamCases cs -> ELamCases <$> mapM (rnClause sc) cs
  ELet ds b -> do
    (sc', ds') <- rnLocals sc ds
    ELet ds' <$> rnExpr sc' b
  EIf a b c -> EIf <$> rnExpr sc a <*> rnExpr sc b <*> rnExpr sc c
  ECase s alts -> ECase <$> rnExpr sc s <*> forM alts (\(Alt p r) -> Alt <$> rnPat sc p <*> rnRhs (bind sc (patVars p)) r)
  EDo ss -> EDo <$> rnStmts sc ss
  EOpSeq e0 rest -> EOpSeq <$> rnExpr sc e0 <*> forM rest (\((op, l), x) -> (,) <$> ((\op' -> (op', l)) <$> resolveVal sc op) <*> rnExpr sc x)
  EAnn x t -> EAnn <$> rnExpr sc x <*> rnType sc t
  ETypeApp f l t -> ETypeApp <$> rnExpr sc f <*> pure l <*> rnType sc {scLoc = Just l} t
  EField x f _ -> EField <$> rnExpr sc x <*> pure f <*> pure (M.findWithDefault [] f (scFields sc))
  ERecCon k fs -> ERecCon <$> resolveVal sc k <*> mapM (\(l, v) -> (,) l <$> rnExpr sc v) fs
  ERecUpd x fs _ -> do
    let cands = foldr1 (\a b -> filter (`elem` b) a) [M.findWithDefault [] l (scFields sc) | (l, _) <- fs]
    ERecUpd <$> rnExpr sc x <*> mapM (\(l, v) -> (,) l <$> rnExpr sc v) fs <*> pure cands
  ELoc l x -> ELoc l <$> rnExpr sc {scLoc = Just l} x

rnStmts :: Scope -> [Stmt] -> Rn [Stmt]
rnStmts sc = \case
  [] -> pure []
  SBind x e : rest -> (:) <$> (SBind x <$> rnExpr sc e) <*> rnStmts (bind sc [x]) rest
  SBindPat p e : rest -> (:) <$> (SBindPat <$> rnPat sc p <*> rnExpr sc e) <*> rnStmts (bind sc (patVars p)) rest
  SLet ds : rest -> do
    (sc', ds') <- rnLocals sc ds
    (SLet ds' :) <$> rnStmts sc' rest
  SExpr e : rest -> (:) <$> (SExpr <$> rnExpr sc e) <*> rnStmts sc rest

-- | How to keep the other module's name, when one of those it could be is
-- the Prelude's.
hidePrelude :: Name -> [Name] -> String
hidePrelude n is
  | any (\i -> fst (splitQual i) == Nothing) is =
      "\n\nTo use the other one, hide the Prelude's:\n\n    import Prelude hiding (" ++ shown ++ ")\n\nor write it qualified."
  | otherwise = ""
  where
    shown = if any isAlphaNum (take 1 n) || take 1 n == "_" then n else "(" ++ n ++ ")"

-- | A name as the programmer would write it qualified: the Prelude's own
-- names have no module inside the compiler.
fromPrelude :: Name -> Name
fromPrelude n = case splitQual n of
  (Nothing, _) -> "Prelude." ++ n
  _ -> n
