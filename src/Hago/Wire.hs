{-# LANGUAGE LambdaCase #-}

-- | hago diff --calls: whether a client made with an old version of a
-- record of calls (Network.HTTP.Call) still works with a server of the new
-- one, as a page that someone left open while the server was replaced. The
-- old client writes what a call takes and the new server reads it, and the
-- other way round with what it gives, so each is compared by what one side
-- can write as JSON and the other can read, by the rules of Data.Json's
-- deriving, and not by whether the types are the same.
module Hago.Wire (Calls (..), Side, sideOf, callsIn, pairRecords, compareCalls, Severity (..), Line (..)) where

import Data.List (intercalate, isInfixOf)
import qualified Data.Map as M
import Data.Maybe (fromMaybe)
import Hago.Cache (Iface (..))
import Hago.Core (ConInfo (..), DataInfo (..), Type (..), everywhere, tApp)
import Hago.Derive (jsonField)
import Hago.Parser (parseModule)
import Hago.Syntax (ConDecl (..), DataDecl (..), Decl (..), Loc, Module (..), Name, SType (..), tupleArity, tupleCon, unqual)
import Hago.TcMonad (pretty)
import Hago.Typecheck (Checked (..))

-- What each version has --------------------------------------------------------------

-- | What the modules of a version say of their types: how each is written as
-- JSON and read from it.
data Side = Side
  { sdCons :: M.Map Name ConInfo
  , sdDatas :: M.Map Name DataInfo
  , sdLabels :: M.Map Name [Name]         -- ^ a constructor's fields
  , sdHow :: M.Map (Name, Name) How       -- ^ by class (ToJson or FromJson) and type
  , sdCalls :: [Name]                     -- ^ the records that derive Calls
  }

-- | Where an instance comes from: deriving, the type it wraps, or written by
-- hand, as it is written.
data How = Derived | Wrapped | ByHand String
  deriving (Eq)

-- | A record of calls: its name, and each call with what it takes and gives.
data Calls = Calls {clName :: Name, clCalls :: [(Name, (Type, Type))]}

-- | Whether a file's module has a record of calls, and the module's name.
callsIn :: FilePath -> String -> Maybe Name
callsIn file src
  | "Calls" `isInfixOf` src, Right m <- parseModule file src, not (null (callRecords m)), modName m /= "Main" = Just (modName m)
  | otherwise = Nothing

callRecords :: Module -> [Name]
callRecords m = [inModule m (ddName d) | DData d <- modDecls m, "Calls" `elem` map unqual (ddDeriving d)]

inModule :: Module -> Name -> Name
inModule m n = modName m ++ "." ++ n

-- | The types of some modules compiled with everything they import, and the
-- records of calls of the one named.
sideOf :: Name -> [(Name, FilePath, String, Iface)] -> (Side, [Calls])
sideOf name units = (side, map calls (sdCalls side))
  where
    checked = mconcat [ifChecked i | (_, _, _, i) <- units]
    modules = [m | (n, file, src, _) <- units, n /= "Prelude", Right m <- [parseModule file src]]
    side = Side
      { sdCons = ckCons checked
      , sdDatas = ckData checked
      , sdLabels = M.fromList [(inModule m k, labels) | m <- modules, DData d <- modDecls m, ConDecl k _ labels <- ddCons d]
      , sdHow = M.fromList (concatMap instances modules)
      , sdCalls = concat [callRecords m | m <- modules, modName m == name] }
    calls api = Calls api
      [ (unqual l, (a, b))
      | Just d <- [M.lookup api (sdDatas side)], [k] <- [diCons d], Just ci <- [M.lookup k (sdCons side)]
      , (l, (_, t)) <- zip (M.findWithDefault [] k (sdLabels side)) (ciFields ci), Just (a, b) <- [taken t] ]
    taken = \case
      TApp (TApp _ a) b -> Just (a, b)
      _ -> Nothing
    -- an instance of a type of another module is found by the type's name,
    -- as it is written
    instances m = concatMap (\case
      DData d -> [((unqual c, inModule m (ddName d)), Derived) | c <- ddDeriving d, json c]
      DDeriving _ _ c t | json c -> [((unqual c, n), Derived) | n <- headOf m t]
      d@(DVia _ _ c ts via) | json c, t : _ <- reverse ts -> [((unqual c, n), maybe Wrapped (const (written d)) via) | n <- headOf m t]
      d@(DInstance _ _ c [t] _) | json c -> [((unqual c, n), written d) | n <- headOf m t]
      _ -> []) (modDecls m)
    json c = unqual c `elem` ["ToJson", "FromJson"]
    headOf m = \case
      STCon n _ | M.member (inModule m n) (ckData checked) -> [inModule m n]
                | otherwise -> [k | k <- M.keys (ckData checked), unqual k == unqual n]
      _ -> []
    -- the same wherever it is in its file
    written = ByHand . show . everywhere (const ("", 0, 0) :: Loc -> Loc)

-- What a type is as JSON --------------------------------------------------------------

data Shape
  = Any                                  -- ^ Json
  | Number Range
  | Text | Character | Time | Boolean
  | Null Type                            -- ^ a Maybe: null, or the value
  | Array Type
  | Tuple [Type]
  | Dictionary Type                      -- ^ a Map with String keys
  | Object [(Name, Type)]
  | Names [Name]                         -- ^ constructors without fields, a string each
  | Tagged [(Name, [(Name, Type)])]      -- ^ several constructors, each with what is next to its "type"
  | Unknown Name                         -- ^ an instance written by hand

data Range = Whole (Maybe (Integer, Integer)) | Floating Int | AnyNumber

shapeOf :: Side -> Name -> Type -> Shape
shapeOf side cls t = case t of
  TCon "Data.Json.Json" [] -> Any
  TCon "Data.Json.Number" [] -> Number AnyNumber
  TCon "Integer" [] -> Number (Whole Nothing)
  TCon "Double" [] -> Number (Floating 64)
  TCon "Float" [] -> Number (Floating 32)
  TCon c [] | Just r <- lookup (unqual c) ranges, not (M.member (cls, c) (sdHow side)) -> Number (Whole (Just r))
  TCon "String" [] -> Text
  TCon "Char" [] -> Character
  TCon "Bool" [] -> Boolean
  TCon "Data.Time.Time" [] -> Time
  TCon "()" [] -> Tuple []
  TCon "Maybe" [a] -> Null a
  TCon "Either" [a, b] -> Tagged [("Left", [("value", a)]), ("Right", [("value", b)])]
  TCon c [a] | c `elem` ["[]", "Data.Vector.Vector", "Data.Sequence.Seq", "Data.Set.Set"] -> Array a
  TCon "Data.Map.Map" [TCon "String" [], a] -> Dictionary a
  TCon c as | Just _ <- tupleArity c -> Tuple as
  TCon c as | Just d <- M.lookup c (sdDatas side) -> case M.lookup (cls, c) (sdHow side) of
    Just Derived -> derived [(unqual k, M.findWithDefault [] k (sdLabels side), map (instantiate d as . snd) (ciFields ci)) | k <- diCons d, Just ci <- [M.lookup k (sdCons side)]]
    Just Wrapped | [k] <- diCons d, Just ci <- M.lookup k (sdCons side), [(_, a)] <- ciFields ci -> shapeOf side cls (instantiate d as a)
    _ -> Unknown c
  _ -> Unknown (pretty t)
  where
    signed n = (negate (2 ^ (n - 1 :: Int)), 2 ^ (n - 1 :: Int) - 1)
    unsigned n = (0, 2 ^ (n :: Int) - 1)
    ranges = [("Int", signed 64), ("Int8", signed 8), ("Int16", signed 16), ("Int32", signed 32), ("Int64", signed 64)
             , ("Word", unsigned 64), ("Word8", unsigned 8), ("Word16", unsigned 16), ("Word32", unsigned 32), ("Word64", unsigned 64)]
    instantiate d as = subst (M.fromList (zip (diParams d) as))
    subst s = \case
      TVar v -> M.findWithDefault (TVar v) v s
      TCon c ts -> TCon c (map (subst s) ts)
      TFun a b -> TFun (subst s a) (subst s b)
      TApp f x -> tApp (subst s f) (subst s x)
      a -> a
    -- as Hago.Derive's jsonForm
    derived = \case
      cons | all (\(_, _, ts) -> null ts) cons -> Names [k | (k, _, _) <- cons]
      [(_, [], [a])] -> shapeOf side cls a
      [(_, [], ts)] -> Tuple ts
      [(_, labels, ts)] -> Object (zip (map jsonField labels) ts)
      cons -> Tagged [(k, beside labels ts) | (k, labels, ts) <- cons]
    beside labels ts = case (labels, ts) of
      (_, []) -> []
      (_ : _, _) -> zip (map jsonField labels) ts
      (_, [a]) -> [("value", a)]
      _ -> [("value", TCon (tupleCon (length ts)) ts)]

-- | How people would say it.
describe :: Shape -> String
describe = \case
  Any -> "any JSON"
  Number (Whole r) -> case r of
    Nothing -> "a whole number of any size"
    Just (a, b) -> "a whole number from " ++ bound a ++ " to " ++ bound b
  Number (Floating n) -> "a number" ++ (if n == 32 then " that fits in a Float" else "")
  Number AnyNumber -> "a number of any size"
  Text -> "a string"
  Character -> "a string of one character"
  Time -> "a time"
  Boolean -> "a boolean"
  Null _ -> "a Maybe"
  Array _ -> "an array"
  Tuple ts -> if null ts then "nothing (an empty array)" else "an array of " ++ show (length ts)
  Dictionary _ -> "an object with any keys"
  Object fs -> "an object" ++ (if null fs then "" else " with " ++ intercalate ", " (map fst fs))
  Names _ -> "a string, the constructor's name"
  Tagged _ -> "an object with its constructor in \"type\""
  Unknown n -> unqual n
  where
    bound n
      | abs n < 100000 = show n
      | n < 0 = "-2^" ++ show (logBase2 (negate n))
      | otherwise = "2^" ++ show (logBase2 (n + 1)) ++ "-1"
    logBase2 :: Integer -> Int
    logBase2 n = length (takeWhile (< n) (iterate (* 2) 1))

-- Whether what is written can be read ---------------------------------------------------

-- | Something between what one side writes and the other reads, and where:
-- the path to it, as an error of Data.Json's says it.
data Found = Found String What

data What
  = Needs                  -- ^ the reader needs the field, which the writer does not write
  | Constructor Name       -- ^ the writer can write it, and the reader does not know it
  | CanBeNull
  | Other Shape Shape      -- ^ written as one, and read as another
  | Hand Name              -- ^ an instance by hand that is another now, or that only one has
  | Ignored                -- ^ the field is written, and not read
  | Optional               -- ^ the field is read if it is there, and it is not written

-- | Data.Json ignores the fields it does not know, and takes as Nothing those
-- that are missing.
between :: (Side, Side) -> Type -> Type -> [Found]
between (writer, reader) = go (0 :: Int) [] ""
  where
    go depth seen path w r
      -- a recursive type is compared once, and one that grows, to a depth
      | (w, r) `elem` seen || depth > 40 = []
      | otherwise = shapes (shapeOf writer "ToJson" w) (shapeOf reader "FromJson" r)
      where
        next p = go (depth + 1) ((w, r) : seen) (path ++ p)
        here what = [Found path what]
        shapes = curry $ \case
          (_, Any) -> []
          (Unknown a, _) -> byHand a
          (_, Unknown b) -> byHand b
          (Null a, Null b) -> next "" a b
          (_, Null b) -> next "" w b
          (Null _, _) -> here CanBeNull
          (Number a, Number b) | fits a b -> []
          (Text, Text) -> []
          (Character, Character) -> []
          (Character, Text) -> []
          (Time, Time) -> []
          (Time, Text) -> []
          (Names _, Text) -> []
          (Boolean, Boolean) -> []
          (Array a, Array b) -> next "[]" a b
          (Array _, Tuple []) -> []
          (Tuple _, Tuple []) -> []
          (Tuple as, Array b) -> concat [next ("[" ++ show i ++ "]") a b | (i, a) <- zip [0 :: Int ..] as]
          (Tuple as, Tuple bs) | length as == length bs -> concat [next ("[" ++ show i ++ "]") a b | (i, a, b) <- zip3 [0 :: Int ..] as bs]
          (Dictionary a, Dictionary b) -> next "[]" a b
          (Object as, Dictionary b) -> concat [next ('.' : l) a b | (l, a) <- as]
          (Object as, Object bs) -> fields as bs
          (Names as, Names bs) -> [f | a <- as, a `notElem` bs, f <- here (Constructor a)]
          (Tagged as, Tagged bs) -> concat [maybe (here (Constructor k)) (fields fs) (lookup k bs) | (k, fs) <- as]
          (a, b) -> here (Other a b)
        -- one that is as it was can differ only in what it is made of
        byHand n = case (w, r) of
          (TCon a as, TCon b bs) | a == b, same a -> concat (zipWith (next "") as bs)
          _ -> here (Hand n)
        fields as bs =
          concat [maybe (missing l b) (\a -> next ('.' : l) a b) (lookup l as) | (l, b) <- bs]
            ++ [Found (path ++ '.' : l) Ignored | (l, _) <- as, l `notElem` map fst bs]
        missing l b = [Found (path ++ '.' : l) (case shapeOf reader "FromJson" b of Null _ -> Optional; _ -> Needs)]
    -- whether a type has the same fields, and its instances are written the
    -- same, both that writes it and that reads it
    same n = holds writer n == holds reader n && and [M.lookup (c, n) (sdHow writer) == M.lookup (c, n) (sdHow reader) | c <- ["ToJson", "FromJson"]]
    holds side n = [(unqual k, map snd (ciFields ci)) | Just d <- [M.lookup n (sdDatas side)], k <- diCons d, Just ci <- [M.lookup k (sdCons side)]]
    fits = curry $ \case
      (_, AnyNumber) -> True
      (Whole _, Whole Nothing) -> True
      (Whole (Just (a, b)), Whole (Just (c, d))) -> a >= c && b <= d
      (Whole _, Floating _) -> True
      (Floating a, Floating b) -> a <= b
      _ -> False

-- Comparing two versions ---------------------------------------------------------------

-- | What an old client does with it: stops working, is for a person to look
-- at, or goes on as before.
data Severity = Breaks | Look | Fine
  deriving (Eq, Ord, Show)

-- | Something of a call: its name, and what there is to say after it.
data Line = Line {lnSeverity :: Severity, lnCall :: Name, lnText :: String}

-- | Each record of calls, by its file and its name, with itself in the other
-- version: in the same file, or the only one left without a pair, or the only
-- one left of its name.
pairRecords :: [((FilePath, Name), a)] -> [((FilePath, Name), a)] -> [((FilePath, Name), Maybe a, Maybe a)]
pairRecords olds news =
  [(n, lookup (fromMaybe n (lookup n moved)) olds, Just v) | (n, v) <- news]
    ++ [(o, Just v, Nothing) | (o, v) <- olds, o `notElem` map fst news, o `notElem` map snd moved]
  where
    alone = [n | (n, _) <- news, n `notElem` map fst olds]
    gone = [o | (o, _) <- olds, o `notElem` map fst news]
    moved = case (alone, gone) of
      ([n], [o]) -> [(n, o)]
      _ -> [(n, o) | n <- alone, [o] <- [filter (named n) gone], [_] <- [filter (named n) alone]]
    named a b = snd a == snd b

-- | A record of calls in the old version and in the new one, if each has it.
compareCalls :: Maybe (Side, Calls) -> Maybe (Side, Calls) -> [Line]
compareCalls old new = [l | s <- [Breaks, Look, Fine], l <- ls, lnSeverity l == s]
  where
    ls = [Line Breaks n "is not answered any more" | (n, _) <- olds, n `notElem` map fst news]
      ++ concat [call n t t' | (n, t) <- olds, Just t' <- [lookup n news]]
      ++ [Line Fine n "is new" | (n, _) <- news, n `notElem` map fst olds]
    olds = maybe [] (clCalls . snd) old
    news = maybe [] (clCalls . snd) new
    call n (takes, gives) (takes', gives') = fromMaybe [] $ do
      (before, _) <- old
      (now, _) <- new
      pure (map (sent n) (between (before, now) takes takes') ++ map (given n) (between (now, before) gives' gives))
    -- what the old client sends and the new server reads
    sent n (Found p w) = case w of
      Needs -> Line Breaks n ("takes " ++ p ++ ", which is needed now, and an old client does not send it")
      Constructor k -> Line Breaks n ("does not take " ++ k ++ at p ++ " any more, and an old client can send it")
      CanBeNull -> Line Breaks n ("does not take Nothing" ++ at p ++ " any more, and an old client can send it")
      Other a b -> Line Breaks n ("takes " ++ describe b ++ at p ++ " now, and an old client sends " ++ describe a)
      Hand k -> Line Look n ("takes " ++ byHand k p)
      Ignored -> Line Fine n ("ignores " ++ p ++ " now")
      Optional -> Line Fine n ("takes " ++ p ++ " now, which can be left out")
    -- what the new server writes and the old client reads
    given n (Found p w) = case w of
      Needs -> Line Breaks n ("does not give " ++ p ++ " any more, and an old client needs it")
      Constructor k -> Line Breaks n ("can give " ++ k ++ at p ++ " now, which an old client does not know")
      CanBeNull -> Line Breaks n ("can give Nothing" ++ at p ++ " now, which an old client does not take")
      Other a b -> Line Breaks n ("gives " ++ describe a ++ at p ++ " now, and an old client takes " ++ describe b)
      Hand k -> Line Look n ("gives " ++ byHand k p)
      Ignored -> Line Fine n ("gives " ++ p ++ " now")
      Optional -> Line Fine n ("does not give " ++ p ++ " any more, and an old client can do without it")
    byHand k p = unqual k ++ at p ++ ", whose JSON is written by hand, and not as it was"
    at p = if null p then "" else " in " ++ p
