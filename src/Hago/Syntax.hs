{-# LANGUAGE DeriveDataTypeable #-}
{-# LANGUAGE LambdaCase #-}

-- | Surface syntax: what the parser produces, before type checking.
module Hago.Syntax where

import Data.Char (isAlphaNum, isUpper)
import Data.Data (Data)
import Data.List (intercalate, nub, partition)

type Name = String

-- | Tuples go up to fifteen elements, as Haskell 98 asks; past that a record
-- names its fields.
maxTuple :: Int
maxTuple = 15

-- | The constructor of an n-tuple: "(,)", "(,,)", ...
tupleCon :: Int -> Name
tupleCon n = "(" ++ replicate (n - 1) ',' ++ ")"

-- | How many elements a tuple constructor has, if it is one.
tupleArity :: Name -> Maybe Int
tupleArity c = case c of
  '(' : ',' : rest | all (== ',') (init rest), last rest == ')' -> Just (length rest + 1)
  _ -> Nothing

-- | Where something is in the source: file, line, column.
type Loc = (FilePath, Int, Int)

showLoc :: Loc -> String
showLoc (f, l, c) = f ++ ":" ++ show l ++ ":" ++ show c

-- | What separates the errors of one message that has several (the holes
-- of a module), each quoted on its own: a character no source has.
-- | In the place of a name that does not resolve, what to say of it.
wrongName :: String -> Name
wrongName msg = '\0' : msg

errorSeparator :: String
errorSeparator = "\n\x1e"

data Lit = LInt Integer | LDouble Double | LChar Char | LStr String
  deriving (Eq, Show, Data)

-- | Types as the programmer writes them. Lists are @STCon "[]" [t]@, tuples
-- @STCon "(,)" [a, b]@, unit @STCon "()" []@ and suspended values
-- @STCon "Lazy" [t]@.
data SType
  = STVar Name
  | STCon Name [SType]
  | STFun SType SType
  | STApp SType [SType]   -- ^ a type variable applied to arguments, as in @m a@
  | STForall [Name] Context SType
    -- ^ @forall f. Functor f => t@: only a whole signature's type, whose
    -- variables it names in the order type arguments go, or the body of a
    -- type synonym, which goes to the top of the signature it is used in
    -- (see Hago.Expand)
  deriving (Eq, Show, Data)

-- | The type variables of a type, in the order they appear.
stypeVars :: SType -> [Name]
stypeVars = nub . go
  where
    go (STVar v) = [v]
    go (STCon _ ts) = concatMap go ts
    go (STFun a b) = go a ++ go b
    go (STApp h ts) = go h ++ concatMap go ts
    go (STForall vs ctx t) = filter (`notElem` vs) (concatMap go (concatMap snd ctx ++ [t]))

-- | A signature's type without the forall it starts with, and the variables
-- that one names. Hago.Expand leaves the context outside it.
splitForall :: SType -> (Maybe [Name], SType)
splitForall = \case
  STForall vs _ t -> (Just vs, t)
  t -> (Nothing, t)

-- | The type variables of a signature, in the order they appear in it, the
-- context first: the order type arguments are given in, as in GHC. The
-- fields of a type variable come before it, as they are written:
-- { name :: a, size :: b } r is a, b and r. Those a forall names are first,
-- in its order.
signatureVars :: Context -> SType -> [Name]
signatureVars ctx0 t0 = case splitForall t0 of
  (explicit, t) -> nub (concat explicit ++ go ctx0 ++ stypeVars t)
  where
    go = \case
      [] -> []
      (c, ts) : rest
        | Just _ <- fieldOf c, r : fields <- ts ->
            let (same, others) = partition (\(c', ts') -> fieldOf c' /= Nothing && take 1 ts' == [r]) rest
             in concatMap stypeVars (fields ++ concatMap (drop 1 . snd) same ++ [r]) ++ go others
        | otherwise -> concatMap stypeVars ts ++ go rest

-- | The error for a type variable that a signature's forall leaves out.
unnamedByForall :: Name -> String
unnamedByForall v = "type variable not in scope: " ++ v ++ ": a forall names every type variable of its signature that nothing around it does"

data Pat
  = PVar Name
  | PWild
  | PLit Lit
  | PCon Name [Pat]
  | PAs Name Pat
  | PRec Name [(Name, Pat)]   -- ^ @C { x = p, y }@: the fields not named are ignored
  | POr [Pat]                 -- ^ @p; q@: what any of them matches, which bind no variables (OrPatterns)
  | PSig Pat SType            -- ^ @(p :: t)@
  | PLoc Loc Pat
  deriving (Eq, Show, Data)

-- | A pattern without its location.
unLocP :: Pat -> Pat
unLocP (PLoc _ p) = unLocP p
unLocP p = p

-- | The variables a pattern binds.
patVars :: Pat -> [Name]
patVars = \case
  PVar x -> [x]
  PAs x p -> x : patVars p
  PCon _ ps -> concatMap patVars ps
  PRec _ fs -> concatMap (patVars . snd) fs
  POr ps -> concatMap patVars ps
  PSig p _ -> patVars p
  PLoc _ p -> patVars p
  PWild -> []
  PLit _ -> []

data Expr
  = EVar Name
  | ECon Name
  | ELit Lit
  | EApp Expr Expr
  | ELam [Pat] Expr
  | ELamCases [Clause]            -- ^ @\\cases p q -> e; ...@: a function by clauses without a name
  | ELet [Decl] Expr
  | EIf Expr Expr Expr
  | ECase Expr [Alt]
  | EDo [Stmt]
  | EAnn Expr SType               -- ^ @e :: t@
  | ETypeApp Expr Loc SType       -- ^ a type argument, f @t, and where it is; a _ in it is the variable "_"
  | EField Expr Name [Name]       -- ^ @e.x@, and the record types whose fields are visible here
  | ERecCon Name [(Name, Expr)]   -- ^ @C { x = e, y }@: every field must be given
  | ERecUpd Expr [(Name, Expr)] [Name]   -- ^ @e { x = v }@, and the visible record types with those fields
  | ELoc Loc Expr
  | EOpSeq Expr [((Name, Loc), Expr)]   -- ^ unresolved operators, with where each is, removed by 'resolveFixity'
  deriving (Eq, Show, Data)

-- | An expression without its location.
unLoc :: Expr -> Expr
unLoc (ELoc _ e) = unLoc e
unLoc e = e

data Alt = Alt Pat Rhs
  deriving (Eq, Show, Data)

-- | Guarded or plain right-hand side, with its @where@ declarations.
data Rhs = Rhs [(Maybe Expr, Expr)] [Decl]
  deriving (Eq, Show, Data)

data Stmt
  = SBind Name Expr
  | SBindPat Pat Expr   -- ^ removed by the parser: @p <- e@ becomes a bind and a case
  | SLet [Decl]
  | SExpr Expr
  deriving (Eq, Show, Data)

data Clause = Clause [Pat] Rhs
  deriving (Eq, Show, Data)

-- | A constructor, its fields ('True' marks a lazy (@~@) field), and their
-- names if it is declared with record syntax.
data ConDecl = ConDecl Name [(Bool, SType)] [Name]
  deriving (Eq, Show, Data)

data Assoc = AssocL | AssocR | AssocN
  deriving (Eq, Show, Data)

-- | What starts the symbol of the Go function that stands for one exported
-- (Go's name follows), and the name of the list of a module's.
exportSymbol, exportsName :: String
exportSymbol = "rt_export:"
exportsName = "foreign exports"

data DataDecl = DataDecl
  { ddName :: Name
  , ddParams :: [Name]
  , ddCons :: [ConDecl]
  , ddDeriving :: [Name]
  , ddNewtype :: Bool
  , ddLoc :: Loc
  , ddForeign :: Maybe String
    -- ^ a Go type declared with @foreign import go type@: no constructors,
    -- and values only Go functions make
  , ddExists :: [(Name, ([Name], Context))]
    -- ^ the constructors that hide types (existential), with the type
    -- variables of their fields that the type does not have, and what the
    -- context says of them: @K :: Show b => b -> T@ hides b
  , ddOrder :: [(Name, [Name])]
    -- ^ the constructors declared by their signatures, with the order of
    -- the type variables in them (see 'signatureVars')
  }
  deriving (Eq, Show, Data)

-- | Class constraints, as in @(Eq a, MonadState Int m) =>@: each class with
-- its types.
type Context = [(Name, [SType])]

-- | The class of the types that have a field, which the compiler makes for
-- each field name: @{ name :: String } r@ is it at r and String, with r
-- determining String. Its methods read and replace the field, and each
-- record type with the field in every constructor is an instance.
fieldClass :: Name -> Name
fieldClass f = "HasField%" ++ f

-- | The field of a field class.
fieldOf :: Name -> Maybe Name
fieldOf c = case splitAt (length "HasField%") c of
  ("HasField%", f) -> Just f
  _ -> Nothing

fieldGet, fieldSet :: Name -> Name
fieldGet f = "get%" ++ f
fieldSet f = "set%" ++ f

-- | A functional dependency, as in @| m -> s@.
type FunDep = ([Name], [Name])

data Decl
  = DData DataDecl
  | DType Name [Name] SType                -- ^ a type synonym
  | DSig Loc [Name] Context SType          -- ^ where, names, context, type
  | DClass Context Name [Name] [FunDep] [Decl]   -- ^ superclasses, class, variables, dependencies, signatures and defaults
  | DInstance (Maybe Loc) Context Name [SType] [Decl]   -- ^ where, context, class, instance types, methods
  | DBind Name [Clause]
  | DFixity Assoc Int [Name]
  | DForeign Bool String Name SType   -- ^ sequential (see 'Hago.Core.Foreign'), Go symbol, Hago name, type
  | DExport Loc String Name SType     -- ^ a function of Go's made of a Hago one: Go's name, Hago's, and its type there; 'withExports' takes them away
  | DEmbed Loc String Name SType      -- ^ a file inside the program: where its path is, the path, Hago name, type
  | DDeriving (Maybe Loc) Context Name SType   -- ^ deriving instance ctx => C t (StandaloneDeriving)
  | DVia Loc (Maybe Context) Name [SType] (Maybe SType)
    -- ^ deriving newtype, or via a type: where, the context if it is written
    -- (a standalone one; a clause's is worked out), the class, its types (a
    -- clause's last is the declared type with all its parameters), and the
    -- type after via (see 'Hago.Via')
  deriving (Eq, Show, Data)

isConName :: Name -> Bool
isConName n = case unqual n of
  (c : _) -> c `elem` (':' : ['A' .. 'Z']) || c == '(' || c == '['
  [] -> False

-- | Splits a qualified name: "Data.Map.lookup" is (Just "Data.Map", "lookup"),
-- "Main.<+>" is (Just "Main", "<+>"), and "." is (Nothing, ".").
splitQual :: Name -> (Maybe Name, Name)
splitQual = go []
  where
    go acc s = case s of
      (c : _) | isUpper c, (seg, '.' : rest@(_ : _)) <- span idChar s -> go (acc ++ [seg]) rest
      _ -> (if null acc then Nothing else Just (intercalate "." acc), s)
    idChar x = isAlphaNum x || x == '_' || x == '\''

unqual :: Name -> Name
unqual = snd . splitQual

-- | What an import or export list names: a value, or a type or class with
-- none, all or some of its constructors or methods. An export list can also
-- name a whole module, to re-export what it imports from it.
data Item = IVar Name | IType Name Sub | IModule Name
  deriving (Eq, Show)

data Sub = SubNone | SubAll | SubSome [Name]
  deriving (Eq, Show)

data Import = Import
  { impModule :: Name
  , impQualified :: Bool
  , impAs :: Maybe Name
  , impOnly :: Maybe [Item]
  , impHiding :: [Item]
  , impOwn :: Bool          -- ^ of one of the program's own modules, not the library's nor a package's: known once it is found
  , impLoc :: Loc
  }
  deriving (Eq, Show)

data Module = Module
  { modName :: Name
  , modExports :: Maybe [Item]
  , modImports :: [Import]
  , modDecls :: [Decl]
  , modLoc :: Loc                          -- ^ where the module header is
  }
  deriving (Show)
