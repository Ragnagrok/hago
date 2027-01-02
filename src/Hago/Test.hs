{-# LANGUAGE LambdaCase #-}

-- | hago test: the tests of the files named as QueueTest.hgo, found by their
-- type, a Property of Test.QuickCheck or a function that ends in one, and
-- run.
--
-- The test files of a directory are compiled as one program, whose Main is
-- made here, since most of the time is Go's linker and the Prelude, the same
-- for one file as for ten. Each file then runs as a process of its own, in
-- the file's directory, as go test does. What keeps a failure in its place:
--
-- * the files that do not compile are said and left out;
-- * if the program cannot be made of the others (two with the same instance),
--   or fails before its first test (a value at the top of a module), its
--   files are split in two programs, and so on down to the one at fault;
-- * a test that ends the process (an exit, a stack that overflows, a thread
--   that fails) is seen in a file where the program writes each test it
--   starts and finishes, and the process is run again from the next one.
--
-- hago bench is the same for what Test.Bench measures: the files named as
-- QueueBench.hgo, and their values of type Benchmark ('Kind').
module Hago.Test (Kind (..), Options (..), options, runTests, isTestFile, filesUnder) where

import Control.Exception (finally)
import Control.Monad (foldM, unless)
import Data.Char (isAlphaNum, isDigit)
import Data.List (intercalate, isInfixOf, isPrefixOf, isSuffixOf, nub, partition, sort, sortOn, stripPrefix)
import qualified Data.Map as M
import Data.Maybe (fromMaybe, isJust, listToMaybe)
import qualified Data.Set as S
import GHC.Clock (getMonotonicTimeNSec)
import Hago.Cache (Iface (..), keepProgram, keptProgram)
import Hago.Core (Pred (..), Scheme (..), TopBind (..), Type (..), substTV)
import Hago.Driver (Compiled (..), GoSource (..), SearchPath (..), compileTests, moduleFile, moduleRoot, quoteSource, reportError, searchPath, testInterfaces, writeGo)
import Hago.Host (nowhere)
import Hago.GoModule (goBuild, goBuildParts, goModRoot, importsOutside, needsGoMod, tellOldGo)
import Hago.Parser (parseModule)
import Hago.Rename (Renamed (..), Table (..))
import Hago.Syntax (Import (..), Module (..), Name, showLoc, unqual)
import Hago.TcMonad (InstHead (..), pretty, prettyAtom, prettyScheme)
import Hago.Typecheck (Checked (..))
import System.Directory (copyFile, createDirectoryIfMissing, doesDirectoryExist, doesFileExist, getCurrentDirectory, getTemporaryDirectory, listDirectory, makeAbsolute, pathIsSymbolicLink, removeDirectoryRecursive)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..), exitFailure)
import System.FilePath (joinPath, makeRelative, normalise, splitDirectories, takeBaseName, takeDirectory, (</>))
import System.IO
import System.Process (CreateProcess (..), StdStream (..), createPipe, getCurrentPid, proc, readCreateProcessWithExitCode, waitForProcess, withCreateProcess)
import Text.Read (readMaybe)

-- | What is run: the tests, or what is measured.
data Kind = Tests | Benches
  deriving Eq

-- | The command, what it runs, one of them, the end of the name of their
-- files, and an example of one.
commandOf, thingOf, endOf, exampleOf :: Kind -> String
commandOf k = if k == Tests then "hago test" else "hago bench"
thingOf k = if k == Tests then "test" else "benchmark"
endOf k = if k == Tests then "Test" else "Bench"
exampleOf k = "Queue" ++ endOf k ++ ".hgo"

data Options = Options
  { optKind :: Kind
  , optDirs :: [FilePath]        -- ^ of -i
  , optRun :: Maybe String       -- ^ the expression the names must match
  , optSeed :: Maybe Int
  , optTests :: Maybe Int        -- ^ how many cases, if not a hundred
  , optPaths :: [FilePath]
  , optQuiet :: Bool             -- ^ whether the tests that pass are only counted
  }

-- | The command's arguments, or what is wrong with them.
options :: Kind -> [String] -> Either String Options
options kind = go (Options kind [] Nothing Nothing Nothing [] False)
  where
    go o = \case
      "-i" : dir : rest -> go o {optDirs = optDirs o ++ [dir]} rest
      "-run" : e : rest -> go o {optRun = Just e} rest
      "-seed" : n : rest -> number "-seed" n >>= \k -> go o {optSeed = Just k} rest
      "-tests" : n : rest -> number "-tests" n >>= \k -> if k == 0 then Left "-tests takes a number of cases, at least 1" else go o {optTests = Just k} rest
      [opt] | opt `elem` ["-i", "-run", "-seed", "-tests"] -> Left (opt ++ " takes an argument")
      path : rest -> go o {optPaths = optPaths o ++ [path]} rest
      [] -> Right o
    number opt n
      | not (null n), all isDigit n, length n < 19 = Right (read n)
      | otherwise = Left (opt ++ " takes a number, not " ++ n)

isTestFile :: FilePath -> Bool
isTestFile = ("Test.hgo" `isSuffixOf`)

-- | A test file: its path, its module, and the directory its imports are
-- looked for from.
data File = File {fiPath :: FilePath, fiModule :: Name, fiRoot :: FilePath}

-- | A test, or a value of a test's type that cannot be one, with why.
data Test = Test {teName :: Name, teAt :: String, teFile :: File, teProblem :: Maybe String}

-- | How many tests passed and failed, and how many files could not be tested.
data Tally = Tally Int Int Int

instance Semigroup Tally where
  Tally a b c <> Tally a' b' c' = Tally (a + a') (b + b') (c + c')

instance Monoid Tally where
  mempty = Tally 0 0 0

-- | What every program of a run needs: its options, the temporary directory
-- it is built in, and the seed of every test.
data Run = Run {ruOptions :: Options, ruDir :: FilePath, ruSeed :: Int}

-- | Finds the tests, runs them and says how each went. Fails if one fails,
-- if a file cannot be tested, or if there are no test files.
runTests :: Options -> IO ExitCode
runTests opts = do
  let paths = if null (optPaths opts) then ["."] else optPaths opts
  found <- mapM (filesUnder wanted) paths
  case ([p | (p, Nothing) <- zip paths found], nub (concat [fs | Just fs <- found])) of
    (p : _, _) -> failWith (p ++ ": no such file or directory")
    (_, []) -> failWith (commandOf kind ++ ": no " ++ thingOf kind ++ " files in " ++ intercalate ", " paths ++ ": a " ++ thingOf kind ++ " file is a module whose name ends in " ++ endOf kind ++ ", as " ++ exampleOf kind)
    (_, files) -> do
      pid <- getCurrentPid
      tmp <- (</> ("hago-test-" ++ show pid)) <$> getTemporaryDirectory
      clock <- getMonotonicTimeNSec
      let run = Run opts tmp (fromMaybe (fromIntegral (clock `mod` 1000000000)) (optSeed opts))
      createDirectoryIfMissing True tmp
      tally <- (do
          headers <- mapM (headerOf kind) files
          groups <- grouped [f | Right f <- headers]
          (mconcat [t | Left t <- headers] <>) . mconcat <$> mapM (uncurry (runGroup run)) groups)
        `finally` removeDirectoryRecursive tmp
      summary tally
  where
    kind = optKind opts
    wanted = if kind == Tests then isTestFile else ((endOf kind ++ ".hgo") `isSuffixOf`)
    failWith msg = reportError msg >> pure (ExitFailure 1)
    -- the files of each directory whose modules are looked for from the same
    -- one, in the same Go module
    grouped files = do
      keyed <- mapM (\f -> (\r -> ((fiRoot f, r), f)) <$> (makeAbsolute (takeDirectory (fiPath f)) >>= goModRoot)) files
      mapM (\k -> do
        let fs = [f | (k', f) <- keyed, k' == k]
        path <- searchPath (optDirs opts) (maybe "." (takeDirectory . fiPath) (listToMaybe fs))
        pure (path {spDirs = fst k : spDirs path}, fs)) (nub (map fst keyed))
    summary (Tally passed failed broken)
      | kind == Benches, failed == 0, passed > 0 = if broken > 0 then ExitFailure 1 <$ putStrLn (count broken "file" ++ " could not be measured") else pure ExitSuccess
      | otherwise = do
          putStrLn . intercalate ", " $
            [ if failed > 0 then show failed ++ " of " ++ show (passed + failed) ++ " failed"
              else if passed > 0 then show passed ++ " passed"
              else maybe ("no " ++ thingOf kind ++ "s") (("no " ++ thingOf kind ++ "s match -run ") ++) (optRun opts) ]
            ++ [count broken "file" ++ " could not be " ++ (if kind == Tests then "tested" else "measured") | broken > 0]
          pure (if failed + broken > 0 then ExitFailure 1 else ExitSuccess)

count :: Int -> String -> String
count n thing = show n ++ " " ++ thing ++ (if n == 1 then "" else "s")

-- | The files a path stands for: itself, or those under a directory that are
-- wanted, as the test files, in order, but for what go test ./... leaves out: the directories whose name
-- starts with . or _, testdata, vendor, those with a go.mod of their own
-- (another Go module), and links.
filesUnder :: (FilePath -> Bool) -> FilePath -> IO (Maybe [FilePath])
filesUnder wanted path = do
  isFile <- doesFileExist path
  isDir <- doesDirectoryExist path
  if isFile then pure (Just [normalise path]) else if isDir then Just <$> under (if path == "." then "" else normalise path) else pure Nothing
  where
    under dir = do
      names <- sort <$> listDirectory (if null dir then "." else dir)
      concat <$> mapM (\n -> entry n (dir </> n)) names
    entry n p = do
      isDir <- doesDirectoryExist p
      if not isDir then pure [p | wanted n] else do
        skipped <- if take 1 n `elem` [".", "_"] || n `elem` ["testdata", "vendor"] then pure True
          else (||) <$> pathIsSymbolicLink p <*> doesFileExist (p </> "go.mod")
        if skipped then pure [] else under p

-- | What a test file is, from its header; or that it cannot be tested,
-- already said.
headerOf :: Kind -> FilePath -> IO (Either Tally File)
headerOf kind path = do
  src <- readFile path
  here <- getCurrentDirectory
  full <- makeAbsolute path
  case parseModule path src of
    Left e -> refused =<< quoteSource e
    Right m
      | name == "Main" -> refused (path ++ ": a " ++ thingOf kind ++ " file is a module, so that " ++ commandOf kind ++ " can import it: start it with\n  module " ++ takeBaseName path ++ " where\nand leave main out")
      | here </> file /= here </> path, full /= above </> moduleFile name -> refused (path ++ ": declares module " ++ name ++ ", which is looked for in " ++ file)
      | i : _ <- [i | i <- modImports m, impModule i == "Main"] ->
          refused =<< quoteSource (showLoc (impLoc i) ++ ": a " ++ thingOf kind ++ " cannot import a program's Main: " ++ commandOf kind ++ " makes a program with a main of its own\n\nMove what it " ++ (if kind == Tests then "tests" else "measures") ++ " to a module, which the " ++ thingOf kind ++ " and Main both import.")
      | otherwise -> pure (Right (File file name root))
      where
        name = modName m
        file = root </> moduleFile name
        -- the directory above the current one that A.BTest's imports are
        -- under, if hago runs in its A/
        above = moduleRoot name full
        depth = length (splitDirectories here) - length (splitDirectories above)
        root
          | depth > 0, above `isPrefixOf` here, full == above </> moduleFile name = joinPath (replicate depth "..")
          -- "" for the current directory, so that errors name the files as
          -- they were found
          | otherwise = case moduleRoot name path of { "." -> ""; dir -> dir }
  where
    refused msg = Left <$> brokenFile path msg

-- | A file that cannot be tested, and why.
brokenFile :: FilePath -> String -> IO Tally
brokenFile path msg = do
  reportError msg
  putStrLn ("FAIL " ++ path)
  hFlush stdout
  pure (Tally 0 0 1)

-- | A module compiled, with what it needs: its name, its key in the cache
-- and what it gives.
type Unit = (Name, String, Iface)

-- | Tests the files that are looked for from one directory: those that do
-- not compile are said, and the others make one program.
runGroup :: Run -> SearchPath -> [File] -> IO Tally
runGroup run path files = do
  (broken, units) <- compileFiles kind path files
  said <- mapM (\(f, e) -> quoteSource e >>= brokenFile (fiPath f)) broken
  let good = [f | f <- files, fiPath f `notElem` map (fiPath . fst) broken]
  ((mconcat said) <>) <$> if null good then pure mempty else runProgram run path good units
  where
    kind = optKind (ruOptions run)

-- | The files that do not compile, with their errors; and if all do, their
-- modules and what they import.
compileFiles :: Kind -> SearchPath -> [File] -> IO ([(File, String)], Maybe [Unit])
compileFiles kind path files =
  testInterfaces path (map fiModule files ++ [if kind == Tests then "Test.QuickCheck" else "Test.Bench", "System.Environment", "Data.Maybe"]) >>= \case
    Right units -> pure ([], Just units)
    Left e | [f] <- files -> pure ([(f, e)], Nothing)
           | otherwise -> (\(a, _) (b, _) -> (a ++ b, Nothing)) <$> compileFiles kind path before <*> compileFiles kind path after
  where
    (before, after) = halves files

halves :: [a] -> ([a], [a])
halves xs = splitAt (length xs `div` 2) xs

-- | Tests files that compile as one program, or if that cannot be, as two.
runProgram :: Run -> SearchPath -> [File] -> Maybe [Unit] -> IO Tally
runProgram run path files known = do
  units <- maybe (fromMaybe [] . snd <$> compileFiles (optKind (ruOptions run)) path files) pure known
  built <- buildProgram run path files units
  case (built, files) of
    (Right (tests, selected), _) -> mconcat <$> mapM (\f -> runFile run f [(i, t) | (i, t) <- zip [0 ..] tests, fiPath (teFile t) == fiPath f] selected) files
    (Left msg, [f]) -> brokenFile (fiPath f) msg
    _ -> let (a, b) = halves files in (<>) <$> runProgram run path a Nothing <*> runProgram run path b Nothing

-- | Builds the program of the tests of some files, and asks it which of them
-- match -run, by number. The error, if it cannot, is ready to be shown.
buildProgram :: Run -> SearchPath -> [File] -> [Unit] -> IO (Either String ([Test], S.Set Int))
buildProgram run path files units
  | null tests = pure (Right ([], S.empty))
  | otherwise =
      compileTests path units (S.fromList (map teName tests)) ((if kind == Tests then mainSource else benchSource) tests) >>= \case
        Left e -> pure (Left e)
        Right compiled -> maybe (pure Nothing) keptProgram (coKey compiled) >>= \case
          Just kept -> copyFile kept exe >> matched
          Nothing -> coGo compiled >>= either (pure . Left) build >>= \case
            Left e -> pure (Left e)
            Right () -> mapM_ (`keepProgram` exe) (coKey compiled) >> matched
  where
    kind = optKind (ruOptions run)
    matched = fmap ((,) tests) <$> matching
    everything = mconcat [ifChecked i | (_, _, i) <- units]
    tests = concat [(if kind == Tests then testsOf everything i f else benchesOf i f) | f <- files, (n, _, i) <- units, n == fiModule f]
    exe = ruDir run </> "tests"
    label = intercalate ", " (map fiPath files)
    build go = case (spRoot path, importsOutside (goText go)) of
      (Nothing, pkgs@(_ : _)) -> pure (Left (needsGoMod label (concatMap (takeDirectory . fiPath) (take 1 files)) pkgs))
      (root, _) -> do
        let file = ruDir run </> "main.go"
        goflags <- fromMaybe "" <$> lookupEnv "GOFLAGS"
        parted <- maybe (pure False) (\pieces -> goBuildParts root (ruDir run) pieces (goFiles go) exe ["-l" | few]) (goPieces go)
        if parted then pure (Right ()) else do
          _ <- writeGo file go (pure ())
          (code, out, err) <- goBuild root file exe ["-gcflags=-l" | few, not ("gcflags" `isInfixOf` goflags)] >>= (`readCreateProcessWithExitCode` "")
          unless (code == ExitSuccess) tellOldGo
          pure $ case code of
            ExitSuccess -> Right ()
            ExitFailure _ -> Left (label ++ ": go build failed:\n" ++ strip (out ++ err))
    -- not optimised much for a few cases of each test, which take less than
    -- what go takes to copy functions into their callers
    few = kind == Tests && maybe True (<= 1000) (optTests (ruOptions run))
    matching = do
      (code, out, err) <- readCreateProcessWithExitCode (proc exe ["-match", fromMaybe "" (optRun (ruOptions run))]) ""
      case (code, words out) of
        (ExitSuccess, is)
          | all (all isDigit) is -> pure (Right (S.fromList (map read is)))
          -- the expression is wrong, for every file
          | otherwise -> reportError (commandOf kind ++ ": -run: " ++ strip out) >> exitFailure
        _ -> pure (Left (label ++ ": failed before its " ++ thingOf kind ++ "s could run:\n" ++ strip (unlines (withoutTrace id (lines err)))))
    strip = reverse . dropWhile (`elem` "\n ") . reverse

-- | The tests of a module, in the order of its source: what it defines and
-- exports that gives a Property.
testsOf :: Checked -> Iface -> File -> [Test]
testsOf everything iface file = tests
  where
    tests =
      [ Test n (at n) file (problem n s)
      | n <- sortOn line exported, Just s@(Forall _ _ t) <- [M.lookup n (ckVars own)], TCon "Test.QuickCheck.Property" [] <- [snd (arguments t)] ]
    own = ifChecked iface
    exported = [n | Just t <- [M.lookup (fiModule file) (rnExports (ifRenamed iface))], (x, n) <- M.toList (tVals t), n == fiModule file ++ "." ++ x]
    places = M.fromList [(tbName b, l) | b <- ckBinds own, Just l <- [tbLoc b]]
    line n = (\(_, l, c) -> (l, c)) <$> M.lookup n places
    at n = maybe (fiPath file) (\(p, l, _) -> p ++ ":" ++ show l) (M.lookup n places)
    arguments = \case
      TFun a b -> let (as, r) = arguments b in (a : as, r)
      t -> ([], t)
    -- why a value cannot be tested, and what to do
    problem n s@(Forall vs _ t)
      | not (null vs) = Just . unlines $
          [ unqual n ++ " :: " ++ prettyScheme (ckClasses everything) s
          , "It works at any type, so hago test does not know which values to give it. Write a"
          , "signature with the types to test it at, as Int." ] ++ helper
      | (a, p@(IsIn _ [t'])) : _ <- [(a, p) | a <- fst (arguments t), c <- [arbitrary, "Show"], Just p <- [missing (IsIn c [a])]] = Just . unlines $
          (case t' of
            TFun _ _ -> ["It takes a function, " ++ pretty t' ++ ", and there are no random functions. Test it with", "some by name, as examples."]
            _ | isArbitrary p -> ["There is no instance " ++ textOf p ++ ", to make the " ++ pretty a ++ " it takes. Write", "it, or take the argument with forAll, from a generator (Gen) of its own."]
              | otherwise -> ["There is no instance " ++ textOf p ++ ", to show the " ++ pretty a ++ " that makes it fail: add", "deriving Show to " ++ pretty t' ++ "."])
            ++ helper
      | otherwise = Nothing
    helper = ["If it only helps the tests, leave it out of what the module exports:", "  module " ++ fiModule file ++ " (" ++ intercalate ", " ([exportedAs (unqual (teName t)) | t <- tests, not (isJust (teProblem t))] ++ ["..." | all (isJust . teProblem) tests]) ++ ") where"]
    exportedAs x = if all (\c -> isAlphaNum c || c `elem` ("_'" :: String)) x then x else "(" ++ x ++ ")"
    textOf (IsIn c ts) = unwords (unqual c : map prettyAtom ts)
    isArbitrary (IsIn c _) = c == arbitrary
    arbitrary = "Test.QuickCheck.Arbitrary"
    -- the first instance missing for a constraint to hold, itself or one
    -- that its instance asks for
    missing p = case p of
      IsIn c [t] -> case [(s, ih) | ((c', _), ih) <- M.toList (ckInsts everything), c' == c, [h] <- [ihHead ih], Just s <- [match M.empty (h, t)]] of
        (s, ih) : _ -> listToMaybe [q | IsIn k ts <- ihCtx ih, Just q <- [missing (IsIn k (map (substTV s) ts))]]
        [] -> Just p
      _ -> Nothing
    match s = \case
      (TVar v, t) -> case M.lookup v s of
        Just t' | t' /= t -> Nothing
        _ -> Just (M.insert v t s)
      (TCon a as, TCon b bs) | a == b, length as == length bs -> foldM match s (zip as bs)
      (TFun a b, TFun c d) -> match s (a, c) >>= \s' -> match s' (b, d)
      _ -> Nothing

-- | What a module has to measure, in the order of its source: the values of
-- type Benchmark that it defines and exports.
benchesOf :: Iface -> File -> [Test]
benchesOf iface file =
  [ Test n (maybe (fiPath file) (\(p, l, _) -> p ++ ":" ++ show l) (M.lookup n places)) file (if given t then Nothing else Just (taking n))
  | n <- sortOn (\x -> (\(_, l, c) -> (l, c)) <$> M.lookup x places) exported, Just (Forall _ _ t) <- [M.lookup n (ckVars own)], isBench t ]
  where
    own = ifChecked iface
    exported = [n | Just t <- [M.lookup (fiModule file) (rnExports (ifRenamed iface))], (x, n) <- M.toList (tVals t), n == fiModule file ++ "." ++ x]
    places = M.fromList [(tbName b, l) | b <- ckBinds own, Just l <- [tbLoc b]]
    isBench = \case
      TFun _ b -> isBench b
      t -> given t
    given t = case t of
      TCon "Test.Bench.Benchmark" [] -> True
      _ -> False
    taking n = unlines
      [ unqual n ++ " takes an argument, and hago bench does not know which to give it: export one"
      , "for each that is to be measured, as " ++ unqual n ++ "1000 = " ++ unqual n ++ " 1000" ]

-- | The program's Main for what is measured, as 'mainSource' is for tests.
benchSource :: [Test] -> String
benchSource benches = unlines $
  [ "module Main where"
  , "import Test.Bench"
  , "import qualified Data.String as S"
  , "import System.Environment (getArgs)"
  , "import Data.Maybe (mapMaybe)" ]
  ++ ["import qualified " ++ m | m <- nub (map (fiModule . teFile) benches)]
  ++
  [ "foreign import go \"regexp.MatchString\" matches :: String -> String -> Either String Bool"
  , "name :: Int -> String"
  , "name i = case i of" ]
  ++ ["  " ++ show i ++ " -> " ++ show (teName t) | (i, t) <- numbered]
  ++
  [ "  _ -> \"\""
  , "benchmark :: Int -> Benchmark"
  , "benchmark i = case i of" ]
  ++ ["  " ++ show i ++ " -> " ++ teName t | (i, t) <- numbered, not (isJust (teProblem t))]
  ++
  [ "  _ -> error \"no such benchmark\""
  , "main :: IO ()"
  , "main = getArgs >>= \\args -> case args of"
  , "  [\"-match\", e] -> case matches e \"\" of"
  , "    Left why -> putStrLn why"
  , "    Right _ -> forM_ [0 .. " ++ show (length benches - 1) ++ "] (\\i -> when (matches e (name i) == Right True) (print i))"
  , "  events : chosen -> mapM_ (run events) (mapMaybe read chosen)"
  , "  _ -> pure ()"
  , "run :: String -> Int -> IO ()"
  , "run events i = do"
  , "  _ <- appendFile events (\"\\n\" ++ show i)"
  , "  m <- measure (benchmark i)"
  , "  putStrLn (S.justifyLeft " ++ show (maximum (map (length . teName) benches)) ++ " ' ' (name i) ++ \"   \" ++ show m)"
  , "  _ <- appendFile events \" ok\""
  , "  pure ()" ]
  where
    numbered = zip [0 :: Int ..] benches

-- | The program's Main. With -match and an expression, it prints the numbers
-- of the tests whose name matches. Otherwise its arguments are a file to
-- write each test it starts and how it ended in, the seed, how many cases,
-- the command that repeats a test, and the numbers of the tests to run.
mainSource :: [Test] -> String
mainSource tests = unlines $
  [ "module Main where"
  , "import Test.QuickCheck"
  , "import System.Environment (getArgs)"
  , "import Data.Maybe (mapMaybe)" ]
  ++ ["import qualified " ++ m | m <- nub (map (fiModule . teFile) tests)]
  ++
  [ "foreign import go \"regexp.MatchString\" matches :: String -> String -> Either String Bool"
  , "data Test = Test String String String String Property"
  -- a function and not a list, whose cells Go takes long to compile
  , "test :: Int -> Test"
  , "test i = case i of" ]
  ++ ["  " ++ show i ++ " -> " ++ unwords ["Test", show (teName t), show (padded tests t), show (teAt t), show (repeating t), if isJust (teProblem t) then "(property True)" else "(property (" ++ teName t ++ "))"] | (i, t) <- zip [0 :: Int ..] tests]
  ++
  [ "  _ -> error \"no such test\""
  , "main :: IO ()"
  , "main = getArgs >>= \\args -> case args of"
  , "  [\"-match\", e] -> case matches e \"\" of"
  , "    Left why -> putStrLn why"
  , "    Right _ -> forM_ [0 .. " ++ show (length tests - 1) ++ "] (\\i -> let Test name _ _ _ _ = test i in when (matches e name == Right True) (print i))"
  , "  events : seed : cases : command : chosen ->"
  , "    forM_ (mapMaybe read chosen) (\\i -> run events (read seed) (fromMaybe 100 (read cases)) command i (test i))"
  , "  _ -> pure ()"
  , "run :: String -> Maybe Int -> Int -> String -> Int -> Test -> IO ()"
  , "run events seed cases command i (Test _ name at again p) = do"
  , "  _ <- appendFile events (\"\\n\" ++ show i)"
  , "  r <- quickCheckWithResult stdArgs { maxSuccess = cases, replay = seed, chatty = False } p"
  , "  if isSuccess r"
  , "    then putStrLn (\"ok   \" ++ name ++ \"   \" ++ show r.numTests ++ (if r.numTests == 1 then \" test\" else \" tests\"))"
  , "    else do"
  , "      putStrLn (\"FAIL \" ++ name ++ \"   \" ++ at)"
  , "      mapM_ (\\l -> putStrLn (\"     \" ++ l)) (filter (not . isSeed) (lines r.output) ++ [\"repeat it: \" ++ command ++ again])"
  , "  _ <- appendFile events (if isSuccess r then \" ok\" else \" failed\")"
  , "  pure ()"
  , "  where"
  , "    isSeed l = Just l == fmap (\\s -> \"(seed \" ++ show s ++ \")\") seed" ]

-- | A test's name with spaces after it up to the longest.
padded :: [Test] -> Test -> String
padded tests t = take (maximum (map (length . teName) tests)) (teName t ++ repeat ' ')

-- | The end of the command that repeats a test: its name and its file.
repeating :: Test -> String
repeating t = " -run " ++ quoted (concatMap escaped (teName t)) ++ " " ++ quoted (fiPath (teFile t))
  where
    escaped c = if c `elem` ("\\+*?()|[]{}^$" :: String) then ['\\', c] else [c]

-- | An argument as a shell takes it.
quoted :: String -> String
quoted s
  | not (null s), all (\c -> isAlphaNum c || c `elem` ("._-/:,+=@" :: String)) s = s
  | otherwise = "'" ++ concatMap (\c -> if c == '\'' then "'\\''" else [c]) s ++ "'"

-- | Runs a file's tests, those selected, in its directory, in a process, and
-- in another from the next test each time one ends it.
runFile :: Run -> File -> [(Int, Test)] -> S.Set Int -> IO Tally
runFile run file tests selected
  | null tests = mempty <$ say ("?    " ++ fiModule file ++ "   " ++ (if kind == Tests then "no tests: a test is a Property, or a function that gives one, that the module exports" else "no benchmarks: one is a Benchmark of Test.Bench that the module exports, as sorting = bench sort [3, 1, 2]"))
  | otherwise = do
      let (bad, good) = partition (isJust . teProblem . snd) [(i, t) | (i, t) <- tests, S.member i selected]
      mapM_ (\(_, t) -> failed t (lines (fromMaybe "" (teProblem t)))) bad
      (Tally 0 (length bad) 0 <>) <$> go good
  where
    opts = ruOptions run
    kind = optKind opts
    events = ruDir run </> "events"
    command = unwords ([commandOf kind] ++ concat [["-i", quoted d] | d <- optDirs opts] ++ maybe [] (\n -> ["-tests", show n]) (optTests opts) ++ (if kind == Tests then ["-seed", show (ruSeed run)] else []))
    say l = putStrLn l >> hFlush stdout
    failed t ls = do
      say ("FAIL " ++ padded (map snd tests) t ++ "   " ++ teAt t)
      mapM_ (say . ("     " ++)) ls
    go [] = pure mempty
    go ts = do
      exe <- makeAbsolute (ruDir run </> "tests")
      here <- getCurrentDirectory
      writeFile events ""
      code <- runThrough (\l -> not (optQuiet opts && "ok   " `isPrefixOf` l)) (makeRelative here . normalise . (takeDirectory (fiPath file) </>)) (proc exe ([events] ++ (if kind == Tests then [show (ruSeed run), show (fromMaybe 100 (optTests opts)), command] else []) ++ map (show . fst) ts))
        {cwd = case takeDirectory (fiPath file) of { "" -> Nothing; d -> Just d }}
      done <- map words . filter (not . null) . lines <$> readFile events
      let passedN = length [() | [_, "ok"] <- done]
          failedN = length [() | [_, "failed"] <- done]
          after i = drop 1 (dropWhile ((/= i) . Just . fst) ts)
          lastOne = case reverse done of { (i : _) : _ -> readMaybe i; _ -> Nothing } :: Maybe Int
          ended = "It ended the program, " ++ (case code of { ExitSuccess -> "with status 0"; ExitFailure n | n < 0 -> "killed by signal " ++ show (negate n) | otherwise -> "with status " ++ show n }) ++ "."
          tally = Tally passedN failedN 0
      case [i | [i] <- done] of
        -- the last one started did not finish
        _ : _ | Just t <- lastOne >>= (`lookup` ts) -> do
          failed t [ended, "repeat it: " ++ command ++ repeating t]
          ((tally <> Tally 0 1 0) <>) <$> go (after lastOne)
        -- what a test that had finished left running did
        _ | code /= ExitSuccess -> do
              say ("FAIL " ++ fiPath file)
              say ("     Something its " ++ thingOf kind ++ "s left running, as a thread, ended the program after " ++ maybe "they started" (maybe "one" teName . (`lookup` ts)) lastOne ++ ".")
              ((tally <> Tally 0 1 0) <>) <$> go (if null done then [] else after lastOne)
          | otherwise -> pure tally

-- | Runs a process whose output and errors go to ours, line by line, but for
-- Go's trace of a program it stops itself, and the lines not wanted. The places of its failures are
-- relative to where it runs, and shown as the function given makes them.
runThrough :: (String -> Bool) -> (FilePath -> FilePath) -> CreateProcess -> IO ExitCode
runThrough wanted shown p = withFile nowhere ReadMode $ \none -> do
  (r, w) <- createPipe
  -- bytes that are not UTF-8 go through as they are
  enc <- mkTextEncoding "UTF-8//ROUNDTRIP"
  ours <- hGetEncoding stdout
  hSetEncoding r enc
  hSetEncoding stdout enc
  code <- withCreateProcess p {std_in = UseHandle none, std_out = UseHandle w, std_err = UseHandle w} $ \_ _ _ ph -> do
    out <- hGetContents r
    mapM_ (\l -> putStrLn l >> hFlush stdout) (filter wanted (withoutTrace shown (lines out)))
    waitForProcess ph
  mapM_ (hSetEncoding stdout) ours
  pure code

-- | What a program printed, with the trace that follows one of Go's fatal
-- errors (a stack that overflows, every thread waiting) cut to the first
-- place in the program's source.
withoutTrace :: (FilePath -> FilePath) -> [String] -> [String]
withoutTrace shown = \case
  l : rest
    | any (`isPrefixOf` l) ["runtime: goroutine stack exceeds", "runtime: sp=0x", "stack=[0x"] -> withoutTrace shown rest
    | "fatal error: " `isPrefixOf` l, (before, trace@(_ : _)) <- break isTrace rest, all null before -> l : take 1 (concatMap place trace) ++ toTheEnd trace
    | Just at <- stripPrefix "  at " l, ".hgo:" `isInfixOf` at -> ("  at " ++ shown at) : withoutTrace shown rest
    | otherwise -> l : withoutTrace shown rest
  [] -> []
  where
    -- nothing of it, but read: who writes it waits, for ever, if nobody does and the pipe has no room for it all, as those
    -- of who has many open do not
    toTheEnd trace = length trace `seq` []
    isTrace l = "goroutine " `isPrefixOf` l || "runtime stack:" `isPrefixOf` l
    place l
      | ".hgo:" `isInfixOf` l, not ("<hago>" `isInfixOf` l) = ["  at " ++ shown (takeWhile (/= ' ') (dropWhile (`elem` " \t") l))]
      | otherwise = []
