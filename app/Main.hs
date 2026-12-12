{-# LANGUAGE LambdaCase #-}
-- | The hago command line.
module Main (main) where

import Hago.Diff (apiOf, packageModules, report, verdict)
import Hago.Doc (documentLibrary)
import Hago.Driver (SearchPath, checkFile, compileFile, goModRoot, interfacesOf, libraryInterfaces, packageSearchPath, quoteSource, reportError, searchPath)
import Hago.Format (format)
import Hago.Repl (repl)
import Control.Exception (finally)
import Control.Monad (filterM, when)
import Data.Char (isAlphaNum, isSpace)
import Data.List (dropWhileEnd, isPrefixOf, nub)
import Data.Maybe (fromMaybe, listToMaybe)
import System.Directory (createDirectoryIfMissing, doesDirectoryExist, doesFileExist, findExecutable, getCurrentDirectory, getTemporaryDirectory, listDirectory, makeAbsolute, removeDirectoryRecursive, removeFile)
import System.Environment (getArgs)
import System.Exit
import System.FilePath (takeBaseName, takeDirectory, takeExtension, (<.>), (</>))
import System.IO
import System.Process (CreateProcess (..), getCurrentPid, proc, rawSystem, readCreateProcessWithExitCode, readProcessWithExitCode, waitForProcess, withCreateProcess)

usage :: String
usage = unlines
  [ "usage: hago build [-i DIR]... FILE.hgo [-o OUT.go]   compile to Go"
  , "       hago run [-i DIR]... FILE.hgo [ARGS...]       compile and run, with the arguments given"
  , "       hago check [-i DIR]... FILE.hgo               type check a program or a module, without making Go"
  , "       hago doc [-o DIR]                             write the standard library's reference (to docs/library)"
  , "       hago fmt [--check] FILE.hgo...                normalise whitespace in place, or say which files need it"
  , "       hago diff OLD [NEW]                           what changed in a package's API since OLD, and the version"
  , "                                                     it needs (git tags or directories; NEW is the working tree"
  , "                                                     if not given)"
  , "       hago repl [-i DIR]... [FILE.hgo]              evaluate expressions as they are typed"
  , ""
  , "Modules are looked for next to FILE, then in each -i DIR, then in the directories"
  , "of HAGO_PATH (separated by ':'), then in the standard library, then in the"
  , "packages the nearest go.mod above FILE requires (go get them). hago run builds the"
  , "program in the Go module of that go.mod, if there is one; a program that imports"
  , "Go packages outside Go's standard library needs one." ]

main :: IO ()
main = getArgs >>= \args -> case args of
  -- asked for: the usage on stdout, and success
  _ | wantsHelp args -> putStr usage
  -- an option no command has, which would be taken for a file
  _ | cmd : rest <- args, bad : _ <- [a | a <- ours cmd rest, "-" `isPrefixOf` a, a `notElem` ["-i", "-o", "--check"]] ->
        hPutStrLn stderr ("hago " ++ cmd ++ ": unknown option " ++ bad) >> hPutStr stderr usage >> exitFailure
  -- a file that is not there, said so before anything reads it
  cmd : rest | missing@(_ : _) <- filesOf cmd rest -> do
    absent <- filterM (fmap not . doesFileExist) missing
    case absent of
      f : _ -> hPutStrLn stderr (f ++ ": no such file") >> exitFailure
      [] -> dispatch args
  _ -> dispatch args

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
  _ -> []
  where
    withoutOut = \case
      "-o" : _ : more -> withoutOut more
      a : more -> a : withoutOut more
      [] -> []

dispatch :: [String] -> IO ()
dispatch args = case args of
  "build" : rest | (dirs, [file]) <- includes rest -> withPath dirs file $ \path -> build path file (takeBaseName file ++ ".go") >> pure ()
  "build" : rest | (dirs, [file, "-o", out]) <- includes rest -> withPath dirs file $ \path -> build path file out >> pure ()
  "run" : rest | (dirs, file : progArgs) <- leadingIncludes rest, not ("-" `isPrefixOf` file) -> withPath dirs file $ \path -> run path file progArgs
  "check" : rest | (dirs, [file]) <- includes rest -> withPath dirs file $ \path -> checkFile path file >>= either (\err -> reportError err >> exitFailure) pure
  ["doc"] -> doc ("docs" </> "library")
  ["doc", "-o", dir] -> doc dir
  "fmt" : "--check" : files@(_ : _) -> fmt True files
  "fmt" : files@(_ : _) -> fmt False files
  "repl" : rest | (dirs, file) <- includes rest, length file <= 1 -> withPath dirs (fromMaybe "." (listToMaybe file)) $ \path -> repl path (listToMaybe file)
  ["diff", old] -> diff old Nothing
  ["diff", old, new] -> diff old (Just new)
  _ -> hPutStr stderr usage >> exitFailure
  where
    -- the packages are those of the go.mod above the file
    withPath dirs file k = searchPath dirs (takeDirectory file) >>= k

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

-- | Compiles and runs a program. With a go.mod above it, the Go is built in
-- that module, in a directory of its own at the module's root, so that what
-- the go.mod requires and replaces holds; without one, in a temporary
-- directory, which only Go's standard library can be built in.
run :: SearchPath -> FilePath -> [String] -> IO ()
run path file progArgs = do
  pid <- getCurrentPid
  modRoot <- makeAbsolute (takeDirectory file) >>= goModRoot
  dir <- case modRoot of
    Just root -> pure (root </> (".hago-run-" ++ show pid))
    Nothing -> (</> ("hago-run-" ++ show pid)) <$> getTemporaryDirectory
  let exe = dir </> takeBaseName file
  createDirectoryIfMissing True dir
  code <- (do
      out <- build path file (exe <.> "go")
      go <- readFile out
      case (modRoot, thirdParty go) of
        (Nothing, pkgs@(_ : _)) -> do
          hPutStr stderr $ unlines $
            [ file ++ " imports Go packages outside Go's standard library, so it needs a go.mod"
            , "next to it or above it, which says which versions to use:" ]
              ++ map ("  " ++) pkgs
              ++ [ "make one with, in " ++ takeDirectory file ++ ":"
                 , "  go mod init NAME"
                 , "  go get " ++ unwords pkgs ]
          pure (ExitFailure 1)
        _ -> do
          -- from the module's root, so that its go.mod is the one Go reads;
          -- without the symbol table and the debugger's information, which
          -- a program that is run and thrown away does not need (a failure
          -- still says where it was): a third smaller, and linked sooner
          built <- withCreateProcess (proc "go" ["build", "-ldflags=-s -w", "-o", exe, out]) {cwd = modRoot} (\_ _ _ h -> waitForProcess h)
          case built of
            ExitSuccess -> rawSystem exe progArgs
            failure -> pure failure)
    `finally` removeDirectoryRecursive dir
  exitWith code

-- | The packages a Go file imports from outside Go's standard library, whose
-- paths start with a domain (github.com/...): a standard one's first part has
-- no dot.
thirdParty :: String -> [String]
thirdParty go = nub [p | l <- importLines, Just p <- [quoted l], '.' `elem` takeWhile (/= '/') p]
  where
    importLines = takeWhile (/= ")") (drop 1 (dropWhile (/= "import (") (map trimSpace (lines go))))
    trimSpace = reverse . dropWhile (== ' ') . reverse . dropWhile (`elem` " \t")
    quoted l = case dropWhile (/= '"') l of
      '"' : more | (p, "\"") <- break (== '"') more -> Just p
      _ -> Nothing

-- | Compares the API of a package in two versions, each a directory or a
-- git tag (any revision git knows) of the repository of the Go module the
-- current directory is in, the working tree if there is no second one, and
-- says what changed and which bump of the version that asks for. It only
-- reports: it exits with 0 whatever changed.
diff :: String -> Maybe String -> IO ()
diff old new = do
  root <- getCurrentDirectory >>= goModRoot
  tmp <- getTemporaryDirectory
  pid <- getCurrentPid
  let work = tmp </> ("hago-diff-" ++ show pid)
      cleanup = doesDirectoryExist work >>= \e -> when e (removeDirectoryRecursive work)
  (do
      oldApi <- versionDir root work old >>= apiAt old
      newApi <- maybe (maybe noModule pure root) (versionDir root work) new >>= apiAt (fromMaybe "the working tree" new)
      modulePath <- maybe (pure Nothing) (fmap modulePathOf . readFile . (</> "go.mod")) root
      let (changes, bump) = report oldApi newApi
          tagOf v = do
            isDir <- doesDirectoryExist v
            pure (if isDir then Nothing else Just v)
      oldTag <- tagOf old
      newTag <- maybe (pure Nothing) tagOf new
      putStr (unlines (changes ++ [[] | not (null changes)] ++ verdict bump oldTag newTag modulePath)))
    `finally` cleanup
  where
    noModule = failWith "hago diff: there is no go.mod here or above, so no package to compare; run it in the package's directory, or give two directories"
    failWith msg = reportError msg >> exitFailure
    -- a directory, or the package's files at a git revision, taken out of
    -- the repository with git archive
    versionDir root work v = do
      isDir <- doesDirectoryExist v
      case (isDir, root) of
        (True, _) -> pure v
        (False, Nothing) -> failWith ("hago diff: " ++ v ++ " is not a directory, and there is no go.mod here or above to find the package's git repository by; run it in the package's directory")
        (False, Just r) -> do
          let dir = work </> map (\c -> if isAlphaNum c || c `elem` ".-_" then c else '_') v
          createDirectoryIfMissing True dir
          -- run in the package's directory, git archive takes only what is
          -- under it, at the archive's root
          (code, _, err) <- readCreateProcessWithExitCode (proc "git" ["archive", "--format=tar", "-o", dir <.> "tar", v]) {cwd = Just r} ""
          case code of
            ExitSuccess -> pure ()
            ExitFailure _ -> failWith ("hago diff: git has no version " ++ v ++ " of the package in " ++ r ++ " (git tag lists the versions there are; a version can also be a directory):\n" ++ trim err)
          (tarCode, _, tarErr) <- readProcessWithExitCode "tar" ["-xf", dir <.> "tar", "-C", dir] ""
          case tarCode of
            ExitSuccess -> pure dir
            ExitFailure _ -> failWith ("hago diff: tar could not unpack " ++ v ++ ":\n" ++ trim tarErr)
    -- the API of the package at a directory, with the packages its go.mod
    -- requires
    apiAt label dir = do
      modules <- packageModules dir
      when (null modules) $
        failWith ("hago diff: " ++ label ++ " has no modules: a package's modules are at the root of its Go module, Data/Foo.hgo for Data.Foo")
      result <- packageSearchPath dir >>= \path -> interfacesOf path modules
      case result of
        Left err -> quoteSource err >>= \e -> failWith ("hago diff: " ++ label ++ " does not compile:\n" ++ e)
        Right units -> pure (apiOf modules units)
    modulePathOf src = case [ws | l <- lines src, ws@("module" : _) <- [words l]] of
      (_ : p : _) : _ -> Just (filter (/= '"') p)
      _ -> Nothing
    trim = dropWhileEnd isSpace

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

build :: SearchPath -> FilePath -> FilePath -> IO FilePath
build path file out = do
  result <- compileFile path file
  case result of
    Left err -> reportError err >> exitFailure
    Right go -> do
      writeFile out go
      gofmt <- findExecutable "gofmt"
      case gofmt of
        Just _ -> do
          (code, _, err) <- readProcessWithExitCode "gofmt" ["-w", out] ""
          case code of
            ExitSuccess -> pure ()
            ExitFailure _ -> do
              hPutStrLn stderr ("hago produced Go that does not parse (a compiler bug):\n" ++ err)
              exitFailure
        Nothing -> pure ()
      pure out
