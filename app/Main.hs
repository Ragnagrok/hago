{-# LANGUAGE LambdaCase #-}
-- | The hago command line.
module Main (main) where

import Hago.Diff (apiOf, packageModules, report, verdict)
import Hago.Doc (documentLibrary, lookUp, signatures)
import Hago.Cache (keepProgram, keptProgram, writesDone)
import Hago.Driver (Compiled (..), GoSource (..), SearchPath (..), checkFile, checkFiles, compileFile, interfacesOf, libraryInterfaces, moduleRoot, packageSearchPath, quoteSource, reportError, searchPath, writeGo)
import Hago.Format (format)
import Hago.GoModule (goBuildFast, goBuildParts, goModRoot, goPackageIn, importsOutside, modulePathOf, needsGoMod, tellOldGo)
import Hago.Host (hagoVersion, orNoGo, prepare, versions)
import Hago.Lsp (serve)
import Hago.Parser (parseModule)
import Hago.Repl (repl)
import Hago.Syntax (Module (..), splitQual, unqual)
import qualified Hago.Test as Test
import Hago.Wire (Calls (..), Line (..), Severity (..), callsIn, compareCalls, pairRecords, sideOf)
import Control.Concurrent (forkIO)
import Control.Concurrent.MVar (newEmptyMVar, putMVar, takeMVar)
import Control.Exception (SomeException, finally, fromException, throwIO, try)
import Control.Monad (unless, filterM, forM, when)
import qualified Data.ByteString.Char8 as B
import Data.Char (isAlpha, isAlphaNum, isDigit, isSpace, isUpper, toLower)
import Data.List (dropWhileEnd, intercalate, isPrefixOf, nub, sort)
import Data.Maybe (fromMaybe, isJust, listToMaybe)
import System.Directory (copyFile, createDirectoryIfMissing, doesDirectoryExist, doesFileExist, findExecutable, getCurrentDirectory, getTemporaryDirectory, listDirectory, makeAbsolute, removeDirectoryRecursive, removeFile, renameFile)
import System.Environment (getArgs)
import System.Exit
import System.FilePath (takeBaseName, takeFileName, takeDirectory, takeExtension, (<.>), (</>))
import System.IO
import System.IO.Error (ioeGetErrorString, ioeGetFileName)
import System.Process (CreateProcess (..), getCurrentPid, proc, rawSystem, readCreateProcessWithExitCode, readProcessWithExitCode)

usage :: String
usage = unlines
  [ "usage: hago build [-i DIR]... FILE.hgo [-o OUT]      compile to Go, or to an executable if OUT does not end"
  , "                                                     in .go (for another system, as go build: GOOS, GOARCH)"
  , "       hago run [-i DIR]... FILE.hgo [ARGS...]       compile and run, with the arguments given"
  , "       hago check [-i DIR]... FILE.hgo               type check a program or a module, without making Go"
  , "       hago test [-i DIR]... [-run REGEX] [-seed N] [-tests N] [FILE.hgo|DIR]..."
  , "                                                     run the tests of the files named as QueueTest.hgo, under"
  , "                                                     the current directory if none is given: those whose name"
  , "                                                     matches REGEX, with N cases each (100), repeating a run"
  , "                                                     by its seed"
  , "       hago bench [-i DIR]... [-run REGEX] [FILE.hgo|DIR]..."
  , "                                                     measure what the files named as QueueBench.hgo export,"
  , "                                                     with Test.Bench: the time of a run and the memory it"
  , "                                                     asks for"
  , "       hago verify [-i DIR]... [-o OUT] [FILE.hgo|DIR]..."
  , "                                                     all that a change needs: lays out the files under the"
  , "                                                     current directory, if none is given, checks them and runs"
  , "                                                     their tests, and with -o builds the program; it says what"
  , "                                                     is wrong, every error at once, and little else"
  , "       hago api [-i DIR]... MODULE|NAME...           what a module exports, a line for each name, or where a"
  , "                                                     name is, its type and what it does: of the library, of a"
  , "                                                     package or of the program (Data.Map, Data.Map.alter, alter)"
  , "       hago doc [-o DIR]                             write the standard library's reference (to docs/library)"
  , "       hago fmt [--check] FILE.hgo...                normalise whitespace in place, or say which files need it"
  , "       hago diff OLD [NEW]                           what changed in a package's API since OLD, and the version"
  , "                                                     it needs (git tags or directories; NEW is the working tree"
  , "                                                     if not given)"
  , "       hago diff --calls OLD [NEW]                   what of its calls (Network.HTTP.Call) stops working for"
  , "                                                     a client of OLD, as a page left open: exits with 1 if any"
  , "       hago repl [-i DIR]... [FILE.hgo]              evaluate expressions as they are typed"
  , "       hago lsp [-i DIR]...                          what an editor asks (the Language Server Protocol), on its"
  , "                                                     input and output: an editor starts it, and not a person"
  , "       hago version                                  hago's version, and that of the Go it uses"
  , ""
  , "Modules are looked for next to FILE, then in each -i DIR, then in the directories"
  , "of HAGO_PATH (separated by ':'), then in the standard library, then in the"
  , "packages the nearest go.mod above FILE requires (go get them). hago run and test build"
  , "the program in the Go module of that go.mod, if there is one; a program that imports"
  , "Go packages outside Go's standard library needs one." ]

main :: IO ()
main = prepare >> flip finally writesDone (orNoGo $ getArgs >>= \args -> case args of
  -- asked for: the usage on stdout, and success
  _ | wantsHelp args -> putStr usage
  [a] | a `elem` ["version", "--version"] -> versions >>= putStr
  -- an option no command has, which would be taken for a file
  _ | cmd : rest <- args, bad : _ <- [a | a <- ours cmd rest, "-" `isPrefixOf` a, a `notElem` ["-i", "-o", "--check"] ++ (case cmd of "test" -> ["-run", "-seed", "-tests"]; "bench" -> ["-run"]; "diff" -> ["--calls"]; "lsp" -> ["--stdio"]; _ -> [])] ->
        hPutStrLn stderr ("hago " ++ cmd ++ ": unknown option " ++ bad) >> hPutStr stderr usage >> exitFailure
  -- a file that is not there, said so before anything reads it
  cmd : rest | missing@(_ : _) <- filesOf cmd rest -> do
    absent <- filterM (fmap not . doesFileExist) missing
    case absent of
      f : _ -> hPutStrLn stderr (f ++ ": no such file") >> exitFailure
      [] -> dispatch args
  _ -> dispatch args)

-- | Whether the arguments ask for the usage: --help, -h or help as the
-- command, or among a command's own arguments (not a program's, after hago
-- run's file).
wantsHelp :: [String] -> Bool
wantsHelp = \case
  a : _ | isHelp a -> True
  cmd : rest -> any isHelp (ours cmd rest)
  [] -> False
  where
    isHelp a = a `elem` ["--help", "-h", "help"]

-- | A command's own arguments: for hago run, those before the program's
-- file, after which they are the program's.
ours :: String -> [String] -> [String]
ours cmd rest = case cmd of
  "run" -> let (dirs, others) = leadingIncludes rest in concatMap (\d -> ["-i", d]) dirs ++ take 1 others
  _ -> rest

-- | The source files a command reads, as given.
filesOf :: String -> [String] -> [FilePath]
filesOf cmd rest = case cmd of
  "build" -> take 1 (withoutOut (snd (includes rest)))
  "run" -> take 1 (snd (leadingIncludes rest))
  "check" -> snd (includes rest)
  "repl" -> snd (includes rest)
  "fmt" -> filter (/= "--check") rest
  "verify" -> filter ((== ".hgo") . takeExtension) (withoutOut (snd (includes rest)))
  _ -> []
  where
    withoutOut = \case
      "-o" : _ : more -> withoutOut more
      a : more -> a : withoutOut more
      [] -> []

dispatch :: [String] -> IO ()
dispatch args = case args of
  "build" : rest | (dirs, [file]) <- includes rest -> withPath dirs file $ \path -> build path file (takeBaseName file ++ ".go")
  "build" : rest | (dirs, [file, "-o", out]) <- includes rest -> withPath dirs file $ \path ->
    if takeExtension out == ".go" then build path file out else buildExecutable path file out
  "run" : rest | (dirs, file : progArgs) <- leadingIncludes rest, not ("-" `isPrefixOf` file) -> withPath dirs file $ \path -> run path file progArgs
  "check" : rest | (dirs, [file]) <- includes rest -> withPath dirs file $ \path -> checkFile path file >>= either (\err -> reportError err >> exitFailure) pure
  "test" : rest -> either (\e -> reportError ("hago test: " ++ e) >> exitFailure) (\o -> Test.runTests o >>= exitWith) (Test.options Test.Tests rest)
  "bench" : rest -> either (\e -> reportError ("hago bench: " ++ e) >> exitFailure) (\o -> Test.runTests o >>= exitWith) (Test.options Test.Benches rest)
  "verify" : rest | (dirs, others) <- includes rest, (files, Right out) <- outOf others -> verify dirs files out
  "api" : rest | (dirs, names@(_ : _)) <- includes rest -> searchPath dirs "." >>= \path -> api path names
  ["doc"] -> doc ("docs" </> "library")
  ["doc", "-o", dir] -> doc dir
  "fmt" : "--check" : files@(_ : _) -> fmt True files
  "fmt" : files@(_ : _) -> fmt False files
  "repl" : rest | (dirs, file) <- includes rest, length file <= 1 -> repl (searchPath dirs) (listToMaybe file)
  -- --stdio, which many editors say, is what it does
  "lsp" : rest | (dirs, []) <- includes (filter (/= "--stdio") rest) -> serve dirs hagoVersion
  ["diff", "--calls", old] -> diffCalls old Nothing
  ["diff", "--calls", old, new] -> diffCalls old (Just new)
  ["diff", old] -> diff old Nothing
  ["diff", old, new] -> diff old (Just new)
  _ -> hPutStr stderr usage >> exitFailure
  where
    -- the packages are those of the go.mod above the file
    withPath dirs file k = searchPath dirs (takeDirectory file) >>= k
    -- the argument of -o, if there is one, and the others
    outOf = \case
      ["-o"] -> ([], Left ())
      "-o" : out : more -> let (files, rest) = outOf more in (files, Just out <$ rest)
      f : more -> let (files, rest) = outOf more in (f : files, rest)
      [] -> ([], Right Nothing)

-- | The directories of every -i DIR, and the other arguments.
includes :: [String] -> ([FilePath], [String])
includes = \case
  "-i" : dir : rest -> let (dirs, others) = includes rest in (dir : dirs, others)
  a : rest -> let (dirs, others) = includes rest in (dirs, a : others)
  [] -> ([], [])

-- | The directories of the -i DIR before the first other argument, and the
-- arguments from it on: what follows a program is its own.
leadingIncludes :: [String] -> ([FilePath], [String])
leadingIncludes = \case
  "-i" : dir : rest -> let (dirs, others) = leadingIncludes rest in (dir : dirs, others)
  rest -> ([], rest)

-- | Compiles and runs a program, in a temporary directory. With a go.mod above
-- it, the Go is built as part of that module, so that what the go.mod
-- requires and replaces holds (see 'goBuild'); without one, it can only use
-- Go's standard library. A default.pgo next to the program (see
-- Debug.Profile) is the profile Go optimises for, as one next to a Go
-- program's main package is; without one, it is hago's (see
-- 'goBuildFast').
run :: SearchPath -> FilePath -> [String] -> IO ()
run path file progArgs = inTemporary "hago-run-" $ \dir -> do
  let exe = dir </> takeBaseName file
  built <- executable ToRun path file dir exe
  case built of
    ExitSuccess -> rawSystem exe progArgs
    failure -> pure failure

-- | Compiles a program to an executable, for the system and processor GOOS
-- and GOARCH say, as go build does.
buildExecutable :: SearchPath -> FilePath -> FilePath -> IO ()
buildExecutable path file out = do
  exe <- makeAbsolute out
  inTemporary "hago-build-" $ \dir -> executable ToKeep path file dir exe

-- | What an action gives in a temporary directory of its own ends hago.
inTemporary :: String -> (FilePath -> IO ExitCode) -> IO ()
inTemporary name act = withTemporary name act >>= exitWith

-- | Runs an action with a temporary directory of its own.
withTemporary :: String -> (FilePath -> IO a) -> IO a
withTemporary name act = do
  pid <- getCurrentPid
  dir <- (</> (name ++ show pid)) <$> getTemporaryDirectory
  createDirectoryIfMissing True dir
  act dir `finally` removeDirectoryRecursive dir

-- | What an executable is for: to run it now, or for whoever asked for it.
data Purpose = ToRun | ToKeep
  deriving Eq

-- | Compiles a program to an executable, with its Go in a directory; or
-- copies the one kept from when all that it is made from was the same. One
-- that is only to run now is, if it is big, built in parts, sooner than as
-- one and again only what changed (see 'Hago.Parts').
executable :: Purpose -> SearchPath -> FilePath -> FilePath -> FilePath -> IO ExitCode
executable purpose path file dir exe = do
  profile <- makeAbsolute (takeDirectory file </> "default.pgo")
  profiled <- doesFileExist profile
  compiled <- checked path file
  let key = if profiled then Nothing else coKey compiled
      inParts = "-parts"
  keptAs <- filterM (fmap isJust . keptProgram) (concat [k : [k ++ inParts | purpose == ToRun] | Just k <- [key]])
  case keptAs of
    k : _ -> keptProgram k >>= mapM_ (`copyFile` exe) >> pure ExitSuccess
    [] -> do
      go <- goOf compiled
      parted <- case goPieces go of
        Just pieces | purpose == ToRun, not profiled, null (outside go) -> goBuildParts (spRoot path) dir pieces (goFiles go) exe []
        _ -> pure False
      if parted then ExitSuccess <$ mapM_ (\k -> keepProgram (k ++ inParts) exe) key else do
        -- as it is, since nobody reads it
        text <- writeOut out go (pure ())
        code <- make text (if profiled then Just profile else Nothing)
        when (code == ExitSuccess) (mapM_ (`keepProgram` exe) key)
        pure code
  where
    -- what it imports that a go.mod has to say the version of, without one
    outside go = if isJust (spRoot path) then [] else importsOutside (goText go)
    out = dir </> takeBaseName file <.> "go"
    make go profile
      | not (isLine "package main") = notAProgram
      | otherwise = case (spRoot path, importsOutside go) of
          (Nothing, pkgs@(_ : _)) -> do
            hPutStrLn stderr (needsGoMod file (takeDirectory file) pkgs)
            pure (ExitFailure 1)
          (modRoot, _) -> do
            code <- goBuildFast modRoot flags out go exe profile
            code <$ unless (code == ExitSuccess) tellOldGo
      where
        isLine l = any (== B.pack l) (B.lines go)
        flags = ["-buildmode=c-shared" | any (B.pack "//go:wasmexport " `B.isPrefixOf`) (B.lines go)]
    notAProgram = do
      reportError (file ++ " has no main, so it is a library for a Go program and not a program: hago build "
        ++ file ++ " -o " ++ takeFileName out ++ " writes its Go package, and with GOOS=wasip1 GOARCH=wasm hago makes a WebAssembly module of it")
      pure (ExitFailure 1)

-- | Compares the records of calls (Network.HTTP.Call) that a project has in
-- two versions, given as 'diff's are: what stops working for a client of the
-- old one, as a page that is open, when the server is the new one's. It exits
-- with 1 if something does, so that a script stops before it deploys.
diffCalls :: String -> Maybe String -> IO ()
diffCalls old new = do
  root <- getCurrentDirectory >>= goModRoot
  withVersions root $ \versionDir -> do
    olds <- versionDir old >>= callsAt old
    news <- maybe (maybe (failDiff noModule) pure root) versionDir new >>= callsAt (fromMaybe "the working tree" new)
    when (null olds && null news) $
      failDiff "neither version has a record of calls (Network.HTTP.Call), one with deriving (Calls)"
    let found = [(file ++ ", " ++ name, ls) | ((file, name), o, n) <- pairRecords olds news, let ls = compareCalls o n, not (null ls)]
        broken = sum [length (nub [lnCall l | l <- ls, lnSeverity l == Breaks]) | (_, ls) <- found]
        looks = or [lnSeverity l == Look | (_, ls) <- found, l <- ls]
    mapM_ (\(label, ls) -> putStrLn (label ++ ":") >> mapM_ (putStrLn . line) ls >> putStrLn "") found
    if broken > 0
      then do
        putStrLn ("A client of " ++ old ++ ", as a page left open, fails at " ++ show broken ++ (if broken == 1 then " call" else " calls") ++ " of this server. To change a call")
        putStrLn "that is in use, add another one, and remove the old one when nobody has it open."
        exitFailure
      else putStrLn ("A client of " ++ old ++ ", as a page left open, works with this server" ++ (if looks then ", if what is to look at does." else "."))
  where
    line l = "  " ++ tag (lnSeverity l) ++ "  " ++ lnCall l ++ " " ++ lnText l
    tag = \case
      Breaks -> "breaks"
      Look -> "look  "
      Fine -> "fine  "
    -- every file of the version with a record of calls, programs' too
    callsAt label dir = do
      files <- sourcesUnder dir
      fmap concat . forM files $ \f -> do
        src <- readFile (dir </> f)
        case callsIn f src of
          Nothing -> pure []
          Just name -> do
            path <- packageSearchPath dir
            let own = path {spDirs = moduleRoot name (dir </> f) : spDirs path}
            interfacesOf own [name] >>= \case
              Left err -> quoteSource err >>= \e -> failDiff (label ++ " does not compile:\n" ++ e)
              Right units -> let (side, cs) = sideOf name units in pure [((f, unqual (clName c)), (side, c)) | c <- cs]
    sourcesUnder dir = go ""
      where
        go at = do
          entries <- sort <$> listDirectory (dir </> at)
          fmap concat . forM [e | e <- entries, take 1 e /= ".", e /= "node_modules"] $ \e -> do
            let f = if null at then e else at </> e
            isDir <- doesDirectoryExist (dir </> f)
            nested <- if isDir then doesFileExist (dir </> f </> "go.mod") else pure False
            if isDir then (if nested then pure [] else go f) else pure [f | takeExtension f == ".hgo"]

failDiff :: String -> IO a
failDiff msg = reportError ("hago diff: " ++ msg) >> exitFailure

noModule :: String
noModule = "there is no go.mod here or above, so no package to compare; run it in the package's directory, or give two directories"

-- | Runs something that can ask for the directory of a version: one given, or
-- the files at a git revision of the Go module at root, taken out of its
-- repository with git archive, which are there only while it runs.
withVersions :: Maybe FilePath -> ((String -> IO FilePath) -> IO a) -> IO a
withVersions root act = do
  tmp <- getTemporaryDirectory
  pid <- getCurrentPid
  let work = tmp </> ("hago-diff-" ++ show pid)
      cleanup = doesDirectoryExist work >>= \e -> when e (removeDirectoryRecursive work)
  act (versionDir work) `finally` cleanup
  where
    versionDir work v = do
      isDir <- doesDirectoryExist v
      case (isDir, root) of
        (True, _) -> pure v
        (False, Nothing) -> failDiff (v ++ " is not a directory, and there is no go.mod here or above to find the package's git repository by; run it in the package's directory")
        (False, Just r) -> do
          let dir = work </> map (\c -> if isAlphaNum c || c `elem` ".-_" then c else '_') v
          createDirectoryIfMissing True dir
          -- run in the package's directory, git archive takes only what is
          -- under it, at the archive's root
          (code, _, err) <- readCreateProcessWithExitCode (proc "git" ["archive", "--format=tar", "-o", dir <.> "tar", v]) {cwd = Just r} ""
          case code of
            ExitSuccess -> pure ()
            ExitFailure _ -> failDiff ("git has no version " ++ v ++ " of the package in " ++ r ++ " (git tag lists the versions there are; a version can also be a directory):\n" ++ trim err)
          (tarCode, _, tarErr) <- readProcessWithExitCode "tar" ["-xf", dir <.> "tar", "-C", dir] ""
          case tarCode of
            ExitSuccess -> pure dir
            ExitFailure _ -> failDiff ("tar could not unpack " ++ v ++ ":\n" ++ trim tarErr)
    trim = dropWhileEnd isSpace

-- | Compares the API of a package in two versions, each a directory or a
-- git tag (any revision git knows) of the repository of the Go module the
-- current directory is in, the working tree if there is no second one, and
-- says what changed and which bump of the version that asks for. It only
-- reports: it exits with 0 whatever changed.
diff :: String -> Maybe String -> IO ()
diff old new = do
  root <- getCurrentDirectory >>= goModRoot
  withVersions root $ \versionDir -> do
      oldApi <- versionDir old >>= apiAt old
      newDir <- maybe (maybe (failDiff noModule) pure root) versionDir new
      newApi <- apiAt (fromMaybe "the working tree" new) newDir
      goPackage <- goPackageIn newDir
      ownGoMod <- doesFileExist (newDir </> "go.mod")
      newModule <- if ownGoMod then modulePathOf <$> readFile (newDir </> "go.mod") else pure Nothing
      modulePath <- maybe (pure Nothing) (fmap modulePathOf . readFile . (</> "go.mod")) root
      let (changes, bump) = report oldApi newApi
          tagOf v = do
            isDir <- doesDirectoryExist v
            pure (if isDir then Nothing else Just v)
      oldTag <- tagOf old
      newTag <- maybe (pure Nothing) tagOf new
      putStr (unlines (changes ++ [[] | not (null changes)] ++ verdict bump oldTag newTag modulePath ++ maybe (withoutGoFile newModule) (const []) goPackage))
  where
    withoutGoFile newModule =
      [ ""
      , "The package has no Go file, and go mod tidy removes a module without one from the"
      , "go.mod of the programs that use it. Add a doc.go at its root, which can be only:"
      , "  package " ++ goName newModule ]
    -- the last part of the module path that is not a major version, as a Go
    -- package is named
    goName newModule = case [n | p <- reverse (pathParts (fromMaybe "" newModule)), let n = map toLower (filter isAlphaNum p), not (majorVersion n)] of
      n@(c : _) : _ | isAlpha c -> n
      _ -> "doc"
    majorVersion n = take 1 n == "v" && length n > 1 && all isDigit (drop 1 n)
    pathParts p = case break (== '/') p of
      (a, _ : more) -> a : pathParts more
      (a, []) -> [a]
    -- the API of the package at a directory, with the packages its go.mod
    -- requires
    apiAt label dir = do
      modules <- packageModules dir
      when (null modules) $
        failDiff (label ++ " has no modules: a package's modules are at the root of its Go module, Data/Foo.hgo for Data.Foo")
      result <- packageSearchPath dir >>= \path -> interfacesOf path modules
      case result of
        Left err -> quoteSource err >>= \e -> failDiff (label ++ " does not compile:\n" ++ e)
        Right units -> pure (apiOf modules units)

-- | Writes the reference of the Prelude and the library into a directory,
-- removing the Markdown files there that are not part of it.
doc :: FilePath -> IO ()
doc dir = do
  result <- libraryInterfaces
  case result of
    Left err -> hPutStrLn stderr err >> exitFailure
    Right units -> do
      let files = documentLibrary units
      createDirectoryIfMissing True dir
      old <- listDirectory dir
      mapM_ (\f -> removeFile (dir </> f)) [f | f <- old, takeExtension f == ".md", f `notElem` map fst files]
      mapM_ (\(f, text) -> writeFile (dir </> f) text) files

-- | hago api: each module asked for, and where each name is. A module is of
-- the library, of the program or of a package; a name alone is looked for in
-- the library, and one with its module in that module.
api :: SearchPath -> [String] -> IO ()
api path names = do
  library <- libraryInterfaces >>= either failApi pure
  let here = path {spDirs = "." : spDirs path}
      libraryHas m = any (\(n, _, _, _) -> n == m) library
      unitsOf m = if libraryHas m then pure (Right library) else interfacesOf here [m]
      named x wanted units = case lookUp x wanted units of
        [] -> Left ("nothing is named " ++ x)
        ls -> Right ls
      -- what is wrong with a module, or that there is none
      wrong n e = if "<modules>" `isPrefixOf` e then pure (Left ("there is no module " ++ n ++ ", here, in the library or in a package of go.mod")) else Left <$> quoteSource e
  shown <- forM names $ \n -> if not (any isUpper (take 1 n)) then pure (named n (const True) library) else unitsOf n >>= \case
    Right units -> pure (Right (signatures [n] units))
    -- a constructor or a type, or a name in its module
    Left e -> case splitQual n of
      (Just m, x) -> unitsOf m >>= either (const (wrong m e)) (pure . named x (== m))
      _ -> either (const (wrong n e)) (pure . Right) (named n (const True) library)
  putStr (unlines (intercalate [""] [ls | Right ls <- shown]))
  hFlush stdout
  mapM_ reportError [e | Left e <- shown]
  when (or [True | Left _ <- shown]) exitFailure
  where
    failApi e = reportError e >> exitFailure

-- | hago verify: what is done after each change, in one command. It stops at
-- the first part that finds something wrong, and says little when nothing is:
-- whoever runs it, above all an agent, reads all that it prints.
verify :: [FilePath] -> [FilePath] -> Maybe FilePath -> IO ()
verify dirs paths out = do
  found <- forM given $ \p -> Test.filesUnder ((== ".hgo") . takeExtension) p >>= maybe (failVerify (p ++ ": no such file or directory")) pure
  let files = nub (concat found)
  when (null files) (failVerify ("there are no .hgo files in " ++ unwords given))
  changed <- filterM layOut files
  when (not (null changed)) (putStrLn ("laid out " ++ intercalate ", " changed))
  errors <- checkFiles (searchPath dirs . takeDirectory) files
  when (not (null errors)) (reportError (intercalate "\n\n" errors) >> exitFailure)
  putStrLn ("checked " ++ show (length files) ++ (if length files == 1 then " file" else " files"))
  hFlush stdout
  programs <- filterM (fmap isProgram . readFile) files
  -- the program is built while the tests run, beside where it goes, and put
  -- there only if they pass
  building <- case (out, programs) of
    (Nothing, _) -> pure Nothing
    (Just o, [file]) -> do
      exe <- makeAbsolute o
      path <- searchPath dirs (takeDirectory file)
      let partial = exe ++ ".building"
      done <- newEmptyMVar
      _ <- forkIO (try (withTemporary "hago-build-" (\dir -> executable ToKeep path file dir partial)) >>= putMVar done)
      pure (Just (o, exe, partial, takeMVar done >>= either exitCodeOf pure))
    (Just _, []) -> failVerify "-o builds a program, and there is none here: one is a file whose module is Main"
    (Just _, several) -> failVerify ("-o builds one program, and here are several: " ++ intercalate ", " several ++ "; name its file, and build it with hago build")
  let tests = filter Test.isTestFile files
  tested <- if null tests then putStrLn "no tests" >> pure ExitSuccess else
    Test.runTests (Test.Options Test.Tests dirs Nothing Nothing Nothing tests True)
  case building of
    Nothing -> exitWith tested
    Just (o, exe, partial, wait) -> do
      built <- wait
      case (tested, built) of
        (ExitSuccess, ExitSuccess) -> renameFile partial exe >> putStrLn ("built " ++ o)
        _ -> removeIfThere partial >> exitWith (if tested /= ExitSuccess then tested else built)
  where
    exitCodeOf :: SomeException -> IO ExitCode
    exitCodeOf e = maybe (throwIO e) pure (fromException e)
    removeIfThere f = doesFileExist f >>= \there -> when there (removeFile f)
    given = if null paths then ["."] else paths
    failVerify msg = reportError ("hago verify: " ++ msg) >> exitFailure
    isProgram src = either (const False) ((== "Main") . modName) (parseModule "" src)
    -- whether it was changed; one that does not parse is left for the check
    layOut file = do
      src <- readFile file
      case format file src of
        Right new | new /= src -> length src `seq` writeFile file new >> pure True
        _ -> pure False

-- | Formats files in place, or with --check says which are not formatted.
-- Fails if a file does not parse, or is not formatted when checking.
fmt :: Bool -> [FilePath] -> IO ()
fmt checking files = do
  results <- mapM one files
  if and results then pure () else exitFailure
  where
    one file = do
      src <- readFile file
      case format file src of
        Left err -> quoteSource err >>= reportError >> pure False
        Right out
          | out == src -> pure True
          | checking -> putStrLn (file ++ ": not formatted") >> pure False
          | otherwise -> length src `seq` writeFile file out >> pure True

-- | Compiles a program to Go, laid out as gofmt does if it is there.
build :: SearchPath -> FilePath -> FilePath -> IO ()
build path file out = do
  go <- checked path file >>= goOf
  _ <- writeOut out go (layOut =<< findExecutable "gofmt")
  pure ()
  where
    layOut = \case
      Just _ -> do
        (code, _, err) <- readProcessWithExitCode "gofmt" ["-w", out] ""
        case code of
          ExitSuccess -> pure ()
          ExitFailure _ -> do
            hPutStrLn stderr ("hago produced Go that does not parse (a compiler bug):\n" ++ err)
            exitFailure
      Nothing -> pure ()

-- | A program with its modules checked, or its errors, which end hago.
checked :: SearchPath -> FilePath -> IO Compiled
checked path file = compileFile path file >>= orFail

-- | The Go of a program.
goOf :: Compiled -> IO GoSource
goOf compiled = coGo compiled >>= orFail

orFail :: Either String a -> IO a
orFail = either (\err -> reportError err >> exitFailure) pure

-- | Writes a program's Go, lays it out, and gives it, without the files it
-- embeds.
writeOut :: FilePath -> GoSource -> IO () -> IO B.ByteString
writeOut out go layOut = do
  written <- try (writeGo out go layOut)
  case written of
    Right laidOut -> pure laidOut
    -- one it embeds, which was there when it was looked for
    Left e | Just f <- ioeGetFileName e, f /= out -> reportError ("cannot read " ++ f ++ ", a file the program embeds: " ++ ioeGetErrorString e) >> exitFailure
    Left e -> do
      let dir = takeDirectory out
      there <- doesDirectoryExist dir
      isDir <- doesDirectoryExist out
      reportError ("cannot write " ++ out ++ ": " ++ (if isDir then "it is a directory" else if there then ioeGetErrorString e else "there is no directory " ++ dir))
      exitFailure

