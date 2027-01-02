{-# LANGUAGE LambdaCase #-}

-- | What an editor asks of a source (see "Hago.Lsp"): its outline, and, of a
-- module as it was checked, what the name at a place is, where it is
-- defined, and what can be written there.
--
-- Places are lines and columns from 1, as the lexer counts them.
module Hago.Look
  ( Outline (..), outline
  , Found (..), Target (..), nameAt, describe, definitionIn
  , Item (..), ItemKind (..), completions, fieldsAt, moduleNames, holeName
  , unsigned, importing, exportsOfModule
  ) where

import Data.Char (isAlphaNum, isSpace, isUpper, toLower)
import Data.List (dropWhileEnd, intercalate, isPrefixOf, nub, sortOn, stripPrefix)
import qualified Data.Map as M
import Data.Maybe (fromMaybe, isJust, listToMaybe, mapMaybe)
import qualified Data.Set as S
import Hago.Cache (Iface (..))
import Hago.Core
import Hago.Doc (Kind (..), Unit, about, declared, header, preludeHelper)
import Hago.Driver (Looked (..), isLibraryFile, tokenWidth)
import Hago.Lexer
import Hago.Rename (Renamed (..), Table (..), tableOf)
import Hago.Syntax hiding (Item)
import Hago.TcMonad (Record (..), Seen (..), nameMetas, pretty, prettyScheme)
import Hago.Typecheck (Checked (..), firstLoc)

-- | A declaration at the top of a module: its name, what it is, and its
-- first and last lines.
data Outline = Outline {olName :: Name, olKind :: Kind, olLines :: (Int, Int)}

-- | The declarations of a module, in order, each name once.
outline :: String -> [Outline]
outline src = joined (concatMap named (declarations src))
  where
    named ts@(t : _) = case declared (map tokVal ts) of
      (KOther, _) -> case map tokVal ts of
        TKey "instance" : _ -> [Outline (instanceName ts) KOther (tokLine t, lastLine ts)]
        _ -> []
      (kind, names) -> [Outline n kind (tokLine t, lastLine ts) | n <- names]
    named [] = []
    lastLine = maximum . map tokLine
    instanceName ts = unwords ("instance" : [c | TConId c <- takeWhile (/= TKey "where") (afterContext (map tokVal ts))])
    afterContext ts = if TKey "=>" `elem` takeWhile (/= TKey "where") ts then drop 1 (dropWhile (/= TKey "=>") ts) else ts
    -- a signature with the definition and the clauses after it
    joined = \case
      a : b : rest | olName a == olName b, olKind a == olKind b, olKind a /= KOther ->
        joined (a {olLines = (fst (olLines a), snd (olLines b))} : rest)
      a : rest -> a : joined rest
      [] -> []

-- | The tokens of each declaration at the top: one starts in the first column.
declarations :: String -> [[Token]]
declarations = starts . tokens
  where
    starts = \case
      [] -> []
      t : rest -> let (body, more) = break ((== 1) . tokCol) rest in (t : body) : starts more

tokens :: String -> [Token]
tokens = either (const []) id . lexer

-- Names -----------------------------------------------------------------------------

-- | The name at a place: from where to where it is, what it is, and its type
-- there, if it was checked.
data Found = Found {fdLine :: Int, fdFrom :: Int, fdTo :: Int, fdTarget :: Target, fdType :: Maybe Type}

data Target
  = Local Name (Maybe (Int, Int))   -- ^ a variable of a definition, and where it is bound
  | Global Name                     -- ^ of the top of a module, by its internal name
  | Field Name (Maybe Name)         -- ^ a field, and the type it is of
  | OfModule Name                   -- ^ a module, where it is imported

-- | What is at a line and column of a text. What was checked of the module
-- is of that text if nothing was typed since.
nameAt :: Looked -> String -> (Int, Int) -> Maybe Found
nameAt lk src (line, col) = listToMaybe (mapMaybe at [t | t <- here, tokCol t <= col, col <= tokCol t + width t])
  where
    toks = tokens src
    -- the last first: between two that touch, the one that starts there
    here = reverse (sortOn tokCol (filter ((== line) . tokLine) toks))
    current = src == lkSource lk
    text = fromMaybe "" (listToMaybe (drop (line - 1) (lines src)))
    width t = tokenWidth (drop (tokCol t - 1) text)
    uses = if current then localUses (lkModule lk) toks else []
    at t = case tokVal t of
      TVarId x -> Just (found t (value x t))
      TConId x -> Just (found t (constructor x t))
      TVarSym x -> Just (found t (value x t))
      TConSym x -> Just (found t (value x t))
      TProj x -> Just (found t (field x t))
      TLabel x -> Just (found t (field x t))
      _ -> Nothing
    found t (target, ty) = Found line (tokCol t) (tokCol t + width t) target ty
    seenAt t x = listToMaybe [s | current, s <- lkSeen lk, let (_, l, c) = snLoc s, l == tokLine t, c == tokCol t, unqual (snName s) == unqual x]
    (vals, types) = lkSpelled lk
    value x t
      -- a variable where it is used, and where it is bound, whose type is that of a use
      | Just b <- lookup place uses = (Local x (Just b), typeOf b)
      | place `elem` map snd uses = (Local x (Just place), typeOf place)
      | Just s <- seenAt t x = (if isJust (snOf s) then Field x (typeName =<< snOf s) else if snName s == x && M.lookup x vals /= Just x then Local x Nothing else Global (snName s), Just (snType s))
      | otherwise = (maybe (labelOrLocal x) Global (M.lookup x vals), Nothing)
      where
        place = (tokLine t, tokCol t)
        typeOf b = listToMaybe ([snType s | Just s <- [seenAt t x]] ++ [snType s | s <- lkSeen lk, snName s == x, let (_, l, c) = snLoc s, (l, c) == b || (l, c) `elem` [u | (u, b') <- uses, b' == b]])
    labelOrLocal x = if null (recordsWith lk x) then Local x Nothing else Field x Nothing
    constructor x t
      | x `elem` map impModule (modImports (lkModule lk)), importLine = (OfModule x, Nothing)
      | Just s <- seenAt t x = (Global (snName s), Just (snType s))
      | Just i <- M.lookup x types = (Global i, Nothing)
      | Just i <- M.lookup x vals = (Global i, Nothing)
      | otherwise = (OfModule (fromMaybe x (listToMaybe [impModule i | i <- modImports (lkModule lk), impAs i == Just x])), Nothing)
    importLine = take 6 (dropWhile isSpace text) == "import"
    field x t = let s = seenAt t x in (Field x (typeName =<< snOf =<< s), snType <$> s)

typeName :: Type -> Maybe Name
typeName = \case
  TCon c _ -> Just c
  _ -> Nothing

recordsWith :: Looked -> Name -> [(Name, Record)]
recordsWith lk x = [(t, r) | (t, r) <- M.toList (ckRecords (allOf lk)), M.member x (recFields r)]

allOf :: Looked -> Checked
allOf lk = mconcat [ifChecked i | (_, _, _, i) <- lkUnits lk]

-- | The modules that come with hago.
libraryOf :: Looked -> S.Set Name
libraryOf lk = S.fromList [m | (m, p, _, _) <- lkUnits lk, isLibraryFile p]

-- | The module that defines a name, by its internal one, and its name there.
homeOf :: Looked -> Name -> (Name, Name)
homeOf lk i = case splitQual i of
  (Just m, n) -> (m, n)
  (Nothing, n) | n == "main", modName (lkModule lk) == "Main" -> ("Main", n)
               | otherwise -> ("Prelude", n)

-- | What is said of a name: code, and its comment.
describe :: Looked -> Found -> ([String], [String])
describe lk f = case fdTarget f of
  Local x _ -> (maybe [] (\t -> [written x ++ " :: " ++ shown t]) (fdType f), [])
  Global i ->
    let (m, n) = homeOf lk i
        declaration = about units m n
        plain = [written n ++ " :: " ++ prettyScheme (ckClasses everyone) sc | Just sc <- [M.lookup i (ckVars everyone)]]
        (code, doc) = case declaration of
          -- the type of one without a signature, with names for its variables
          Just (c, d) | not (null c) -> (if S.member i (ckUnsigned everyone) then plain else c, d)
          _ -> (plain, [])
        -- its type here, if the general one says it in another way
        here = [written n ++ " :: " ++ shown t | Just t <- [fdType f], isJust (M.lookup i (ckVars everyone)) || M.member i (ckCons everyone), (written n ++ " :: " ++ shown t) `notElem` code]
     in if null code && null here then maybe ([], []) (\(c, d) -> ([c], [d | not (null d)])) (lookup i basic) else
        (code ++ (if null here || null code then here else "" : "-- here" : here), doc ++ [l | m /= modName (lkModule lk), l <- [""  | not (null doc)] ++ ["*" ++ m ++ "*"]])
  Field x owner ->
    let of' = [t | (t, _) <- recordsWith lk x, maybe True (== t) owner]
     in (case fdType f of
           Just t -> ["." ++ x ++ " :: " ++ shown t]
           Nothing -> nub ["." ++ x ++ " :: " ++ pretty t | r <- map snd (filter ((`elem` of') . fst) (recordsWith lk x)), Just (_, t, _) <- [M.lookup x (recFields r)]]
        , ["A field of " ++ intercalate ", " (map unqual of') ++ "." | not (null of')])
  OfModule m -> case [src | (n, _, src, _) <- lkUnits lk, n == m] of
    src : _ -> (["module " ++ m], header src)
    [] -> ([], [])
  where
    everyone = allOf lk
    units = map whole (lkUnits lk)
    -- all that the module itself defines, and not only what it exports
    whole :: Unit -> Unit
    whole u@(n, p, s, i)
      | n == modName (lkModule lk) = (n, p, s, i {ifRenamed = (ifRenamed i) {rnExports = M.insert n (tableOf (lkModule lk)) (rnExports (ifRenamed i))}})
      | otherwise = u

-- | What no source declares: its code, and what is said of it.
basic :: [(Name, (String, String))]
basic = [(c, ("data Bool = False | True", "")) | c <- ["Bool", "False", "True"]] ++ map (\(t, d) -> (t, ("type " ++ t, d)))
  [ ("Int", "An integer of 64 bits. An `Integer` has no limit."), ("Integer", "An integer with no limit.")
  , ("Double", "A number with decimals, of 64 bits."), ("Float", "A number with decimals, of 32 bits."), ("Char", "A character of Unicode.")
  , ("String", "A text. It is not a list: see `Data.String`.")
  , ("IO", "What does something in the world when it runs, and gives a value: an `IO Int` gives an `Int`.") ]

-- | A type as it would be written: one that was worked out has variables of
-- the compiler's, as t1_1, which get the letters that are left.
shown :: Type -> String
shown t0 = pretty (nameMetas [t] t)
  where
    t = rename t0
    vars = nub (variables t0)
    names = M.fromList (zip (filter workedOut vars) (filter (`notElem` vars) (map pure ['a' .. 'z'])))
    variables = \case
      TVar v -> [v]
      TCon _ ts -> concatMap variables ts
      TFun a b -> variables a ++ variables b
      TApp a b -> variables a ++ variables b
      TMeta _ -> []
    rename = \case
      TVar v -> TVar (M.findWithDefault v v names)
      TCon c ts -> TCon c (map rename ts)
      TFun a b -> TFun (rename a) (rename b)
      TApp a b -> TApp (rename a) (rename b)
      TMeta n -> TMeta n

-- | A type variable that no one wrote.
workedOut :: Name -> Bool
workedOut = elem '_'

written :: Name -> String
written n = if all (`elem` ("!#$%&*+./<=>?@\\^|-~:" :: String)) n then "(" ++ n ++ ")" else n

-- | Where a name is defined: the module, or Nothing for the one looked at,
-- and the place in its source.
definitionIn :: Looked -> Target -> Maybe (Maybe Name, (Int, Int))
definitionIn lk = \case
  Local _ b -> (,) Nothing <$> b
  Global i -> let (m, n) = homeOf lk i in inModule m n
  Field x owner -> listToMaybe (mapMaybe (\(t, _) -> if maybe True (== t) owner then inModule (fst (homeOf lk t)) x else Nothing) (recordsWith lk x))
  OfModule m | m `elem` [n | (n, _, _, _) <- lkUnits lk] -> Just (Just m, (1, 1))
             | otherwise -> Nothing
  where
    inModule m n
      | m == modName (lkModule lk) = (,) Nothing <$> placeOf (lkSource lk) n
      | otherwise = listToMaybe [(Just m, p) | (m', _, src, _) <- lkUnits lk, m' == m, Just p <- [placeOf src n]]

-- | Where a module defines a name: its signature, its definition, or the
-- type or class that has it.
placeOf :: String -> Name -> Maybe (Int, Int)
placeOf src n = listToMaybe (mapMaybe own ds ++ mapMaybe inside ds)
  where
    ds = declarations src
    is t = tokVal t `elem` [TVarId n, TConId n, TVarSym n, TConSym n]
    place t = (tokLine t, tokCol t)
    own ts = if n `elem` snd (declared (map tokVal ts)) then place <$> listToMaybe (filter is ts) else Nothing
    -- a constructor comes after = or |, or starts a line; a method and a
    -- field have their type after them, or another name
    inside ts
      | fst (declared (map tokVal ts)) `elem` [KType, KClass] = listToMaybe
          [ place t | (before, t, after) <- zip3 (Token 0 0 TEnd : ts) ts (map Just (drop 1 ts) ++ [Nothing]), is t
          , tokVal before `elem` [TKey "=", TKey "|"] || tokLine before < tokLine t || maybe False ((`elem` [TKey "::", TSpecial ",", TSpecial ")"]) . tokVal) after ]
      | otherwise = Nothing

-- | The variables of definitions: where each is used, and where that one is
-- bound.
localUses :: Module -> [Token] -> [((Int, Int), (Int, Int))]
localUses m toks = concatMap (decl M.empty) (modDecls m)
  where
    places = M.fromListWith S.union [(x, S.singleton (tokLine t, tokCol t)) | t <- toks, x <- case tokVal t of { TVarId x -> [x]; TVarSym x -> [x]; _ -> [] }]
    place (_, l, c) = (l, c)
    nowhere = (0, 0)
    -- the last time that it is written before something: a definition and a
    -- bind do not say where their name is
    before x end = M.lookup x places >>= S.lookupLT (place end)

    decl sc = \case
      -- its clauses after the first have its name too, and so does its signature
      DBind x cs -> concat [use sc x at | c <- drop 1 cs, Just end <- [firstLoc c], Just at <- [before x end]] ++ concatMap (clause sc) cs
      DSig l xs _ _ -> concat [use sc x at | x <- xs, Just at <- [M.lookup x places >>= S.lookupGE (place l)]]
      DInstance _ _ _ _ body -> concatMap (decl sc) body
      DClass _ _ _ _ body -> concatMap (decl sc) body
      _ -> []
    clause sc (Clause ps r) = rhs (with sc (concatMap (binds nowhere) ps)) r
    rhs sc (Rhs alts ws) = let sc' = locals sc ws in concatMap (decl sc') ws ++ concat [concatMap (expr sc' nowhere) (maybe [] pure g ++ [e]) | (g, e) <- alts]
    with = foldr (\(x, l) -> M.insert x l)
    locals sc ds = with sc [(x, b) | DBind x cs <- ds, Just b <- [boundAt x cs]]
    boundAt x = \case
      -- (x, y) = e, which the parser writes with a case for each
      [Clause [] (Rhs [(_, ECase _ [Alt p (Rhs [(_, EVar v)] [])])] [])] | v == x, Just b <- lookup x (binds nowhere p) -> Just b
      cs -> firstLoc cs >>= before x

    binds l = \case
      PVar x -> [(x, l)]
      PAs x p -> (x, l) : binds l p
      PCon _ ps -> concatMap (binds l) ps
      PRec _ fs -> concatMap (binds l . snd) fs
      POr ps -> concatMap (binds l) ps
      PSig p _ -> binds l p
      PLoc l' p -> binds (place l') p
      _ -> []

    expr sc l = \case
      EVar x -> use sc x l
      EApp f a -> expr sc l f ++ expr sc l a
      ELam ps b -> expr (with sc (concatMap (binds l) ps)) l b
      ELamCases cs -> concatMap (clause sc) cs
      ELet ds b -> let sc' = locals sc ds in concatMap (decl sc') ds ++ expr sc' l b
      EIf a b c -> concatMap (expr sc l) [a, b, c]
      ECase s alts -> expr sc l s ++ concat [rhs (with sc (binds l p)) r | Alt p r <- alts]
      EDo ss -> stmts sc l ss
      EAnn x _ -> expr sc l x
      ETypeApp f _ _ -> expr sc l f
      EField x _ _ -> expr sc l x
      ERecCon _ fs -> concatMap (expr sc l . snd) fs
      ERecUpd x fs _ -> expr sc l x ++ concatMap (expr sc l . snd) fs
      ELoc l' x -> expr sc (place l') x
      EOpSeq x rest -> expr sc l x ++ concat [use sc op (place at) ++ expr sc l y | ((op, at), y) <- rest]
      _ -> []
    use sc x l = [(l, b) | Just b <- [M.lookup x sc], b /= nowhere]
    stmts sc l = \case
      SBind x e : rest -> expr sc l e ++ stmts (with sc [(x, b) | Just end <- [firstLoc e], Just b <- [before x end]]) l rest
      SBindPat p e : rest -> expr sc l e ++ stmts (with sc (binds l p)) l rest
      SLet ds : rest -> let sc' = locals sc ds in concatMap (decl sc') ds ++ stmts sc' l rest
      SExpr e : rest -> expr sc l e ++ stmts sc l rest
      [] -> []

-- Completion ------------------------------------------------------------------------

-- | Something that can be written: its text, what it is, its type, and how
-- soon to offer it.
data Item = Item {itText :: String, itKind :: ItemKind, itType :: String, itRank :: Int}

data ItemKind = AVariable | AFunction | AConstructor | AType | AClass | AField | AModule | AKeyword
  deriving (Eq, Show)

-- | The name that an editor puts where something is being written, to ask
-- what fits there: a hole (see 'Hago.Typecheck').
holeName :: Name
holeName = "_hago'here"

-- | What can be written where a word that starts so is, qualified or not:
-- first what has the type that the hole there has, then what gives it.
completions :: Looked -> String -> [Item]
completions lk word = sortOn (\i -> (itRank i, length (itText i), itText i)) (nubOn itText (locals ++ values ++ typesHere ++ modules ++ keys))
  where
    hole = listToMaybe [s | s <- lkSeen lk, snName s == holeName]
    everyone = allOf lk
    (qualifier, start) = splitWord word
    (vals, types) = lkSpelled lk
    starts n = map toLower start `isPrefixOf` map toLower n
    -- the names in scope with that qualifier, without it
    named m = [(n, i) | (k, i) <- M.toList m, (q, n) <- [splitQual k], q == qualifier, starts n, writable n]
    writable n = all (`notElem` "%# ") n && not ("_" `isPrefixOf` n)
    unqualified = not (isJust qualifier)
    locals = [Item x (kindOf t) (shown t) (rank t) | unqualified, Just s <- [hole], (x, Forall _ _ t) <- snLocals s, starts x]
    values = [Item n kind ty (rank t + near i + (if any isAlphaNum (take 1 n) then 0 else 4)) | (n, i) <- named vals, not (helper i n), Just (kind, ty, t) <- [valueOf i], any isAlphaNum (take 1 n) || not (null start) || not unqualified]
    valueOf i = case (M.lookup i (ckCons everyone), M.lookup i (ckVars everyone)) of
      (Just ci, _) -> let t = foldr (TFun . snd) (TCon (ciType ci) (map TVar (ciParams ci))) (ciFields ci) in Just (AConstructor, pretty t, t)
      (_, Just sc@(Forall _ _ t)) -> Just (kindOf t, prettyScheme (ckClasses everyone) sc, t)
      _ -> Nothing
    typesHere = [Item n (if M.member i (ckClasses everyone) then AClass else AType) "" (5 + near i) | any isUpper (take 1 start) || not unqualified, (n, i) <- named types]
    modules = [Item a AModule "" 5 | unqualified, any isUpper (take 1 start), i <- modImports (lkModule lk), a <- [fromMaybe (impModule i) (impAs i)], starts a]
    keys = [Item k AKeyword "" 6 | unqualified, not (null start), k <- keywords, starts k, k /= "_"]
    kindOf = \case { TFun _ _ -> AFunction; _ -> AVariable }
    -- the program's before the library's
    near i = if fst (homeOf lk i) `S.member` library then 2 else 1
    library = libraryOf lk
    helper i n = fst (homeOf lk i) == "Prelude" && ("prim" `isPrefixOf` n || preludeHelper n)
    rank t = case snType <$> hole of
      Just want | known want -> if want `is` t then 0 else if any (want `is`) (drop 1 (results t)) then 3 else 6
      _ -> 3
    known = \case { TMeta _ -> False; TVar v -> not (workedOut v); _ -> True }
    results t = t : case t of { TFun _ r -> results r; _ -> [] }
    -- one that gives anything is not for this
    is want t = case t of { TVar _ -> False; TMeta _ -> False; _ -> could want t }

-- | Whether a type could be another, by their constructors: what is not
-- known in either could be anything.
could :: Type -> Type -> Bool
could a b = case (a, b) of
  (TCon "Lazy" [x], _) -> could x b
  (_, TCon "Lazy" [y]) -> could a y
  (TMeta _, _) -> True
  (_, TMeta _) -> True
  (_, TVar _) -> True
  -- of a definition without a signature, whose uses may say more
  (TVar v, _) -> workedOut v
  (TCon c xs, TCon d ys) -> c == d && length xs == length ys && and (zipWith could xs ys)
  (TFun p r, TFun q s) -> could p q && could r s
  (TApp _ x, TCon _ ys) -> maybe False (could x) (listToMaybe (reverse ys))
  (TCon _ xs, TApp _ y) -> maybe False (`could` y) (listToMaybe (reverse xs))
  (TApp _ x, TApp _ y) -> could x y
  _ -> False

-- | The fields of what ends right before a dot, at a place of the text that
-- was looked at, or, if its type is not known, every one of the program's.
fieldsAt :: Looked -> (Int, Int) -> String -> [Item]
fieldsAt lk place start = sortOn itText
  [Item l AField (pretty (substituted r args t)) 0 | (r, args) <- records, (l, (_, t, _)) <- M.toList (recFields r), start `isPrefixOf` l]
  where
    everyone = ckRecords (allOf lk)
    records = case [snType s | s <- lkSeen lk, let (_, l, c) = snLoc s, (l, c) == place] of
      TCon c args : _ -> [(r, args) | Just r <- [M.lookup c everyone]]
      TFun _ _ : _ -> []
      _ -> [(r, []) | (c, r) <- M.toList everyone, fst (homeOf lk c) `S.notMember` libraryOf lk]
    substituted r args = subst (M.fromList (zip (recParams r) args))
    subst s = \case
      TVar v -> M.findWithDefault (TVar v) v s
      TCon c ts -> TCon c (map (subst s) ts)
      TFun a b -> TFun (subst s a) (subst s b)
      TApp f x -> TApp (subst s f) (subst s x)
      t -> t

-- | What a module that is imported exports, for the list of its import.
exportsOfModule :: Looked -> Name -> String -> [Item]
exportsOfModule lk m start = sortOn itText
  ([Item n (if M.member i (ckClasses everyone) then AClass else AType) "" 0 | (n, i) <- names tTypes]
    ++ [Item (written n) (case t of { TFun _ _ -> AFunction; _ -> AVariable }) (prettyScheme (ckClasses everyone) sc) 0 | (n, i) <- names tVals, M.notMember i (ckCons everyone), Just sc@(Forall _ _ t) <- [M.lookup i (ckVars everyone)]])
  where
    everyone = allOf lk
    names part = [x | (m', _, _, i) <- lkUnits lk, m' == m, Just t <- [M.lookup m (rnExports (ifRenamed i))], x@(n, _) <- M.toList (part t), map toLower start `isPrefixOf` map toLower n, '%' `notElem` n]

-- | The modules that an import can name: the library's, with others given.
moduleNames :: [Name] -> String -> [Item]
moduleNames ms start = [Item m AModule "" 0 | m <- nub ms, map toLower start `isPrefixOf` map toLower m]

-- | The qualifier of a word that is being written, and what follows it.
splitWord :: String -> (Maybe Name, String)
splitWord w = case break (== '.') (reverse w) of
  (end, '.' : rest) | any isUpper (take 1 w) -> (Just (reverse rest), reverse end)
  _ -> (Nothing, w)

nubOn :: Ord b => (a -> b) -> [a] -> [a]
nubOn f = go S.empty
  where
    go seen = \case
      x : xs | S.member (f x) seen -> go seen xs
             | otherwise -> x : go (S.insert (f x) seen) xs
      [] -> []

-- Changes ---------------------------------------------------------------------------

-- | The definitions at the top without a signature, each with its line and
-- the signature it would have.
unsigned :: Looked -> [(Name, Int, String)]
unsigned lk = [ (n, l, written n ++ " :: " ++ prettyScheme (ckClasses everyone) sc)
              | (m, _, _, iface) <- lkUnits lk, m == modName (lkModule lk)
              , i <- S.toList (ckUnsigned (ifChecked iface)), fst (homeOf lk i) == m, S.notMember i (ckBroken (ifChecked iface))
              , Just sc <- [M.lookup i (ckVars (ifChecked iface))]
              , let n = snd (homeOf lk i), Just (l, _) <- [placeOf (lkSource lk) n] ]
  where everyone = allOf lk

-- | The lines of a text with a name of a module imported: added to the list
-- of an import that there is, or in one of its own after the others. The line
-- to change, from 1, whether what is there goes away, and what goes in it.
importing :: String -> Name -> Name -> (Int, Bool, String)
importing src m name = case [(i, l) | (i, l) <- zip [1 ..] ls, Just rest <- [stripPrefix "import " l], words (map spaced rest) `startsWith` [m], "(" `isPrefixOf` dropWhile isSpace (drop (length m) (dropWhile isSpace rest)), ")" == take 1 (reverse (trimmed l))] of
  (i, l) : _ -> (i, True, dropWhileEnd isSpace (take (length (trimmed l) - 1) l) ++ (if "(" == take 1 (reverse (trimmed (take (length (trimmed l) - 1) l))) then "" else ", ") ++ written name ++ ")")
  [] -> (after + 1, False, "import " ++ m ++ " (" ++ written name ++ ")")
  where
    ls = lines src
    trimmed = dropWhileEnd isSpace
    spaced c = if c == '(' then ' ' else c
    startsWith ws xs = take (length xs) ws == xs
    -- after the last import, or after the header of the module
    after = case [tokLine (last d) | d@(t : _) <- ds, tokVal t == TKey "import"] of
      [] -> case ds of
        d@(t : _) : _ | tokVal t == TKey "module" -> tokLine (last d) + (if take 1 (drop (tokLine (last d)) ls) == [""] then 1 else 0)
        _ -> 0
      lasts -> maximum lasts
    ds = declarations src
