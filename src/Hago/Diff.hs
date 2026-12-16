{-# LANGUAGE LambdaCase #-}

-- | hago diff: what changed in a package's API between two versions, and
-- which number of the version that asks to change, as elm diff does. A
-- package's API is what each of its modules exports, with the types the
-- type checker gives it (as hago doc shows them), and the instances its
-- modules define. Two versions of a thing are the same when they are
-- written the same once their type variables are named in the order they
-- appear and every type and class is named with its module.
module Hago.Diff (Api, Bump (..), apiOf, packageModules, report, verdict) where

import Control.Applicative ((<|>))
import Control.Monad (forM)
import Data.Char (isAlphaNum, isDigit, isUpper)
import Data.List (elemIndex, intercalate, nub, sort)
import qualified Data.Map as M
import Hago.Cache (Iface (..))
import Hago.Core (ClassInfo (..), ConInfo (..), DataInfo (..), Pred (..), Scheme (..), Type (..))
import Hago.Doc (classHead, context, dataDeclaration, operator, stype)
import Hago.Rename (Renamed (..), Table (..))
import Hago.Syntax (Assoc (..), Name, SType (..), fieldOf, unqual)
import Hago.TcMonad (forallText, InstHead (..), predTexts, pretty, prettyAtom)
import Hago.Test (isTestFile)
import Hago.Typecheck (Checked (..), primSchemes)
import System.Directory (doesDirectoryExist, doesFileExist, listDirectory)
import System.FilePath (dropExtension, takeExtension, (</>))

-- | What a package gives: what each of its modules exports, and the
-- instances they define, which every module that imports one sees.
data Api = Api {apiModules :: M.Map Name (M.Map Key Item), apiInstances :: M.Map Key Item}

-- | A thing a package gives: its kind, for the order things are listed in
-- (types and classes, then values), and its name, or an instance's head.
type Key = (Int, String)

-- | A thing as people read it, with every type named with its module (for
-- a change that only that shows), and in the form two versions compare.
data Item = Item {itShown :: [String], itQualified :: [String], itCanon :: [String]}

data Style = Shown | Qualified | Canonical
  deriving (Eq)

item :: (Style -> [String]) -> Item
item f = Item (f Shown) (map (map (\c -> if c == '\0' then '.' else c)) (f Qualified)) (f Canonical)

-- | A type's or class's name, which unqual leaves whole but for people.
named :: Style -> Name -> Name
named Shown n = n
named _ n = map (\c -> if c == '.' then '\0' else c) n

-- | Type variables named by where they come in the order given, for the
-- form that is compared.
renamer :: Style -> [Name] -> Name -> Name
renamer Canonical order v = maybe v (\i -> '%' : show i) (elemIndex v order)
renamer _ _ v = v

mapType :: (Name -> Name) -> (Name -> Name) -> Type -> Type
mapType v c = go
  where
    go = \case
      TVar x -> TVar (v x)
      TCon k ts -> TCon (c k) (map go ts)
      TFun a b -> TFun (go a) (go b)
      TApp f x -> TApp (go f) (go x)
      t -> t

mapPred :: (Name -> Name) -> (Name -> Name) -> Pred -> Pred
mapPred v c (IsIn k ts) = IsIn (c k) (map (mapType v c) ts)

mapSType :: (Name -> Name) -> (Name -> Name) -> SType -> SType
mapSType v c = go
  where
    go = \case
      STVar x -> STVar (v x)
      STCon k ts -> STCon (c k) (map go ts)
      STFun a b -> STFun (go a) (go b)
      STApp f ts -> STApp (go f) (map go ts)
      STForall vs ctx t -> STForall (map v vs) [(c k, map go ts) | (k, ts) <- ctx] (go t)

typeVars :: Type -> [Name]
typeVars = \case
  TVar v -> [v]
  TCon _ ts -> concatMap typeVars ts
  TFun a b -> typeVars a ++ typeVars b
  TApp f x -> typeVars f ++ typeVars x
  _ -> []

predVars :: Pred -> [Name]
predVars (IsIn _ ts) = concatMap typeVars ts

stypeVars :: SType -> [Name]
stypeVars = \case
  STVar v -> [v]
  STCon _ ts -> concatMap stypeVars ts
  STFun a b -> stypeVars a ++ stypeVars b
  STApp f ts -> stypeVars f ++ concatMap stypeVars ts
  STForall vs _ t -> vs ++ stypeVars t

-- | A context; compared, in any order.
contextIn :: Style -> [Pred] -> String
contextIn Canonical ps = case sort (nub (predTexts id ps)) of
  [] -> ""
  qs -> "(" ++ intercalate ", " qs ++ ") => "
contextIn _ ps = context ps

-- | A type with its context, its variables named after the ones given.
-- Compared, it also says the order type arguments (f @t) are given in when
-- that is not the one the variables have in the type.
schemeIn :: Style -> [Name] -> Scheme -> String
schemeIn style fixed (Forall vs ps t) = (if style /= Canonical && null fixed then forallText id vs ps t else "") ++ contextIn style (map (mapPred v c) ps) ++ pretty (mapType v c t)
  ++ (if style == Canonical && vs /= order then " -- @" ++ unwords (map v vs) else "")
  where
    order = nub (fixed ++ typeVars t ++ concatMap predVars ps)
    v = renamer style order
    c = named style

-- The API -------------------------------------------------------------------------

-- | The API of a package's modules, given them compiled with everything
-- they import.
apiOf :: [Name] -> [(Name, FilePath, String, Iface)] -> Api
apiOf names units = Api (M.fromList [(n, exportsOf n i) | n <- names, Just i <- [M.lookup n ifaces]]) instances
  where
    ifaces = M.fromList [(n, i) | (n, _, _, i) <- units]
    allChecked = mconcat [ifChecked i | (_, _, _, i) <- units]
    synonyms = M.unions [ifSynonyms i | (_, _, _, i) <- units]
    fixities = M.fromListWith (flip (++)) [(n, [f]) | (_, _, _, i) <- units, (n, f) <- ifFixities i]
    classOf = M.fromList [(m, c) | (c, ci) <- M.toList (ckClasses allChecked), (m, _) <- clsMethods ci]
    -- the fields' classes are the records', which their constructors show
    instances = M.fromList
      [ instanceItem c ih
      | n <- names, Just i <- [M.lookup n ifaces], ((c, _), ih) <- M.toList (ckInsts (ifChecked i)), fieldOf c == Nothing ]

    exportsOf n iface = M.fromList (types ++ values)
      where
        table = M.findWithDefault (Table M.empty M.empty M.empty) n (rnExports (ifRenamed iface))
        exported k = M.lookup (unqual k) (tVals table) == Just k
        types = [((1, s), typeItem exported s i) | (s, i) <- M.toList (tTypes table)]
        -- a constructor is its type's, and a method its class's when the
        -- module exports the class
        values =
          [ ((2, s), valueItem (M.findWithDefault [] i fixities) s sc)
          | (s, i) <- M.toList (tVals table)
          , not (M.member i (ckCons allChecked))
          , maybe True (`notElem` M.elems (tTypes table)) (M.lookup i classOf)
          , Just sc <- [M.lookup i (ckVars allChecked) <|> M.lookup i primSchemes] ]

    typeItem exported s i
      | Just ci <- M.lookup i (ckClasses allChecked) = classItem exported s i ci
      | Just syn <- M.lookup i synonyms = synonymItem s syn
      | Just d <- M.lookup i (ckData allChecked) = dataItem exported s i d
      | otherwise = item (const ["data " ++ s])

    dataItem exported s i d = item $ \style ->
      let c = named style
          con ci =
            let v = renamer style (nub (diParams d ++ concatMap (typeVars . snd) (ciFields ci) ++ concatMap predVars (ciContext ci)))
             in ci { ciFields = [(lz, mapType v c t) | (lz, t) <- ciFields ci]
                   , ciContext = map (mapPred v c) (ciContext ci)
                   , ciExists = map v (ciExists ci) }
          cons = M.fromList [(k, con ci) | k <- diCons d, Just ci <- [M.lookup k (ckCons allChecked)]]
          -- whether an abstract type is a newtype is not for its users to know
          d' = d {diParams = map (renamer style (diParams d)) (diParams d), diNewtype = diNewtype d && any exported (diCons d)}
       in dataDeclaration cons (ckRecords allChecked) exported (ownName style s i) i d'
            -- what each parameter takes, which an abstract type does not show
            ++ ["-- kinds " ++ show (diKinds d) | style == Canonical]

-- | A data type's or class's name, as exported and, but for people, as
-- defined: one module's T is not another's.
ownName :: Style -> Name -> Name -> Name
ownName Shown s _ = s
ownName style _ i = named style i

valueItem :: [(Assoc, Int)] -> Name -> Scheme -> Item
valueItem fixity s sc = item $ \style ->
  [assoc a ++ " " ++ show p ++ " " ++ s | (a, p) <- fixity] ++ [operator s ++ " :: " ++ schemeIn style [] sc]
  where
    assoc = \case
      AssocL -> "infixl"
      AssocR -> "infixr"
      AssocN -> "infix"

synonymItem :: Name -> ([Name], SType) -> Item
synonymItem s (ps, t) = item $ \style ->
  let v = renamer style (nub (ps ++ stypeVars t))
   in [unwords ("type" : s : map v ps) ++ " = " ++ stype (mapSType v (named style) t)]

-- | A class with the methods it exports: a method added, even with a
-- default, or one that loses its default, changes the class, as a
-- constructor added changes a data type.
classItem :: (Name -> Bool) -> Name -> Name -> ClassInfo -> Item
classItem exported s i ci = item $ \style ->
  let vars = clsVars ci
      v = renamer style vars
      ci' = ci {clsVars = map v vars, clsSupers = map (mapPred v (named style)) (clsSupers ci)}
      methods = [(m, sc) | (m, sc) <- clsMethods ci, exported m]
      method (m, Forall vs ps t) =
        "  " ++ operator (unqual m) ++ " :: " ++ schemeIn style vars (Forall vs (drop 1 ps) t)
          ++ (if m `elem` clsDefaults ci then "  -- has a default" else "")
      ls = map method methods
   in (classHead (ownName style s i) ci' ++ (if null methods then "" else " where")) : (if style == Canonical then sort ls else ls)

instanceItem :: Name -> InstHead -> (Key, Item)
instanceItem cls ih = ((3, concat (headOf Canonical)), item (\style -> ["instance " ++ contextOf style ++ concat (headOf style)]))
  where
    order = nub (concatMap typeVars (ihHead ih) ++ concatMap predVars (ihCtx ih))
    headOf style = [unqual (named style cls), " ", unwords (map (prettyAtom . mapType (renamer style order) (named style)) (ihHead ih))]
    contextOf style = contextIn style (map (mapPred (renamer style order) (named style)) (ihCtx ih))

-- | The modules of the package whose Go module is at a directory: the .hgo
-- files under it whose path is their module's name, Data/Foo.hgo for
-- Data.Foo, as importing them looks for them. Directories whose name does
-- not start with a capital (examples/, a Go package's) and those with a
-- go.mod of their own, another Go module, are not looked in, Main.hgo at the
-- root is a program, and the files hago test runs are the package's tests.
packageModules :: FilePath -> IO [Name]
packageModules root = go []
  where
    go parts = do
      let dir = foldl (</>) root parts
      entries <- sort <$> listDirectory dir
      fmap concat . forM entries $ \e -> do
        isDir <- doesDirectoryExist (dir </> e)
        nested <- if isDir then doesFileExist (dir </> e </> "go.mod") else pure False
        if isDir
          then if moduleName e && not nested then go (parts ++ [e]) else pure []
          else pure [intercalate "." (parts ++ [dropExtension e]) | takeExtension e == ".hgo", moduleName (dropExtension e), not (null parts && e == "Main.hgo"), not (isTestFile e)]
    moduleName = \case
      c : cs -> isUpper c && all (\x -> isAlphaNum x || x == '_') cs
      [] -> False

-- Comparing ---------------------------------------------------------------------------

data Change = Removed Item | Changed Item Item | Added Item

changes :: M.Map Key Item -> M.Map Key Item -> [Change]
changes old new =
  [Removed a | (k, a) <- M.toList old, not (M.member k new)]
    ++ [Changed a b | (k, a) <- M.toList old, Just b <- [M.lookup k new], itCanon a /= itCanon b]
    ++ [Added b | (k, b) <- M.toList new, not (M.member k old)]

-- | Which number of the version a change asks to change.
data Bump = Patch | Minor | Major
  deriving (Eq, Ord)

-- | What changed from one version to the other, module by module, and the
-- bump that asks for: something removed or changed is major, only
-- additions minor, and nothing in the API a patch.
report :: Api -> Api -> ([String], Bump)
report old new = (intercalate [""] sections, bump)
  where
    olds = apiModules old
    news = apiModules new
    removed = M.keys (M.difference olds news)
    added = M.keys (M.difference news olds)
    perModule = [(n, cs) | (n, o) <- M.toList (M.intersection olds news), let cs = changes o (news M.! n), not (null cs)]
    instanceChanges = changes (apiInstances old) (apiInstances new)
    every = concatMap snd perModule ++ instanceChanges
    bump
      | not (null removed) || any breaking every = Major
      | not (null added) || not (null every) = Minor
      | otherwise = Patch
    breaking = \case
      Added _ -> False
      _ -> True
    sections =
      [["Removed modules: " ++ intercalate ", " removed ++ "."] | not (null removed)]
        ++ [["New modules: " ++ intercalate ", " added ++ "."] | not (null added)]
        ++ [(n ++ ":") : concatMap changeLines cs | (n, cs) <- perModule]
        ++ [("Instances:" : concatMap changeLines instanceChanges) | not (null instanceChanges)]
    changeLines = \case
      Removed a -> labelled "removed  " (itShown a)
      Added b -> labelled "added    " (itShown b)
      Changed a b
        | itShown a /= itShown b -> labelled "changed  " (itShown a) ++ labelled "     to  " (itShown b)
        | otherwise -> labelled "changed  " (itQualified a) ++ labelled "     to  " (itQualified b)
    labelled label = \case
      first : rest -> ("  " ++ label ++ first) : map (replicate 11 ' ' ++) rest
      [] -> []

-- | What the bump means for the version numbers: given the old version, if
-- it is a git tag that is one (v1.2.0), the new one if it is too, and the
-- module path of the package's go.mod.
verdict :: Bump -> Maybe String -> Maybe String -> Maybe String -> [String]
verdict bump oldTag newTag modulePath = case (oldTag >>= version, newTag >>= \t -> (,) t <$> version t) of
  (Nothing, _) -> [reason ++ "."]
  (Just o, Just (t, n))
    | n >= next o -> [reason ++ ", and " ++ t ++ " says so."]
    | otherwise -> [reason ++ ", so " ++ t ++ " should have been " ++ showVersion (next o) ++ "."] ++ v0 o ++ goPath o
  (Just o, Nothing) -> [reason ++ ", so the next version is " ++ showVersion (next o) ++ "."] ++ v0 o ++ goPath o
  where
    reason = case bump of
      Patch -> "Nothing in the API changed: a patch"
      Minor -> "Only additions: a minor change"
      Major -> "Something was removed or changed: a major change"
    next (a, b, c) = case bump of
      Major | a == 0 -> (0, b + 1, 0)
      Major -> (a + 1, 0, 0)
      Minor -> (a, b + 1, 0)
      Patch -> (a, b, c + 1)
    v0 (a, _, _)
      | bump == Major, a == 0 = ["In v0, which promises nothing, the second number is the one that changes; v1.0.0", "promises the API from then on."]
      | otherwise = []
    -- Go's rule: from v2 on, the module path ends in /vN
    goPath o@(a, _, _) = case modulePath of
      Just p | bump == Major, a >= 1, let (n, _, _) = next o, let path = withoutSuffix p ++ "/v" ++ show n, path /= p ->
        [ "From v2 on, Go wants the module path to end in the major version: make the go.mod say"
        , "  module " ++ path
        , "and programs get it with"
        , "  go get " ++ path ++ "@" ++ showVersion (next o) ]
      _ -> []
    -- example.com/pkg of example.com/pkg/v2
    withoutSuffix p = case break (== '/') (reverse p) of
      (n, '/' : rest) | 'v' : digits <- reverse n, number digits -> reverse rest
      _ -> p
    version = \case
      'v' : rest -> case splitDots (takeWhile (`notElem` "-+") rest) of
        [a, b, c] | all number [a, b, c] -> Just (read a :: Int, read b :: Int, read c :: Int)
        _ -> Nothing
      _ -> Nothing
    number s = not (null s) && all isDigit s
    splitDots s = case break (== '.') s of
      (a, '.' : more) -> a : splitDots more
      (a, _) -> [a]
    showVersion (a, b, c) = "v" ++ show a ++ "." ++ show b ++ "." ++ show c
