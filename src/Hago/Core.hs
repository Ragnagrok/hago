{-# LANGUAGE AllowAmbiguousTypes #-}
{-# LANGUAGE DeriveDataTypeable #-}
{-# LANGUAGE GADTs #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}

-- | Typed core: the output of the type checker and the input of code
-- generation. Every node that Go needs a type for carries one; types may
-- still mention unification variables, which code generation resolves with
-- the final substitution. Class constraints are explicit dictionaries.
module Hago.Core where

import Data.Char (isAlphaNum, isDigit)
import Data.List (stripPrefix)
import Data.Maybe (isJust, mapMaybe)
import Data.Data (Data, gmapQr, gmapT)
import Data.Type.Equality ((:~:) (..))
import Data.Typeable (Typeable, eqT)
import qualified Data.IntMap as IM
import qualified Data.IntSet as IS
import qualified Data.Map as M
import qualified Data.Set as S
import Data.Containers.ListUtils (nubOrd)
import qualified Hago.Names as N
import Hago.Parallel (sideBySide)
import Hago.Syntax (Lit (..), Loc, Name, tupleArity)

data Type
  = TVar Name          -- ^ rigid (quantified) type variable
  | TMeta Int          -- ^ unification variable
  | TCon Name [Type]   -- ^ Int, Double, Bool, Char, String, (), [], (,), IO, Lazy, user types;
                       --   with fewer arguments than its arity it is partially applied (Either e)
  | TFun Type Type
  | TApp Type Type     -- ^ application whose head is not known yet, as in @f a@
  deriving (Eq, Ord, Show, Data)

-- | Puts a type in normal form: an application to a known constructor joins
-- its arguments, and a fully applied (->) is a function type.
tApp :: Type -> Type -> Type
tApp (TCon "->" [a]) b = TFun a b
tApp (TCon c ts) x = TCon c (ts ++ [x])
tApp f x = TApp f x

norm :: Type -> Type
norm = \case
  TCon "->" [a, b] -> TFun (norm a) (norm b)
  TCon c ts -> TCon c (map norm ts)
  TFun a b -> TFun (norm a) (norm b)
  TApp f x -> tApp (norm f) (norm x)
  t -> t

-- | A class constraint: the class and the types it applies to, one per
-- class parameter.
data Pred = IsIn Name [Type]
  deriving (Eq, Ord, Show, Data)

data Scheme = Forall [Name] [Pred] Type
  deriving (Show, Data)

type Subst = IM.IntMap Type

tInt, tDouble, tBool, tChar, tString, tUnit :: Type
tInt = TCon "Int" []
tDouble = TCon "Double" []
tBool = TCon "Bool" []
tChar = TCon "Char" []
tString = TCon "String" []
tUnit = TCon "()" []

tList, tIO, tLazy :: Type -> Type
tList t = TCon "[]" [t]
tIO t = TCon "IO" [t]
tLazy t = TCon "Lazy" [t]

-- | Applies a substitution all the way down, normalising as it goes.
zonk :: Subst -> Type -> Type
zonk s t = case t of
  TMeta m | Just t' <- IM.lookup m s -> zonk s t'
  TCon c ts -> TCon c (map (zonk s) ts)
  TFun a b -> TFun (zonk s a) (zonk s b)
  TApp f x -> tApp (zonk s f) (zonk s x)
  _ -> t

-- | The first of the names that is not taken, of an endless list.
firstFree :: (Name -> Bool) -> [Name] -> Name
firstFree taken = foldr (\n rest -> if taken n then rest else n) (error "firstFree: no name left")

-- | Replaces rigid type variables.
substTV :: M.Map Name Type -> Type -> Type
substTV s = \case
  TVar v -> M.findWithDefault (TVar v) v s
  TCon c ts -> TCon c (map (substTV s) ts)
  TFun a b -> TFun (substTV s a) (substTV s b)
  TApp f x -> tApp (substTV s f) (substTV s x)
  t -> t

tyVarsOf :: Type -> [Name]
tyVarsOf = \case
  TVar v -> [v]
  TCon _ ts -> concatMap tyVarsOf ts
  TFun a b -> tyVarsOf a ++ tyVarsOf b
  TApp f x -> tyVarsOf f ++ tyVarsOf x
  TMeta _ -> []

-- | Type variables passed where a data type takes a type constructor, like
-- the m of StateT s m a: they are of a higher kind too.
dataHkVars :: M.Map Name DataInfo -> Type -> [Name]
dataHkVars datas = go
  where
    go = \case
      TCon c ts -> [v | (k, TVar v) <- zip (maybe [] diKinds (M.lookup c datas)) ts, k > 0] ++ concatMap go ts
      TFun a b -> go a ++ go b
      TApp f x -> go f ++ go x
      _ -> []

-- | Every type that appears in an expression, for passes that need to see them all.
exprTypes :: CExpr -> [Type]
exprTypes = \case
  CVar _ ref t -> t : refTypes ref
  CCon _ ts t -> t : ts
  CLit _ -> []
  CNum _ t _ -> [t]
  CFrac _ t _ -> [t]
  CApp f as -> exprTypes f ++ concatMap exprTypes as
  CLam ps r b -> r : map snd ps ++ exprTypes b
  CLet bs b t -> t : concatMap bindTypes bs ++ exprTypes b
  CMatch ss rows t -> t : concatMap exprTypes ss ++ concatMap rowTypes rows
  CIf a b c t -> t : concatMap exprTypes [a, b, c]
  CDelay t e -> t : exprTypes e
  CForce e -> exprTypes e
  CDo m _ r ss -> m : r : concatMap stmtTypes ss
  where
    refTypes (Inst ts _) = ts
    refTypes SelfGroup = []
    bindTypes (CBind _ t _ b) = t : exprTypes b
    rowTypes (CRow ps bs gs) = concatMap patTypes ps ++ concatMap bindTypes bs ++ concat [maybe [] exprTypes g ++ exprTypes e | (g, e) <- gs]
    stmtTypes (CSBind _ t e) = t : exprTypes e
    stmtTypes (CSExpr t e) = t : exprTypes e
    stmtTypes (CSLet bs) = concatMap bindTypes bs
    patTypes = \case
      CPVar _ t -> [t]
      CPNum _ t _ _ -> [t]
      CPFrac _ t _ _ -> [t]
      CPCon _ ts ps -> ts ++ concatMap patTypes ps
      CPForce p -> patTypes p
      CPAs _ t p -> t : patTypes p
      CPOr ps -> concatMap patTypes ps
      CPEq f v -> exprTypes f ++ exprTypes v
      _ -> []

-- | Type variables used as the head of an application: those of a higher kind.
headVars :: Type -> [Name]
headVars = \case
  TApp (TVar v) x -> v : headVars x
  TApp f x -> headVars f ++ headVars x
  TCon _ ts -> concatMap headVars ts
  TFun a b -> headVars a ++ headVars b
  _ -> []

-- | Evidence that a constraint holds.
data Dict
  = DInst Name [Type] [Dict]   -- ^ an instance, its type arguments and the dictionaries of its context
  | DParam Name                -- ^ a dictionary parameter in scope
  | DSuper Dict Name           -- ^ the superclass dictionary of that name inside another one
  | DHole Int                  -- ^ not solved yet; see 'progSolved'
  deriving (Eq, Ord, Show, Data)

-- | How a variable occurrence refers to its binding.
data VRef
  = Inst [Type] [Dict]   -- ^ type arguments and dictionaries for the binding's scheme
  | SelfGroup            -- ^ a recursive call inside an unsigned binding group
  deriving (Show, Data)

data CExpr
  = CVar Name VRef Type
  | CCon Name [Type] Type           -- ^ constructor, its type arguments, its type
  | CLit Lit
  | CNum Integer Type Dict          -- ^ an integer literal at a Num type
  | CFrac Double Type Dict          -- ^ a decimal literal at a Fractional type
  | CApp CExpr [CExpr]
  | CLam [(Name, Type)] Type CExpr  -- ^ curried parameters, result type, body
  | CLet [CBind] CExpr Type
  | CMatch [CExpr] [CRow] Type      -- ^ scrutinees, rows tried in order, result type
  | CIf CExpr CExpr CExpr Type
  | CDelay Type CExpr               -- ^ suspend a computation of the given type
  | CForce CExpr
  | CDo Type Dict Type [CStmt]      -- ^ do block: the monad, its Monad dictionary, the result type
  deriving (Show, Data)

-- | The marks of where a statement of a do block is, for the line
-- directives of the Go: a binding of () that nothing uses, in a let before
-- the statement, which code generation makes no code of. Its name, which no
-- source can write, has the line and the file: line-12-shop.hgo.
lineMark :: Loc -> CStmt
lineMark (f, l, _) = CSLet [CBind ("line-" ++ show l ++ "-" ++ f) (TCon "()" []) 0 (CCon "()" [] (TCon "()" []))]

-- | The line and file of a mark, also after renaming has put #n or %n
-- after its name; the file is "" in the mark of a body, l-12 (see
-- 'markedAt').
lineOfMark :: [CBind] -> Maybe (Int, FilePath)
lineOfMark = \case
  [CBind n _ _ _]
    | Just rest <- stripPrefix "line-" n, (ds@(_ : _), '-' : f) <- span isDigit rest -> Just (read ds, takeWhile (`notElem` "#%") f)
    | Just rest <- stripPrefix "l-" n, (ds@(_ : _), _) <- span isDigit rest -> Just (read ds, "")
  _ -> Nothing

-- | A body of a case alternative or of a guard with the mark of its line
-- (see 'lineMark'): a let of the mark, which code generation makes the line
-- directive of the body's Go, and everything else looks through. It has
-- no file, and is in its definition's (inlining leaves it out of what it
-- copies, see 'withoutMarks'), and the let's type is (), which nothing
-- reads, not the body's: every traversal goes through each character of a
-- name and each part of a type, and a program has many marks.
markedAt :: Loc -> CExpr -> CExpr
markedAt (_, l, _) e = CLet [CBind ("l-" ++ show l) tUnit 0 (CLit (LInt 0))] e tUnit

-- | Without the marks of lines anywhere inside: what inlining copies into
-- another definition, where they would be the callee's lines, and the steps
-- of folds, which code generation knows by their shape.
withoutMarks :: CExpr -> CExpr
withoutMarks = \case
  CLet bs e _ | Just _ <- lineOfMark bs -> withoutMarks e
  CApp f as -> CApp (withoutMarks f) (map withoutMarks as)
  CLam ps r b -> CLam ps r (withoutMarks b)
  CLet bs b t -> CLet (map bind bs) (withoutMarks b) t
  CMatch ss rows t -> CMatch (map withoutMarks ss) [CRow ps (map bind bs) [(fmap withoutMarks g, withoutMarks e) | (g, e) <- gs] | CRow ps bs gs <- rows] t
  CIf a b c t -> CIf (withoutMarks a) (withoutMarks b) (withoutMarks c) t
  CDelay t e -> CDelay t (withoutMarks e)
  CForce e -> CForce (withoutMarks e)
  CDo m d r ss -> CDo m d r (map stmt ss)
  e -> e
  where
    bind (CBind n t ar e) = CBind n t ar (withoutMarks e)
    stmt = \case
      CSBind x t e -> CSBind x t (withoutMarks e)
      CSExpr t e -> CSExpr t (withoutMarks e)
      CSLet bs -> CSLet (map bind bs)

coreRefs :: CExpr -> [Name]
coreRefs = \case
  CVar x _ _ -> [x]
  CApp f as -> coreRefs f ++ concatMap coreRefs as
  CLam _ _ b -> coreRefs b
  CLet bs b _ -> concat [coreRefs x | CBind _ _ _ x <- bs] ++ coreRefs b
  CMatch ss rows _ -> concatMap coreRefs ss ++ concat [concatMap patRefs ps ++ concat [coreRefs x | CBind _ _ _ x <- bs] ++ concat [maybe [] coreRefs g ++ coreRefs e | (g, e) <- gs] | CRow ps bs gs <- rows]
  CIf a b c _ -> concatMap coreRefs [a, b, c]
  CDelay _ e -> coreRefs e
  CForce e -> coreRefs e
  CDo _ _ _ ss -> concat [case s of CSBind _ _ e -> coreRefs e; CSExpr _ e -> coreRefs e; CSLet bs -> concat [coreRefs x | CBind _ _ _ x <- bs] | s <- ss]
  _ -> []
  where
    -- a literal at a type of one's own is compared with its (==) and made
    -- with its fromInteger, inside the pattern
    patRefs = \case
      CPEq f v -> coreRefs f ++ coreRefs v
      CPCon _ _ ps -> concatMap patRefs ps
      CPForce q -> patRefs q
      CPAs _ _ q -> patRefs q
      CPOr ps -> concatMap patRefs ps
      _ -> []

-- | The top-level names computing the expression evaluates right away: not
-- those under a lambda or a suspension. Every branch counts, which can only
-- make it say more than happens.
strictRefs :: CExpr -> [Name]
strictRefs = \case
  CVar x _ _ -> [x]
  CApp f as -> strictRefs f ++ concatMap strictRefs as
  CLam {} -> []
  CDelay {} -> []
  CLet bs b _ -> concat [strictRefs x | CBind _ _ _ x <- bs] ++ strictRefs b
  CMatch ss rows _ -> concatMap strictRefs ss ++ concat [concat [strictRefs x | CBind _ _ _ x <- bs] ++ concat [maybe [] strictRefs g ++ strictRefs e | (g, e) <- gs] | CRow _ bs gs <- rows]
  CIf a b c _ -> concatMap strictRefs [a, b, c]
  CForce e -> strictRefs e
  CDo _ _ _ ss -> concat [case st of CSBind _ _ e -> strictRefs e; CSExpr _ e -> strictRefs e; CSLet bs -> concat [strictRefs x | CBind _ _ _ x <- bs] | st <- ss]
  _ -> []

-- | The top-level names computing the expression certainly evaluates, each
-- with the number of arguments it is given there (none if it is only
-- mentioned): not those under a lambda or a suspension, nor in a branch of an
-- if or a case, which may not be taken.
certainRefs :: CExpr -> [(Name, Int)]
certainRefs = \case
  CVar x _ _ -> [(x, 0)]
  CApp (CVar f _ _) as -> (f, length as) : concatMap certainRefs as
  CApp f as -> certainRefs f ++ concatMap certainRefs as
  CLet bs b _ -> concat [certainRefs x | CBind _ _ _ x <- bs] ++ certainRefs b
  CMatch ss _ _ -> concatMap certainRefs ss
  CIf a _ _ _ -> certainRefs a
  CForce e -> certainRefs e
  CDo _ _ _ ss -> concat [case st of CSBind _ _ e -> certainRefs e; CSExpr _ e -> certainRefs e; CSLet bs -> concat [certainRefs x | CBind _ _ _ x <- bs] | st <- ss]
  _ -> []

-- | A local or top-level binding. With arity n > 0 the body is a 'CLam'
-- with n parameters, compiled as an uncurried Go function.
data CBind = CBind Name Type Int CExpr
  deriving (Show, Data)

-- | Patterns (one per scrutinee), local bindings, then guarded bodies.
data CRow = CRow [CPat] [CBind] [(Maybe CExpr, CExpr)]
  deriving (Show, Data)

data CPat
  = CPVar Name Type
  | CPWild
  | CPLit Lit
  | CPNum Integer Type Dict Dict   -- ^ an integer literal at a type with Eq and Num dictionaries
  | CPFrac Double Type Dict Dict   -- ^ a decimal literal at a type with Eq and Fractional dictionaries
  | CPCon Name [Type] [CPat]
  | CPForce CPat      -- ^ force a lazy field before matching on it
  | CPEq CExpr CExpr  -- ^ equal, by this (==), to this value: a literal at a type of your own
  | CPAs Name Type CPat
  | CPOr [CPat]       -- ^ any of them, which bind no variables
  deriving (Show, Data)

data CStmt
  = CSBind Name Type CExpr   -- ^ @x <- e@, where e :: m t
  | CSExpr Type CExpr        -- ^ @e@, where e :: m t
  | CSLet [CBind]
  deriving (Show, Data)

-- | What code generation needs to know about each constructor.
data ConInfo = ConInfo
  { ciType :: Name
  , ciParams :: [Name]
  , ciFields :: [(Bool, Type)]   -- ^ (lazy?, field type over ciParams and ciExists)
  , ciTag :: Int
  , ciExists :: [Name]           -- ^ the type variables of the fields the type hides (existential)
  , ciContext :: [Pred]          -- ^ what the constructor says of them, which a match on it gives
  , ciOrder :: [Name]            -- ^ all its type variables, in the order type arguments are given in
  }
  deriving (Show, Data)

-- | A data type: its parameters, how many arguments each takes (0 for a
-- plain type, 1 for the m of StateT s m a), and its constructors.
data DataInfo = DataInfo {diParams :: [Name], diKinds :: [Int], diCons :: [Name], diNewtype :: Bool, diForeign :: Maybe String}
  deriving (Show, Data)

-- | The Prelude's types with names that a function of a Go package may well
-- have, which are the function's then ('Hago.Driver.generateLibrary').
monoidTypes :: [Name]
monoidTypes = ["Sum", "Product", "All", "Any"]

-- | A Go function or value. fSequential: declared @foreign import go
-- sequential@, a promise that the Go function calls the functions it is
-- given one at a time, never from two goroutines at once, as a game
-- library calls its update and draw, so that the program keeps the
-- runtime for one goroutine. fEmbed: the files it is the contents of,
-- instead of something of Go's.
data Foreign = Foreign {fSymbol :: String, fVars :: [Name], fType :: Type, fArity :: Int, fSequential :: Bool, fEmbed :: Maybe Embed}
  deriving (Show, Data)

-- | What @foreign import go embed@ names: where, the path as written, and
-- the files, each by its path from the .hgo file's directory and from here.
-- They are looked for each time (see 'Hago.Driver.locateEmbeds'): an
-- interface in the cache has none.
data Embed = Embed {emLoc :: Loc, emPath :: String, emFiles :: [(FilePath, FilePath)]}
  deriving (Show, Data)

data ClassInfo = ClassInfo
  { clsVars :: [Name]
  , clsKinds :: [Int]              -- ^ how many arguments each variable takes: 0 for Eq, 1 for Monad
  , clsKey :: Int                  -- ^ the parameter that chooses the instance and determines the others
  , clsSupers :: [Pred]            -- ^ over clsVars, each class at most once
  , clsMethods :: [(Name, Scheme)] -- ^ in declaration order: Forall (clsVars ++ own vars) (class : own constraints)
  , clsDefaults :: [Name]          -- ^ methods with a default definition
  , clsDefaultUses :: [(Name, [Name])] -- ^ the methods of the class each default uses
  }
  deriving (Show, Data)

data InstInfo = InstInfo
  { instId :: Name
  , instClass :: Name
  , instVars :: [Name]
  , instCtx :: [Pred]                     -- ^ constraints on instVars
  , instHead :: [Type]                    -- ^ one type per class parameter
  , instMethods :: [(Name, Maybe CExpr)]  -- ^ every method of the class, in order; Nothing if missing
  , instSupers :: [(Name, Dict)]
  , instLoc :: Maybe Loc                  -- ^ where it is written, for its methods' //line
  }
  deriving (Show, Data)

-- | A method's scheme as an instance with these variables sees it: the
-- method's own variables (the a and b of fmap) renamed where the instance
-- uses the same names, as in @instance Functor (Pair a)@, whose a is
-- another. The first n are the class's.
methodFor :: [Name] -> Int -> Scheme -> Scheme
methodFor ivs n (Forall vs ps t) = Forall (map new vs) [IsIn c (map (substTV s) ts) | IsIn c ts <- ps] (substTV s t)
  where
    names = M.fromList [(v, other v) | v <- drop n vs, v `elem` ivs]
    other v = head' [w | k <- [1 :: Int ..], let w = v ++ replicate k '\'', w `notElem` ivs, w `notElem` vs]
    head' = foldr const ""
    new v = M.findWithDefault v v names
    s = M.map TVar names

data TopBind = TopBind
  { tbName :: Name
  , tbParams :: [Name]           -- ^ quantified type variables, in order
  , tbDicts :: [(Name, Pred)]    -- ^ one dictionary parameter per constraint
  , tbType :: Type
  , tbArity :: Int
  , tbBody :: CExpr
  , tbShared :: Bool             -- ^ a value computed once (a CAF), not a function
  , tbLoc :: Maybe Loc           -- ^ where it is defined, for the //line of the Go
  }
  deriving (Show, Data)

data Program = Program
  { progData :: M.Map Name DataInfo
  , progCons :: M.Map Name ConInfo
  , progForeign :: M.Map Name Foreign
  , progClasses :: M.Map Name ClassInfo
  , progInsts :: [InstInfo]
  , progBinds :: [TopBind]   -- ^ in dependency order
  , progSubst :: Subst
  , progSolved :: IM.IntMap Dict
  , progCopies :: M.Map Name Copy
    -- ^ the copies of the Prelude's list producers made for the functions
    -- they are given (see Hago.Inline), by their names
  }
  deriving (Show, Data)

-- | A copy of a list producer (map, filter) made for the function it is
-- given, as the call it stands for: the producer, its type arguments and
-- type there, and the function and its position. Code generation reads a
-- call to the copy as that call where it makes a loop of the list (see
-- Hago.CodeGen's Prod), and calls the copy anywhere else.
data Copy = Copy
  { cpOf :: Name
  , cpTypes :: [Type]
  , cpType :: Type
  , cpParam :: Int
  , cpArg :: CExpr
  }
  deriving (Show, Data)

-- | What an instance that deriving newtype or via makes calls around each
-- method, at the method's type in the other instance and here: applied to
-- the method with everything wrapped and unwrapped, and to the method as it
-- is. Erasing the types with one field leaves one of the two (see
-- "Hago.Via" and "Hago.Newtype"); no program can write the name.
rewrapName :: Name
rewrapName = "rewrap%"

-- | The name of the dictionary parameter for a constraint: dict_Eq_a,
-- dict_MonadState_Int_m.
dictName :: Pred -> Name
dictName (IsIn cls ts) = "dict_" ++ cls ++ concatMap (("_" ++) . tag) ts
  where
    tag = \case
      TVar v -> v
      TCon c as -> con c ++ concatMap (("_" ++) . tag) as
      TFun a b -> "Fn_" ++ tag a ++ "_" ++ tag b
      TApp f x -> tag f ++ "_" ++ tag x
      TMeta m -> "X" ++ show m
    con = \case
      "[]" -> "List"
      "()" -> "Unit"
      "->" -> "Fn"
      c | Just n <- tupleArity c -> "Tup" ++ show n
      c -> map (\x -> if isAlphaNum x then x else '_') c

-- | Splits a function type into its first n argument types and the rest.
splitFun :: Int -> Type -> ([Type], Type)
splitFun 0 t = ([], t)
splitFun n (TFun a b) = let (as, r) = splitFun (n - 1) b in (a : as, r)
splitFun _ t = ([], t)

arrows :: Type -> Int
arrows (TFun _ b) = 1 + arrows b
arrows _ = 0

-- Generic traversals ---------------------------------------------------------------

-- | Every t inside a value, outermost first, looking inside each one too.
-- A name or another string is not looked inside: half the nodes of a
-- program are their characters.
everything :: forall t a. (Data a, Typeable t) => a -> [t]
everything x0 = go x0 []
  where
    go :: forall b. Data b => b -> [t] -> [t]
    go x acc = case eqT @b @t of
      Just Refl -> x : inside x acc
      Nothing -> inside x acc
    inside :: forall b. Data b => b -> [t] -> [t]
    inside x acc
      | Just Refl <- eqT @b @String = acc
      | cannotHold @t @b = acc
      | otherwise = gmapQr (\f rest -> f rest) acc go x

-- | Applies f to every t, innermost first, and not inside a string.
everywhere :: forall t a. (Data a, Typeable t) => (t -> t) -> a -> a
everywhere f = go
  where
    go :: forall b. Data b => b -> b
    go x = case eqT @b @t of
      Just Refl -> f (inside x)
      Nothing -> inside x
    inside :: forall b. Data b => b -> b
    inside x
      | Just Refl <- eqT @b @String = x
      | cannotHold @t @b = x
      | otherwise = gmapT go x

-- | What has expressions inside. 'everything' and 'everywhere' find them by
-- asking of each node which type it is; these go straight to them, ten times
-- as fast, and the passes over a whole program do little else.
class HasExprs a where
  -- | The outermost expressions inside, from left to right.
  foldExprs :: (CExpr -> r -> r) -> a -> r -> r
  mapExprs :: (CExpr -> CExpr) -> a -> a

instance HasExprs CExpr where
  foldExprs f = f
  mapExprs f = f

instance HasExprs a => HasExprs [a] where
  foldExprs f xs r = foldr (foldExprs f) r xs
  mapExprs f = map (mapExprs f)

instance HasExprs CBind where
  foldExprs f (CBind _ _ _ e) = f e
  mapExprs f (CBind n t ar e) = CBind n t ar (f e)

instance HasExprs CRow where
  foldExprs f (CRow ps bs gs) r = foldExprs f ps (foldExprs f bs (foldr (\(g, e) -> maybe id f g . f e) r gs))
  mapExprs f (CRow ps bs gs) = CRow (mapExprs f ps) (mapExprs f bs) [(fmap f g, f e) | (g, e) <- gs]

instance HasExprs CPat where
  foldExprs f = \case
    CPEq a b -> f a . f b
    CPCon _ _ ps -> foldExprs f ps
    CPForce p -> foldExprs f p
    CPAs _ _ p -> foldExprs f p
    CPOr ps -> foldExprs f ps
    _ -> id
  mapExprs f = \case
    CPEq a b -> CPEq (f a) (f b)
    CPCon k ts ps -> CPCon k ts (mapExprs f ps)
    CPForce p -> CPForce (mapExprs f p)
    CPAs x t p -> CPAs x t (mapExprs f p)
    CPOr ps -> CPOr (mapExprs f ps)
    p -> p

instance HasExprs CStmt where
  foldExprs f = \case
    CSBind _ _ e -> f e
    CSExpr _ e -> f e
    CSLet bs -> foldExprs f bs
  mapExprs f = \case
    CSBind x t e -> CSBind x t (f e)
    CSExpr t e -> CSExpr t (f e)
    CSLet bs -> CSLet (mapExprs f bs)

-- | The expressions right inside one.
foldParts :: (CExpr -> r -> r) -> CExpr -> r -> r
foldParts f = \case
  CApp g as -> f g . foldExprs f as
  CLam _ _ b -> f b
  CLet bs b _ -> foldExprs f bs . f b
  CMatch ss rows _ -> foldExprs f ss . foldExprs f rows
  CIf a b c _ -> f a . f b . f c
  CDelay _ e -> f e
  CForce e -> f e
  CDo _ _ _ ss -> foldExprs f ss
  _ -> id

mapParts :: (CExpr -> CExpr) -> CExpr -> CExpr
mapParts f = \case
  CApp g as -> CApp (f g) (map f as)
  CLam ps r b -> CLam ps r (f b)
  CLet bs b t -> CLet (mapExprs f bs) (f b) t
  CMatch ss rows t -> CMatch (map f ss) (mapExprs f rows) t
  CIf a b c t -> CIf (f a) (f b) (f c) t
  CDelay t e -> CDelay t (f e)
  CForce e -> CForce (f e)
  CDo m d r ss -> CDo m d r (mapExprs f ss)
  e -> e

-- | Every expression inside, outermost first, looking inside each one too.
exprsIn :: HasExprs a => a -> [CExpr]
exprsIn x = foldExprs visit x []
  where
    visit e rest = e : foldParts visit e rest

-- | Applies f to every expression, innermost first.
overExprs :: HasExprs a => (CExpr -> CExpr) -> a -> a
overExprs f = mapExprs go
  where
    go e = f (mapParts go e)

-- | Applies f to every outermost type of a definition's code, those inside
-- its dictionaries too.
overTypes :: (Type -> Type) -> CExpr -> CExpr
overTypes f = go
  where
    go = \case
      CVar x ref t -> CVar x (vref ref) (f t)
      CCon k ts t -> CCon k (map f ts) (f t)
      CNum n t d -> CNum n (f t) (dict d)
      CFrac x t d -> CFrac x (f t) (dict d)
      CLam ps r b -> CLam [(p, f t) | (p, t) <- ps] (f r) (go b)
      CLet bs b t -> CLet (map bind bs) (go b) (f t)
      CMatch ss rows t -> CMatch (map go ss) (map row rows) (f t)
      CIf a b c t -> CIf (go a) (go b) (go c) (f t)
      CDelay t e -> CDelay (f t) (go e)
      CDo m d r ss -> CDo (f m) (dict d) (f r) (map stmt ss)
      e -> mapParts go e
    vref = \case
      Inst ts ds -> Inst (map f ts) (map dict ds)
      SelfGroup -> SelfGroup
    dict = \case
      DInst i ts ds -> DInst i (map f ts) (map dict ds)
      DSuper d s -> DSuper (dict d) s
      d -> d
    bind (CBind n t ar e) = CBind n (f t) ar (go e)
    row (CRow ps bs gs) = CRow (map pat ps) (map bind bs) [(fmap go g, go e) | (g, e) <- gs]
    pat = \case
      CPVar x t -> CPVar x (f t)
      CPNum n t a b -> CPNum n (f t) (dict a) (dict b)
      CPFrac x t a b -> CPFrac x (f t) (dict a) (dict b)
      CPCon k ts ps -> CPCon k (map f ts) (map pat ps)
      CPForce p -> CPForce (pat p)
      CPEq a b -> CPEq (go a) (go b)
      CPAs x t p -> CPAs x (f t) (pat p)
      CPOr ps -> CPOr (map pat ps)
      p -> p
    stmt = \case
      CSBind x t e -> CSBind x (f t) (go e)
      CSExpr t e -> CSExpr (f t) (go e)
      CSLet bs -> CSLet (map bind bs)

-- | Every outermost type of a definition's code, before those given: with
-- those inside its dictionaries, or without.
typesIn :: Bool -> CExpr -> [Type] -> [Type]
typesIn dicts = go
  where
    go = \case
      CVar _ ref t -> vref ref . (t :)
      CCon _ ts t -> (ts ++) . (t :)
      CNum _ t d -> (t :) . dict d
      CFrac _ t d -> (t :) . dict d
      CLam ps r b -> (map snd ps ++) . (r :) . go b
      CLet bs b t -> each bind bs . go b . (t :)
      CMatch ss rows t -> each go ss . each row rows . (t :)
      CIf a b c t -> go a . go b . go c . (t :)
      CDelay t e -> (t :) . go e
      CDo m d r ss -> (m :) . dict d . (r :) . each stmt ss
      e -> foldParts go e
    each f xs rest = foldr f rest xs
    vref = \case
      Inst ts ds -> (ts ++) . each dict ds
      SelfGroup -> id
    dict d = if dicts then inDict d else id
    inDict = \case
      DInst _ ts ds -> (ts ++) . each inDict ds
      DSuper d _ -> inDict d
      _ -> id
    bind (CBind _ t _ e) = (t :) . go e
    row (CRow ps bs gs) = each pat ps . each bind bs . each (\(g, e) -> maybe id go g . go e) gs
    pat = \case
      CPVar _ t -> (t :)
      CPNum _ t a b -> (t :) . dict a . dict b
      CPFrac _ t a b -> (t :) . dict a . dict b
      CPCon _ ts ps -> (ts ++) . each pat ps
      CPForce p -> pat p
      CPEq a b -> go a . go b
      CPAs _ t p -> (t :) . pat p
      CPOr ps -> each pat ps
      _ -> id
    stmt = \case
      CSBind _ t e -> (t :) . go e
      CSExpr t e -> (t :) . go e
      CSLet bs -> each bind bs

-- | Whether a b cannot have a t inside: a type is made of types, names and
-- numbers, and a dictionary of those and dictionaries. Every expression of
-- the core has its type, so a traversal for anything else that goes into
-- them spends most of its time there.
cannotHold :: forall t b. (Typeable t, Typeable b) => Bool
cannotHold
  | Just Refl <- eqT @b @Type = not (isType || small)
  | Just Refl <- eqT @b @Dict = not (isType || small || isJust (eqT @t @Dict))
  | otherwise = False
  where
    isType = isJust (eqT @t @Type)
    small = isJust (eqT @t @Int) || isJust (eqT @t @Char) || isJust (eqT @t @String)

-- | Every name bound inside: parameters, pattern variables, local bindings.
coreBinders :: HasExprs a => a -> [Name]
coreBinders x0 = foldExprs visit x0 []
  where
    visit e = here e . foldParts visit e
    here = \case
      CLam ps _ _ -> (map fst ps ++)
      CLet bs _ _ -> (map bound bs ++)
      CMatch _ rows _ -> (concatMap rowBinders rows ++)
      CDo _ _ _ ss -> (concatMap stmt ss ++)
      _ -> id
    bound (CBind n _ _ _) = n
    stmt = \case
      CSBind x _ _ -> [x]
      CSLet bs -> map bound bs
      _ -> []

-- | The names a row binds: its patterns' and its bindings'.
rowBinders :: CRow -> [Name]
rowBinders (CRow ps bs _) = concatMap patBinders ps ++ [n | CBind n _ _ _ <- bs]

-- | The variables an expression uses that it does not bind.
freeVars :: CExpr -> S.Set Name
freeVars = go S.empty
  where
    go bound = \case
      CVar x _ _ -> if S.member x bound then S.empty else S.singleton x
      CApp f as -> S.unions (go bound f : map (go bound) as)
      CLam ps _ b -> go (S.union bound (S.fromList (map fst ps))) b
      CLet bs b _ ->
        let bound' = S.union bound (S.fromList [n | CBind n _ _ _ <- bs])
         in S.unions (go bound' b : [go bound' x | CBind _ _ _ x <- bs])
      CMatch ss rows _ -> S.unions (map (go bound) ss ++ map (row bound) rows)
      CIf a b c _ -> S.unions (map (go bound) [a, b, c])
      CDelay _ x -> go bound x
      CForce x -> go bound x
      CDo _ _ _ ss -> stmts bound ss
      _ -> S.empty
    row bound (CRow pats bs gs) =
      let bound' = S.unions [bound, S.fromList (concatMap patBinders pats), S.fromList [n | CBind n _ _ _ <- bs]]
       in S.unions ([go bound' x | CBind _ _ _ x <- bs] ++ concat [maybe [] (pure . go bound') g ++ [go bound' e] | (g, e) <- gs]
                     ++ map (go bound) (foldExprs (:) pats []))
    stmts _ [] = S.empty
    stmts bound (st : rest) = case st of
      CSBind x _ e -> S.union (go bound e) (stmts (S.insert x bound) rest)
      CSExpr _ e -> S.union (go bound e) (stmts bound rest)
      CSLet bs ->
        let bound' = S.union bound (S.fromList [n | CBind n _ _ _ <- bs])
         in S.unions ([go bound' x | CBind _ _ _ x <- bs] ++ [stmts bound' rest])

-- | Every name the expression binds replaced by what fresh makes of it, in
-- its scope: parameters, local bindings, pattern variables, variables of
-- do blocks. Free variables stay.
renameBinders :: forall m. Monad m => (Name -> m Name) -> CExpr -> m CExpr
renameBinders fresh = expr M.empty
  where
    freshAll :: M.Map Name Name -> [Name] -> m (M.Map Name Name)
    freshAll env xs = do
      ys <- mapM fresh xs
      pure (foldr (uncurry M.insert) env (zip xs ys))
    ren env x = M.findWithDefault x x env

    expr env = \case
      CVar x ref t -> pure (CVar (ren env x) ref t)
      CApp f as -> CApp <$> expr env f <*> mapM (expr env) as
      CLam ps r b -> do
        env' <- freshAll env (map fst ps)
        CLam [(ren env' p, t) | (p, t) <- ps] r <$> expr env' b
      CLet bs b t -> do
        env' <- freshAll env [n | CBind n _ _ _ <- bs]
        CLet <$> mapM (bind env') bs <*> expr env' b <*> pure t
      CMatch ss rows t -> CMatch <$> mapM (expr env) ss <*> mapM (row env) rows <*> pure t
      CIf a b c t -> CIf <$> expr env a <*> expr env b <*> expr env c <*> pure t
      CDelay t x -> CDelay t <$> expr env x
      CForce x -> CForce <$> expr env x
      CDo m d r ss -> CDo m d r <$> stmts env ss
      e -> pure e

    bind env (CBind n t ar b) = CBind (ren env n) t ar <$> expr env b

    row env (CRow ps bs gs) = do
      env1 <- freshAll env (concatMap patBinders ps)
      ps' <- mapM (pat env env1) ps
      env2 <- freshAll env1 [n | CBind n _ _ _ <- bs]
      CRow ps' <$> mapM (bind env2) bs <*> mapM (\(g, e) -> (,) <$> traverse (expr env2) g <*> expr env2 e) gs

    -- the names a pattern binds take env', what it compares with takes env
    pat env env' = \case
      CPVar x t -> pure (CPVar (ren env' x) t)
      CPAs x t q -> CPAs (ren env' x) t <$> pat env env' q
      CPCon k ts qs -> CPCon k ts <$> mapM (pat env env') qs
      CPForce q -> CPForce <$> pat env env' q
      CPEq f v -> CPEq <$> expr env f <*> expr env v
      CPOr qs -> CPOr <$> mapM (pat env env') qs
      q -> pure q

    stmts _ [] = pure []
    stmts env (st : rest) = case st of
      CSBind x t e -> do
        e' <- expr env e
        env' <- freshAll env [x | x /= "_"]
        (CSBind (ren env' x) t e' :) <$> stmts env' rest
      CSExpr t e -> do
        e' <- expr env e
        (CSExpr t e' :) <$> stmts env rest
      CSLet bs -> do
        env' <- freshAll env [n | CBind n _ _ _ <- bs]
        bs' <- mapM (bind env') bs
        (CSLet bs' :) <$> stmts env' rest

patBinders :: CPat -> [Name]
patBinders = \case
  CPVar x _ -> [x]
  CPAs x _ q -> x : patBinders q
  CPCon _ _ qs -> concatMap patBinders qs
  CPForce q -> patBinders q
  _ -> []

-- | Only the definitions main reaches. Specialisation emits only those, but
-- inlining leaves behind what it copied into every caller (IO's pure in
-- main = pure ()), and append, which code generation calls for ++ on lists,
-- is kept for that alone, as a producer is with its copies: what nothing
-- calls any more is not written to Go.
reachableFromMain :: Program -> Program
reachableFromMain prog = prog {progBinds = [b | (i, b) <- zip [0 ..] (progBinds prog), IS.member i live]}
  where
    -- each definition by its place, and the places of those it refers to
    places = N.table (zip (map tbName (progBinds prog)) [0 :: Int ..])
    referred = IM.fromDistinctAscList (zip [0 ..] (sideBySide [length rs `seq` rs | b <- progBinds prog, let rs = mapMaybe (`N.at` places) (refs b)]))
    refs b =
      let rs = nubOrd (coreRefs (tbBody b))
          -- a copy of a producer is read as the producer given its function
          -- where its list is folded, so both are kept with it
          originals = concat [cpOf c : coreRefs (cpArg c) | r <- rs, Just c <- [M.lookup r (progCopies prog)]]
       in (if "primAppend" `elem` rs then "append" : rs else rs) ++ originals
    live = go IS.empty (maybe [] pure (N.at "main" places))
    go seen = \case
      [] -> seen
      n : rest
        | IS.member n seen -> go seen rest
        | otherwise -> go (IS.insert n seen) (IM.findWithDefault [] n referred ++ rest)
