-- | Random calls to the library against GHC's. Each module that Haskell has
-- too is read as hago api says it, each function is called with values made
-- from its signature (literals, functions, and calls to other functions
-- that give the type wanted), and the same text is compiled by hago and by
-- GHC: each call must print the same in both, or fail in both.
--
--   hago-fuzz-lib HAGO SHIMS OUT FROM COUNT JOBS
--
-- A seed is a program of 150 calls. What a function has of its own in Hago
-- (a Maybe where Haskell fails) is in ghc/Shim, written with Haskell's own;
-- what is not compared, and why, is in 'left'.
module Main (main) where

import Control.Concurrent
import Control.Monad
import Data.Char
import Data.List
import qualified Data.Map as M
import Data.Maybe
import Gen
import System.Directory (createDirectoryIfMissing, makeAbsolute, removePathForcibly)
import System.Environment
import System.Exit
import System.FilePath
import System.IO
import System.Process
import Text.Read (readMaybe)
import Types hiding (showTy)

-- The library --------------------------------------------------------------------------

data Fn = Fn {fnModule :: String, fnName :: String, fnCtx :: [(String, String)], fnTy :: Ty}

-- | Each module, and the name it is imported with. The Prelude's are not
-- qualified.
modules :: [(String, String)]
modules =
  [ ("Prelude", ""), ("Data.List", "L"), ("Data.Char", "C"), ("Data.Maybe", "Y"), ("Data.Either", "E"), ("Data.Bits", "B")
  , ("Numeric", "N"), ("Data.Map", "Map"), ("Data.Set", "Set"), ("Data.IntMap", "IM"), ("Data.Sequence", "Seq")
  , ("Data.String", "S"), ("Data.Ratio", "R"), ("Data.Ord", "O"), ("Data.Function", "F"), ("Data.Foldable", "Fo")
  , ("Data.Traversable", "Tr"), ("Control.Monad", "Mo"), ("Control.Applicative", "Ap"), ("Data.Functor", "Fu"), ("Data.Tuple", "Tu")
  , ("Data.Ix", "Ix"), ("Data.Complex", "Co"), ("Data.Array", "Ar"), ("System.FilePath", "FP"), ("Text.Read", "Re"), ("Data.ByteString", "BS") ]

-- | What is not compared.
left :: [(String, [String])]
left =
  [ ("has no end", words "repeat cycle iterate until unfoldr fix forever tailRecM enumFrom enumFromThen")
  , ("fails always, or is input and output", words "undefined error interact getLine getContents putStr putStrLn print putChar getChar readLn readFile writeFile appendFile hGet hGetSome hGetLine hGetContents hPut hPutStr")
  , ("is only Hago's", words "|> ?? note append listFoldr listFoldl expectToken readParens readApply readArg readsPrec readWhole wholeOf floorExactly fromDouble fromBigInteger toInt fitsInt toDouble rightToMaybe pack unpack genArray fromInteger mapReduce")
  , ("shows itself in another way", words "Sum Product All Any getSum getProduct getAll getAny ZipList getZipList First Last Min Max getFirst getLast getMin getMax Down show shows showsPrec")
  , ("has Maybe a, of a class with other methods", words "toEnum succ pred")
  , ("takes a function that reads", words "readSigned readInt showSigned showIntAtBase")
  , ("says why in its own words", ["readEither"]) ]

-- | They fail for some values, or build something as large as a number says:
-- only called from outside, with literals that are small.
partial :: [String]
partial = words $
  "div mod quot rem divMod quotRem ^ ^^ ! // array listArray accumArray accum ixmap index chr replicate "
    ++ "shiftL shiftR shift .<<. .>>. bit setBit clearBit complementBit rotate rotateL rotateR testBit "
    ++ "permutations subsequences powerSet replicateM replicateM_ justifyLeft justifyRight enumFromTo "
    ++ "enumFromThenTo range rangeSize % recip / toRational showHex showOct showBin showInt "
    ++ "fromDistinctAscList fromAscList fromDescList fromAscListWith mapKeysMonotonic mapMonotonic "
    ++ "decodeUtf8Lenient traverse for traverseWithKey traverseWithIndex mapM forM sequenceA sequence mapM_ "
    ++ "forM_ traverse_ for_ sequence_ sequenceA_ foldM foldM_ filterM zipWithM zipWithM_"

-- | Go's and C's differ in the last digit.
inexact :: [String]
inexact = words "sqrt exp log sin cos tan asin acos atan sinh cosh tanh asinh acosh atanh atan2 ** logBase mkPolar cis polar magnitude phase pi"

-- | Those that take what is in order already, or keeps it: called with that.
ordered :: [String]
ordered = words "fromDistinctAscList fromAscList fromDescList fromAscListWith mapKeysMonotonic mapMonotonic takeWhileAntitone dropWhileAntitone spanAntitone"

readApi :: FilePath -> IO [Fn]
readApi hago = do
  texts <- forM modules $ \(m, _) -> (,) m <$> readProcess hago ["api", m] ""
  let own = concat [signatures m (lines t) | (m, t) <- texts]
      -- Data.IntMap is Data.Map's at Int
      shared = maybe [] (concatMap names . filter ("-- from Data.Map:" `isPrefixOf`) . lines) (lookup "Data.IntMap" texts)
      names l = [filter (`notElem` "()") (filter (/= ',') w) | w <- drop 3 (words l)]
      int' = [ f {fnModule = "Data.IntMap", fnCtx = [c | c@(_, v) <- fnCtx f, v `notElem` ["k", "j"]], fnTy = t}
             | f <- own, fnModule f == "Data.Map", fnName f `elem` shared, let t = intMap (fnTy f), not (mentions "Set" t) ]
  pure [f | f <- own ++ int', fnName f `notElem` (concatMap snd left ++ ordered)
    , (fnModule f, fnName f) `notElem` [("Data.IntMap", "lookupIndex"), ("Data.IntMap", "valid")]]
  where
    intMap t = case t of
      T "Map" [_, v] -> T "IntMap" [intMap v]
      T c ts -> T c (map intMap ts)
      a :-> b -> intMap a :-> intMap b
      V v | v `elem` ["k", "j"] -> int
      A f x -> A f (intMap x)
      _ -> t

mentions :: String -> Ty -> Bool
mentions c t = case t of
  T d ts -> c == d || any (mentions c) ts
  a :-> b -> mentions c a || mentions c b
  A _ x -> mentions c x
  V _ -> False

signatures :: String -> [String] -> [Fn]
signatures m = go []
  where
    go _ [] = []
    go cls (l0 : rest)
      | "class " `isPrefixOf` l = go (header l) rest
      | " " `isPrefixOf` l0 = sig cls l ++ go cls rest
      | otherwise = sig [] l ++ go [] rest
      where l = uncomment l0
    uncomment s = case s of
      ' ' : ' ' : '-' : '-' : _ -> ""
      c : cs -> c : uncomment cs
      [] -> []
    header l = case words (last' (splitAtArrow l)) of
      ws | "where" `elem` ws || length ws >= 2 -> case filter (/= "where") (filter (/= "class") ws) of
        [c, v] -> [(c, v)]
        _ -> [("?", "?")]
      _ -> []
    splitAtArrow l = case breakOn' " => " l of
      (a, Just b) -> [a, b]
      (a, Nothing) -> [a]
    last' = last
    sig cls l = case breakOn' " :: " l of
      (ns, Just t) | all ok (words ns) -> case parseSig t of
        Just (ctx, ty') -> [Fn m (filter (`notElem` "(),") n) (cls ++ ctx) ty' | n <- words ns, ("?", "?") `notElem` cls]
        Nothing -> []
      _ -> []
    ok w = w `notElem` ["data", "type", "newtype", "foreign", "class", "--"]

breakOn' :: String -> String -> (String, Maybe String)
breakOn' p s
  | p `isPrefixOf` s = ("", Just (drop (length p) s))
  | c : cs <- s = let (a, b) = breakOn' p cs in (c : a, b)
  | otherwise = ("", Nothing)

parseSig :: String -> Maybe ([(String, String)], Ty)
parseSig s = case breakOn' " => " s of
  (c, Just t) -> (,) <$> context c <*> whole t
  (_, Nothing) -> (,) [] <$> whole s
  where
    context c = forM (splitCommas (filter (`notElem` "()") c)) $ \w -> case words w of
      [k, v] -> Just (k, v)
      _ -> Nothing
    splitCommas c = case break (== ',') c of
      (a, _ : b) -> a : splitCommas b
      (a, []) -> [a]
    whole t = case arrow (tokens t) of
      Just (r, []) -> Just r
      _ -> Nothing
    tokens t = case t of
      [] -> []
      c : cs
        | isSpace c -> tokens cs
        | c `elem` "()[]," -> [c] : tokens cs
        | "->" `isPrefixOf` t -> "->" : tokens (drop 2 t)
        | isAlpha c -> let (a, b) = span (\x -> isAlphaNum x || x `elem` "_'.") t in a : tokens b
        | otherwise -> [c] : tokens cs
    arrow ts = do
      (a, r) <- applied ts
      case r of
        "->" : r' -> do { (b, r'') <- arrow r'; pure (a :-> b, r'') }
        _ -> pure (a, r)
    applied ts = case ts of
      "Lazy" : r -> atom r
      w : r | isUpper (head' w) -> let (as, r') = atoms r in Just (T w as, r')
            | isLower (head' w) -> case atoms r of
                ([], r') -> Just (V w, r')
                ([x], r') -> Just (A w x, r')
                _ -> Nothing
      _ -> atom ts
    head' = fromMaybe ' ' . listToMaybe
    atoms ts = case atom ts of
      Just (a, r) -> let (as, r') = atoms r in (a : as, r')
      Nothing -> ([], ts)
    atom ts = case ts of
      "(" : ")" : r -> Just (T "()" [], r)
      "(" : r -> do
        (as, r') <- commas ")" r
        pure (case as of { [a] -> a; _ -> T ("(" ++ map (const ',') (drop 1 as) ++ ")") as }, r')
      "[" : r -> do { (as, r') <- commas "]" r; case as of { [a] -> Just (list a, r'); _ -> Nothing } }
      w : r | isUpper (head' w) -> Just (T w [], r)
            | isLower (head' w) -> Just (V w, r)
      _ -> Nothing
    commas end ts = do
      (a, r) <- arrow ts
      case r of
        "," : r' -> do { (as, r'') <- commas end r'; pure (a : as, r'') }
        e : r' | e == end -> pure ([a], r')
        _ -> Nothing

showTy :: Ty -> String
showTy t = case t of
  T "[]" [x] -> "[" ++ showTy x ++ "]"
  T c@('(' : ',' : _) ts | length ts == length c - 1 -> "(" ++ intercalate ", " (map showTy ts) ++ ")"
  T c [] -> c
  T c ts -> "(" ++ unwords (c : map showTy ts) ++ ")"
  a :-> b -> "(" ++ showTy a ++ " -> " ++ showTy b ++ ")"
  V v -> v
  A f x -> "(" ++ f ++ " " ++ showTy x ++ ")"

-- Types to call them at ----------------------------------------------------------------

t0 :: String -> Ty
t0 c = T c []

ints, fractions :: [Ty]
ints = map t0 (words "Int Int Integer Int8 Int16 Int32 Word8 Word16 Word32 Word64")
fractions = map t0 ["Double", "Double", "Float"]

plain :: [Ty]
plain = [int, int, int, str, str, bool, t0 "Integer", may int, pair int str, t0 "Double", list int, t0 "Ordering", T "Either" [str, int], t0 "()"]

-- | The types of a class, or none if it is not one to try.
typesOf :: String -> [Ty]
typesOf c = case c of
  _ | c `elem` ["Eq", "Ord", "Show"] -> plain
    | c `elem` ["Num", "Real"] -> ints ++ fractions
    | c == "Integral" -> ints
    | c `elem` ["Fractional", "Floating", "RealFloat"] -> fractions
    | c == "RealFrac" -> fractions
    | c == "Bits" -> ints
    | c == "FiniteBits" -> delete (t0 "Integer") ints
    | c == "Ix" -> [int, int, pair int int, char, t0 "Integer", bool]
    | c == "Bounded" -> [int, char, bool, t0 "Int8", t0 "Word16", t0 "Ordering"]
    | c == "Enum" -> [int, char, bool, t0 "Integer", t0 "Word8", t0 "Ordering"]
    | c == "Read" -> [int, t0 "Double", bool, list int, may int, pair int int, str, t0 "Integer", t0 "Int8"]
    | c `elem` ["Semigroup", "Monoid"] -> [str, str, list int, t0 "Ordering", T "Map" [int, int], t0 "()"]
    | c `elem` ["Functor", "Traversable"] -> [t0 "[]", t0 "[]", t0 "Maybe", T "Map" [int], t0 "Seq", T "Either" [str]]
    | c == "Foldable" -> [t0 "[]", t0 "[]", t0 "Maybe", T "Map" [int], t0 "Seq", t0 "Set"]
    | c `elem` ["Applicative", "Monad"] -> [t0 "[]", t0 "Maybe", T "Either" [str]]
    | c `elem` ["Alternative", "MonadPlus", "MonadFail"] -> [t0 "[]", t0 "Maybe"]
    | otherwise -> []

-- | Types for the variables that nothing has fixed, all of whose classes
-- have them.
instantiate :: Fn -> Sub -> G Sub
instantiate f s0 = do
  s <- foldM one s0 (nub (tvs (fnTy f)))
  unless (and [maybe False (`elem` typesOf' c) (M.lookup v s) | (c, v) <- fnCtx f]) none
  -- an Either that they leave out is an error of Hago's
  when (fnName f `elem` droppers && or [True | (v, T "Either" _) <- M.toList s, length (filter (== v) (every (fnTy f))) == 1]) none
  -- Hago's Either has no Traversable; a Set is not a Functor
  pure s
  where
    one s v
      | M.member v s = pure s
      | otherwise = do
          let cs = [c | (c, w) <- fnCtx f, w == v]
              pools = map typesOf cs
          t <- pick (case pools of { [] -> if higher v then [] else plain; p : ps -> filter (\x -> all (x `elem`) ps) p })
          pure (M.insert v t s)
    droppers = words ">> *> <* mapM_ forM_ traverse_ for_ sequence_ sequenceA_ zipWithM_ replicateM_"
    every t = case t of
      V v -> [v]
      A g x -> g : every x
      T _ ts -> concatMap every ts
      a :-> b -> every a ++ every b
    higher v = v `elem` applied' (fnTy f)
    applied' t = case t of
      A g x -> g : applied' x
      T _ ts -> concatMap applied' ts
      a :-> b -> applied' a ++ applied' b
      V _ -> []
    typesOf' c
      | c `elem` ["Eq", "Ord", "Show"] = plain ++ ints ++ fractions ++ [char, list str, pair int int, list (pair int str), T "Seq" [int], T "Set" [int], T "Map" [int, int]]
      | c == "Traversable" = filter (/= T "Either" [str]) (typesOf c)
      | otherwise = typesOf c

-- Expressions --------------------------------------------------------------------------

type Vars = [(String, Ty)]

-- | A call: the function, its arguments, and its type written. Some names
-- are called only from outside ('partial').
callOf :: [Fn] -> Vars -> Int -> Bool -> Fn -> Sub -> G (Ty, String)
callOf fns vars n outside f s0 = do
  s <- instantiate f s0
  let (as, r) = args (apply s (fnTy f))
      small = fnName f `elem` partial
      scalar = outside && not small && all (`elem` (ints ++ fractions ++ [bool, char])) as
  when (any tooLarge (r : as)) none
  xs <- if fnName f `elem` ["read", "readMaybe"] then (: []) <$> readable
        else mapM (\a -> if scalar then extreme a else value fns vars (if small then 0 else n - 1) a) as
  -- one that never moves has no end
  when (fnName f == "enumFromThenTo" && take 1 xs == take 1 (drop 1 xs)) none
  pure (r, "(" ++ unwords (name : xs) ++ " :: " ++ showTy r ++ ")")
  where
    alias = fromMaybe "" (lookup (fnModule f) modules)
    qualified = (if null alias then "" else alias ++ ".") ++ fnName f
    name = if isAlpha (fromMaybe 'a' (listToMaybe (fnName f))) then qualified else "(" ++ qualified ++ ")"
    tooLarge t = depthOf t > (5 :: Int)
    depthOf t = case t of
      T _ ts -> 1 + maximum (0 : map depthOf ts)
      a :-> b -> max (1 + depthOf a) (depthOf b)
      _ -> 1

readable :: G String
readable = show <$> pick
  [ "", "1", "12", " 12 ", "-3", "- 3", "(4)", "((-4))", "0x1F", "0o17", "0b11", "1e3", "1.5", "-2.5e-3", ".5", "1.", "1.0", "True", "False", " True", "true"
  , "[1,2,3]", "[ 1 , 2 ]", "[1,]", "Just 3", "Just (-3)", "Nothing", "(Just 3)", "(1,2)", "( 1 , -2 )", "\"a\"", "\"a\\nb\"", "\"\\241\"", "\"a"
  , "NaN", "Infinity", "-Infinity", "1 2", "12a", "1_000", "+5", "\t7\n", "'a'", "\"\\SOH\\&1\"", "1e400", "1e-2", "0.1e1", "00012" ]

-- | A value of a type: a variable, a call or a literal.
value :: [Fn] -> Vars -> Int -> Ty -> G String
value fns vars n t = case t of
  -- an order, which sorting asks its comparison to be
  a :-> (b :-> T "Ordering" []) | a == b ->
    pick ["compare", "(\\x y -> compare y x)", "(\\_ _ -> EQ)"]
  _ :-> _ -> do
    let (as, r) = args t
        names = ["v" ++ show (length vars + i) | i <- [0 .. length as - 1]]
    b <- value fns (zip names as ++ vars) (min 2 (n - 1)) r
    pure ("(\\" ++ unwords names ++ " -> " ++ b ++ ")")
  _ -> do
    k <- upTo 100
    let here = [x | (x, u) <- vars, u == t]
        call = do
          fs <- shuffle [(f, s) | f <- fns, fnName f `notElem` partial, let (as, r) = args (fnTy f), not (null as), not (isVar r), Just s <- [match r t M.empty]]
          foldr (orElse . (\(f, s) -> snd <$> callOf fns vars n False f s)) none (take 4 fs)
        isVar r = case r of { V _ -> True; _ -> False }
    if not (null here) && k < 60 then pick here
    else if n > 0 && k < 85 && k >= (if t `elem` [str, int, bool] then 55 else 25) then call `orElse` literal fns vars n t
    else literal fns vars n t

literal :: [Fn] -> Vars -> Int -> Ty -> G String
literal fns vars n t = case t of
  T "Int" [] -> do
    k <- upTo 10
    if k < 5 && not (null intVars) then (\x o c -> "(" ++ x ++ o ++ show (c :: Int) ++ ")") <$> pick intVars <*> pick [" + ", " - ", " * "] <*> upTo 5
      else typed . show <$> between (-3) 9
  T c [] | c `elem` ["Integer", "Int8", "Int16", "Int32"] -> typed . show <$> between (-9) 40
         | c `elem` ["Word8", "Word16", "Word32", "Word64"] -> typed . show <$> between 0 99
         | c `elem` ["Double", "Float"] -> typed <$> pick (words "0.0 1.0 -1.5 2.5 3.25 0.1 100.0 1.0e-2 12345.678 1.0e7 0.5 -0.5 1.0e22")
         | c == "Rational" -> (\a b -> "(" ++ show a ++ " R.% " ++ show b ++ ")") <$> between (-9) 9 <*> between 1 9
  T "Bool" [] -> do
    k <- upTo 10
    if k < 7 && not (null intVars) then (\x o c -> "(" ++ x ++ o ++ show (c :: Int) ++ ")") <$> pick intVars <*> pick [" > ", " == ", " < "] <*> between (-1) 5
      else pick ["True", "False"]
  T "Char" [] -> show' <$> pick "aabZ0 9\nñßÑ漢½_\DEL,./-€\x300ªǅ"
  T "String" [] -> show'' <$> pick
    ["", "a", "b", "ab", "abc", "aXbXc", " x y ", "ñandú", "a,b,,c", "Hello World", "x\n\ny\n", "aaa", "漢字", "Straße", "/usr/lib/a.tar.gz", "a/b", "../c.txt", "12", "\t.", "/", "a//b/", ".x"]
  T "ByteString" [] -> (\xs -> "(BS.pack [" ++ intercalate ", " (map show xs) ++ "])") <$> (upTo 6 >>= \k -> replicateM k (pick [0, 1, 32, 65, 97, 98, 195, 177, 255 :: Int]))
  T "()" [] -> pure "()"
  T "Ordering" [] -> pick ["LT", "EQ", "GT"]
  T "[]" [a] -> do
    k <- upTo 6
    xs <- replicateM k (sub a)
    pure (typed ("[" ++ intercalate ", " xs ++ "]"))
  T "Maybe" [a] -> do { z <- chance 25; if z then pure (typed "Nothing") else (\x -> "(Just " ++ x ++ ")") <$> sub a }
  T "Either" [a, b] -> do { z <- chance 40; typed <$> if z then ("Left " ++) <$> sub a else ("Right " ++) <$> sub b }
  T ('(' : ',' : _) as -> (\xs -> "(" ++ intercalate ", " xs ++ ")") <$> mapM sub as
  T "Map" [k, v] -> from "Map" (pair k v)
  T "IntMap" [v] -> from "IM" (pair int v)
  T "Set" [a] -> from "Set" a
  T "Seq" [a] -> from "Seq" a
  T "Complex" [a] -> (\x y -> typed (x ++ " Co.:+ " ++ y)) <$> literal fns vars 0 a <*> literal fns vars 0 a
  T "Array" [T "Int" [], e] -> (\k xs -> typed ("Ar.listArray (0, " ++ show (k :: Int) ++ ") [" ++ intercalate ", " xs ++ "]")) <$> between (-1) 5 <*> replicateM 6 (sub e)
  _ -> none
  where
    typed x = "(" ++ x ++ " :: " ++ showTy t ++ ")"
    sub = value fns vars (n - 1)
    intVars = [x | (x, T "Int" []) <- vars]
    -- sometimes enough of them for a tree with several levels
    from m a = do
      many <- if n > 0 then chance 20 else pure False
      k <- if many then between 8 30 else upTo 7
      xs <- replicateM k (if many then literal fns vars 0 a else sub a)
      pure (typed (m ++ ".fromList [" ++ intercalate ", " xs ++ "]"))
    show' c = "'" ++ (case c of { '\n' -> "\\n"; '\DEL' -> "\\DEL"; _ -> [c] }) ++ "'"
    show'' s = "\"" ++ concatMap (\c -> case c of { '\n' -> "\\n"; '\t' -> "\\t"; _ -> [c] }) s ++ "\""

-- | A number from the edges of its type, for a function of numbers alone.
extreme :: Ty -> G String
extreme t = do
  k <- upTo 10
  case t of
    _ | k < 4 -> literal [] [] 0 t
    T c [] | c `elem` ["Double", "Float"] -> typed <$> pick (words "0.0 -0.0 1.0e308 5.0e-324 1.0e21 0.3 -2.5 0.5 1.5 2.5 9.007199254740993e15 123456.789 1.0e-5 (0/0) (1/0) (-1/0) 1.0e16 0.1")
           | c == "Integer" -> typed <$> pick (words "0 -1 9223372036854775807 9223372036854775808 -9223372036854775808 -9223372036854775809 123456789012345678901234567890 -18446744073709551616 4294967296")
           | Just (lo, hi) <- lookup c bounds -> typed . show <$> pick [lo, lo + 1, hi, hi - 1, hi `div` 2, 0, 1 :: Integer]
    _ -> literal [] [] 0 t
  where
    typed x = "(" ++ x ++ " :: " ++ showTy t ++ ")"
    bounds = [("Int", (-2 ^ p, 2 ^ p - 1)) | p <- [63 :: Int]]
      ++ [("Int" ++ show b, (-2 ^ (b - 1), 2 ^ (b - 1) - 1)) | b <- [8, 16, 32 :: Int]] ++ [("Word" ++ show b, (0, 2 ^ b - 1)) | b <- [8, 16, 32, 64 :: Int]]

-- | A call, and whether it shows bytes, which both write as numbers.
data Call = Call {callName :: String, callBytes :: Bool, callText :: String}

-- | A program's calls. Each function has the same chance, whatever its
-- module has.
calls :: [Fn] -> Int -> Int -> [Call]
calls fns n seed = go n (St (fromIntegral seed * 7919 + 13) 0 1000000)
  where
    go 0 _ = []
    go k st = case runG one st of
      (st', Just c) -> c : go (k - 1) st'
      (st', Nothing) -> go k st'
    one = do
      f <- pick fns
      d <- between 1 3
      (r, e) <- callOf fns [] d True f M.empty
      when (showsItself r || length e > 900) none
      pure (Call (fnModule f ++ "." ++ fnName f) (mentions "ByteString" r) e)
    -- a function, or IO
    showsItself r = case r of { _ :-> _ -> True; T "IO" _ -> True; _ -> mentions "ViewL" r || mentions "ViewR" r }

-- The programs -------------------------------------------------------------------------

programs :: [(Int, Call)] -> (String, String)
programs cs = (common hagoHead, common ghcHead)
  where
    common top = unlines (top ++ ["c" ++ show i ++ " = run " ++ show i ++ " (\\_ -> " ++ (if callBytes c then "renderBytes " else "render ") ++ callText c ++ ")" | (i, c) <- cs]
      ++ ["main :: IO ()", "main = do"] ++ ["  c" ++ show i | (i, _) <- cs] ++ ["  pure ()"])
    imports = concat [["import qualified " ++ m ++ " as " ++ a] | (m, a) <- modules, not (null a)]
    types = ["import Data.Map (Map)", "import Data.Set (Set)", "import Data.IntMap (IntMap)", "import Data.Sequence (Seq)", "import Data.Array (Array)", "import Data.Complex (Complex)", "import Data.Ratio (Rational)", "import Data.ByteString (ByteString)", "import Data.Int", "import Data.Word", "import Data.Char (GeneralCategory)"]
    hagoHead = ["module Main where", "import Control.Exception"] ++ imports ++ types
      ++ ["render, renderBytes :: Show a => a -> String", "render = show", "renderBytes = show", "run :: Int -> (() -> String) -> IO ()", "run i f = do", "  r <- try (evaluate (f ()))"
         , "  putStrLn (show i ++ \" \" ++ either (const \"FAILS\") id r)"]
    shims = ["Data.List", "Data.Char", "Data.String", "Data.Ratio", "Data.ByteString", "Data.Array", "Data.Sequence", "Numeric", "Text.Read"]
    ghcHead = ["module Main where", "import Prelude ()", "import Shim.Prelude", "import Shim.Run"]
      ++ ["import qualified " ++ (if m `elem` shims then "Shim." else "") ++ m ++ " as " ++ a | (m, a) <- modules, not (null a)]
      ++ [t | t <- types, not ("import Data.Ratio" `isPrefixOf` t)]

data Found = Found {foundKind :: String, foundName :: String, foundCall :: String, foundHago :: String, foundGhc :: String}

runSeed :: FilePath -> FilePath -> FilePath -> [Fn] -> Int -> IO ([Found], Int)
runSeed hago shims dir fns seed = go (12 :: Int) (zip [1 ..] (calls fns 150 seed)) []
  where
    go n cs found
      | null cs || n == 0 = pure (found, 0)
      | otherwise = do
          let (h, g) = programs cs
              hs = length (takeWhile (not . isPrefixOf "c1 " . (++ " ") . take 3) (lines h))
          writeFile (dir </> "Main.hgo") h
          writeFile (dir </> "Main.hs") g
          (c1, t1) <- sh 180 dir hago ["build", "Main.hgo", "-o", "progh"]
          (c2, t2) <- sh 300 dir "ghc" ["-O0", "-v0", "-w", "-rtsopts", "-ferror-spans", "-fdiagnostics-color=never", "-i" ++ shims, "-outputdir", dir </> "ghc", "-o", dir </> "progg", "Main.hs"]
          let at text file src = nub [i | l <- lines text, (_, Just r) <- [breakOn' (file ++ ":") l], Just k <- [readMaybe (filter isDigit (takeWhile (`notElem` ":-,") r))]
                                     , let ws = words (nth (k - 1) (lines src)), w : _ <- [ws], Just i <- [readMaybe (drop 1 w)]]
              badH = [i | c1 /= ExitSuccess, i <- at t1 "Main.hgo" h]
              badG = [i | c2 /= ExitSuccess, i <- at t2 "Main.hs" g]
              bad = nub (badH ++ badG)
              reject i = [Found "hago rejects" (callName c) (callText c) (firstLines i t1) "" | i `elem` badH, i `notElem` badG, Just c <- [lookup i cs]]
                ++ [Found "GHC rejects" (callName c) (callText c) "" (firstLines i t2) | i `elem` badG, Just c <- [lookup i cs]]
          if c1 /= ExitSuccess || c2 /= ExitSuccess
            then if null bad then pure (Found "does not compile" "" ("seed " ++ show seed) (take 1500 t1) (take 1500 t2) : found, hs)
                 else go (n - 1) [c | c <- cs, fst c `notElem` bad] (concatMap reject bad ++ found)
            else do
              (_, o1) <- sh 10 dir "prlimit" ["--as=4000000000", dir </> "progh"]
              (_, o2) <- sh 10 dir (dir </> "progg") ["+RTS", "-M1g"]
              let r1 = results o1
                  r2 = results o2
                  -- what is too long for GHC has nothing to be compared with
                  stopped = [Found "stops" (callName c) (callText c) (if M.member i r1 then "" else take 300 (last' (lines o1))) (if M.member i r2 then "" else take 300 (last' (lines o2)))
                            | (i, c) <- take 1 [c | c <- cs, M.notMember (fst c) r1 || M.notMember (fst c) r2], maybe False ((< 100000) . length) (M.lookup i r2)]
                  stoppedAt = take 1 [i | (i, _) <- cs, M.notMember i r1 || M.notMember i r2]
                  differ = [Found (if a == "FAILS" then "hago fails" else if b == "FAILS" then "GHC fails" else "differs") (callName c) (callText c) a b
                           | (i, c) <- cs, Just a <- [M.lookup i r1], Just b <- [M.lookup i r2], not (same (callText c) a b), not (own c a b)]
              if null stoppedAt then pure (differ ++ found, length cs)
                else go (n - 1) [c | c <- cs, [fst c] /= stoppedAt] (stopped ++ found)
    -- what Hago does otherwise on purpose: a number of places that is
    -- negative goes the other way, an empty separator splits nothing, and
    -- what is not a number has no whole part
    -- (and GHC without optimising takes an infinity through a Rational,
    -- and has a negative gcd of the least Int;
    -- and Go's math.Log is wrong for the smallest numbers)
    -- what no version of Unicode before Go's had is not the same to both
    own c a b = (any (`isInfixOf` callText c) ["'漢'", "'€'"] && "[Char])" `isSuffixOf` callText c) || ("5.0e-324" `isInfixOf` callText c && any (`isInfixOf` callText c) ["log", "**"]) || callName c == "Prelude.realToFrac" || (callName c == "Prelude.gcd" && b == '-' : a) || (callName c == "Prelude.lcm" && b == "FAILS") || (b == "FAILS" && callName c == "Data.Sequence.replicate") || (b == "FAILS" && ("Data.Bits." `isPrefixOf` callName c || any (`isInfixOf` callText c) ["S.count", "S.splitOn", "S.replace", "S.breakOn"]))
      || (a == "FAILS" && any (`isInfixOf` callText c) ["/0)", "1.0e308 :: Float"] && any (`isInfixOf` callText c) ["truncate", "round", "floor", "ceiling", "properFraction", "toRational"])
    nth k xs = fromMaybe "" (listToMaybe (drop k xs))
    last' = fromMaybe "" . listToMaybe . reverse
    results o = M.fromList [(i, drop 1 r) | l <- lines o, let (a, r) = break (== ' ') l, Just i <- [readMaybe a :: Maybe Int]]
    firstLines _ t = take 400 t

-- | The same text; for what Go's and C's mathematics give, nearly the same
-- numbers.
same :: String -> String -> String -> Bool
same call a b
  | a == b || normal a == normal b || ("','" `isInfixOf` a && bare a == bare b) = True
  | digits a, digits b, isJust (number a), number a == number b = True
  | any (`isInfixOf` call) [" " ++ f ++ " " | f <- inexact] || any (`isInfixOf` call) ["(" ++ q ++ f ++ " " | f <- inexact, q <- ["", "Co."]] || "(**)" `isInfixOf` call =
      let (x, y) = (pieces a, pieces b) in length x == length y && and (zipWith near x y)
  | otherwise = False
  where
    -- a Double halfway between two texts of 17 digits: GHC writes the longer
    digits s = length (filter isDigit s) >= 2 && all (`elem` "0123456789.e-") s && '.' `elem` s
    number s = readMaybe s :: Maybe Double
    pieces s = case s of
      [] -> []
      c : cs | isDigit c -> let (n, r) = span (\x -> isDigit x || x `elem` ".e-") s in Right n : pieces r
             | otherwise -> Left c : pieces cs
    near (Left x) (Left y) = x == y
    near (Right x) (Right y) = case (readMaybe x, readMaybe y) of
      (Just p, Just q) -> abs (p - q) <= 1e-5 * max 1.0e-10 (max (abs p) (abs q)) + (1e-9 :: Double)
      _ -> x == y
    near _ _ = False

bare :: String -> String
bare = filter (`notElem` "\"\\'[],")

-- | A [Char] is a list in Hago, shown as one, and a String in GHC.
normal :: String -> String
normal s = case s of
  '[' : '\'' : _ | Just (cs, rest) <- chars (drop 1 s) -> "\"" ++ cs ++ "\"" ++ normal rest
  '"' : '"' : rest -> "[]" ++ normal rest
  c : rest -> c : normal rest
  [] -> []
  where
    chars t = case t of
      '\'' : r | (c, '\'' : e : rest) <- one r, e `elem` ",]" -> if e == ']' then Just (c, rest) else (\(cs, r') -> (c ++ cs, r')) <$> chars rest
      _ -> Nothing
    one t = case t of
      '\\' : c : r -> let (a, b) = break (== '\'') r in ('\\' : c : a, b)
      '"' : r -> ("\\\"", r)
      c : r -> ([c], r)
      [] -> ([], [])

sh :: Int -> FilePath -> FilePath -> [String] -> IO (ExitCode, String)
sh secs dir cmd as = do
  let file = dir </> "log"
  h <- openFile file WriteMode
  (_, _, _, ph) <- createProcess (proc "timeout" (show secs : cmd : as)) {cwd = Just dir, std_out = UseHandle h, std_err = UseHandle h, std_in = NoStream}
  c <- waitForProcess ph
  i <- openFile file ReadMode
  hSetEncoding i =<< mkTextEncoding "UTF-8//ROUNDTRIP"
  t <- hGetContents i
  _ <- length t `seq` hClose i
  pure (c, t)

main :: IO ()
main = do
  hSetBuffering stdout LineBuffering
  [hago, shims, out, from, count, jobs] <- getArgs
  createDirectoryIfMissing True out
  fns <- readApi hago
  next <- newMVar (read from)
  found <- newMVar []
  total <- newMVar (0 :: Int)
  done <- newEmptyMVar
  let end = read from + read count :: Int
      work dir = do
        seed <- modifyMVar next (\n -> pure (n + 1, n))
        when (seed < end) $ do
          (fs, k) <- runSeed hago shims dir fns seed
          modifyMVar_ found (pure . (fs ++))
          modifyMVar_ total (pure . (+ k))
          work dir
  forM_ [1 .. read jobs :: Int] $ \j -> forkIO $ do
    let dir = out </> ("lib-job" ++ show j)
    createDirectoryIfMissing True dir
    d <- makeAbsolute dir
    work d
    removePathForcibly dir
    putMVar done ()
  replicateM_ (read jobs) (takeMVar done)
  fs <- readMVar found
  k <- readMVar total
  putStrLn (show (length fns) ++ " functions, " ++ show k ++ " calls that both compile")
  -- the shortest call of each function and kind
  let groups = M.fromListWith (++) [((foundKind f, foundName f), [f]) | f <- fs]
      real = [g | g@((kind, _), _) <- M.toList groups, kind /= "GHC rejects"]
      text ((kind, name), xs) = let f = minimumBy (\a b -> compare (length (foundCall a)) (length (foundCall b))) xs in
        unlines [kind ++ " " ++ name ++ " (" ++ show (length xs) ++ ")", "  " ++ foundCall f, "  hago: " ++ take 600 (foundHago f), "  ghc:  " ++ take 600 (foundGhc f)]
  writeFile (out </> "library.txt") (concatMap text (M.toList groups))
  putStr (concatMap text real)
  unless (null real) exitFailure
