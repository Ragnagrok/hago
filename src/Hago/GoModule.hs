-- | The Go module a program is in: its go.mod, and hago_packages.go, the Go
-- file that shows Go what the module's .hgo files use.
--
-- go mod tidy keeps in go.mod what the module's Go files import, and the Go
-- that hago generates is not one of them. So hago lists what it would import
-- in a Go file of blank imports, as Go's tools.go convention does for tools,
-- under a build tag nobody sets: go mod tidy reads it, and nothing compiles
-- it. What the tidy needs (the requirements of those packages, their
-- checksums) Go then finds by itself.
module Hago.GoModule (goBuild, goBuildFast, goBuildParts, goSettings, tellOldGo, goModRoot, goPackageIn, modulePathOf, importsOutside, needsGoMod, keepInGoMod, removedByTidy) where

import Control.Exception (IOException, try)
import Control.Monad (filterM, unless, when)
import qualified Data.ByteString.Char8 as B
import Data.Char (isDigit)
import Data.List (intercalate, isInfixOf, isPrefixOf, isSuffixOf, nub, partition, sort, sortOn, stripPrefix)
import Data.Maybe (fromMaybe, listToMaybe, mapMaybe)
import System.Directory (createDirectoryIfMissing, doesDirectoryExist, doesFileExist, listDirectory, makeRelativeToCurrentDirectory, renameFile)
import System.FilePath (takeDirectory, takeFileName, (</>))
import System.Environment (getEnvironment, lookupEnv)
import System.Exit (ExitCode (..))
import System.IO (hIsEOF, hPutStrLn, stderr)
import System.Process (CreateProcess (..), StdStream (..), getCurrentPid, proc, readCreateProcessWithExitCode, waitForProcess, withCreateProcess)
import Hago.Cache (cacheDirectory)
import Hago.Files (appendFiles)
import Hago.Parts (Pieces, worthParts, partsDirectory, partsOf)
import Hago.Profile (callProfile)

-- | The directory of the nearest go.mod at or above a directory.
goModRoot :: FilePath -> IO (Maybe FilePath)
goModRoot dir = do
  here <- doesFileExist (dir </> "go.mod")
  if here
    then pure (Just dir)
    else if takeDirectory dir == dir then pure Nothing else goModRoot (takeDirectory dir)

-- | The module path a go.mod declares.
modulePathOf :: String -> Maybe String
modulePathOf src = listToMaybe [unquoted p | l <- lines src, "module" : p : _ <- [words l]]

-- | The paths of the modules a go.mod requires, directly or not.
requiredBy :: String -> [String]
requiredBy = outside . map (words . withoutComment) . lines
  where
    outside = \ls -> case ls of
      ["require", "("] : more -> inside more
      ("require" : p : _) : more -> unquoted p : outside more
      _ : more -> outside more
      [] -> []
    inside ls = case ls of
      [")"] : more -> outside more
      (p : _) : more -> unquoted p : inside more
      [] : more -> inside more
      [] -> []
    withoutComment l = case l of
      '/' : '/' : _ -> ""
      c : more -> c : withoutComment more
      [] -> ""

unquoted :: String -> String
unquoted = filter (/= '"')

-- | Whether a Go package is from outside Go's standard library, so that a
-- go.mod has to say which version: its path starts with a domain
-- (github.com/...), and a standard one's first part has no dot.
thirdParty :: String -> Bool
thirdParty p = '.' `elem` takeWhile (/= '/') p

-- | The packages a Go file that hago generated imports from outside Go's
-- standard library.
importsOutside :: B.ByteString -> [String]
importsOutside go = nub [p | l <- importLines, Just p <- [quoted l], thirdParty p]
  where
    importLines = takeWhile (/= ")") (drop 1 (dropWhile (/= "import (") (map (trimSpace . B.unpack) (B.lines go))))
    trimSpace = reverse . dropWhile (== ' ') . reverse . dropWhile (`elem` " \t")
    quoted l = case dropWhile (/= '"') l of
      '"' : more | (p, "\"") <- break (== '"') more -> Just p
      _ -> Nothing

-- | What to do about a program that imports Go packages from outside Go's
-- standard library without a go.mod.
needsGoMod :: String -> FilePath -> [String] -> String
needsGoMod what dir pkgs = intercalate "\n" $
  [ what ++ " imports Go packages outside Go's standard library, so it needs a go.mod"
  , "next to it or above it, which says which versions to use:" ]
    ++ map ("  " ++) pkgs
    ++ [ "make one with, in " ++ dir ++ ":"
       , "  go mod init NAME"
       , "  go get " ++ unwords pkgs ]

-- * hago_packages.go

packagesFile :: FilePath
packagesFile = "hago_packages.go"

-- | What hago_packages.go lists: the Go packages it imports, and the modules
-- that have no Go package to import, which it can only name.
data Listed = Listed {lsImports :: [String], lsWithout :: [String]}

readListed :: FilePath -> IO Listed
readListed root = do
  r <- try (readFile (root </> packagesFile) >>= \t -> length t `seq` pure t) :: IO (Either IOException String)
  let ls = either (const []) (map (dropWhile (`elem` " \t")) . lines) r
  pure (Listed [takeWhile (/= '"') p | l <- ls, Just p <- [stripPrefix "_ \"" l]]
               [takeWhile (/= ' ') m | l <- ls, Just m <- [stripPrefix "// " l], withoutGo `isSuffixOf` m])

withoutGo :: String
withoutGo = " has no Go package, so go mod tidy removes it: go get it again"

rendered :: Listed -> String
rendered (Listed imports without) = unlines $
  [ "// The Go packages that this module's .hgo files use, for go mod tidy, which"
  , "// does not see the Go that hago generates. Nothing compiles this file. hago"
  , "// adds what is missing from it; to stop using a package, delete its line."
  , ""
  , "//go:build hago_packages"
  , ""
  , "package main" ]
    ++ (if null imports then [] else ["", "import ("] ++ ["\t_ \"" ++ p ++ "\"" | p <- sort imports] ++ [")"])
    ++ (if null without then [] else "" : ["// " ++ m ++ withoutGo | m <- sort without])

-- | Adds to the hago_packages.go at a module's root what a program uses and
-- it does not have: the Go packages its modules import, and for each package
-- of Hago modules it uses (its module path and directory) that none of those
-- is in, one Go package of it, since go.mod keeps a module for its packages.
-- What was listed for other programs of the module stays, unless go.mod no
-- longer requires it or its module no longer has it. Gives what to say about
-- it, if the file was written.
keepInGoMod :: FilePath -> [(String, FilePath)] -> [String] -> IO (Maybe String)
keepInGoMod root packages imported
  | null packages && null used = pure Nothing
  | otherwise = do
      goMod <- readFile (root </> "go.mod")
      old <- readListed root
      let modules = nub (map fst packages ++ requiredBy goMod)
          own = maybe [] pure (modulePathOf goMod)
          moduleOf p = listToMaybe (sortOn (negate . length) [m | m <- own ++ modules, p == m || (m ++ "/") `isPrefixOf` p])
          needed = [p | p <- used, maybe True (`notElem` own) (moduleOf p)]
          stillThere p = case moduleOf p of
            Nothing -> pure False
            Just m -> maybe (pure True) (\dir -> hasGo (dir </> drop (length m + 1) p)) (lookup m packages)
      kept <- filterM stillThere (filter (`notElem` needed) (lsImports old))
      let covered = mapMaybe moduleOf (needed ++ kept)
      found <- mapM (\(m, dir) -> (,) m <$> goPackageIn dir) [k | k@(m, _) <- packages, m `notElem` covered]
      let (with, without) = partition ((/= Nothing) . snd) found
          imports = needed ++ [if null sub then m else m ++ "/" ++ sub | (m, Just sub) <- with]
          new = Listed (filter (`notElem` lsImports old) imports) (filter (`notElem` lsWithout old) (map fst without))
          listed = Listed (nub (imports ++ kept))
                     [m | m <- nub (map fst without ++ lsWithout old), m `notElem` covered, m `notElem` map fst with]
      if null (lsImports new) && null (lsWithout new) then pure Nothing else do
        written <- try (replace (rendered listed)) :: IO (Either IOException ())
        shown <- makeRelativeToCurrentDirectory (root </> packagesFile)
        -- a module that cannot be written is not one go mod tidy can change
        pure (either (const Nothing) (const (Just (said shown new))) written)
  where
    used = nub (filter thirdParty imported)
    -- whole or not at all, if two run at once
    replace text = do
      pid <- getCurrentPid
      let tmp = root </> ("." ++ packagesFile ++ "-" ++ show pid)
      writeFile tmp text
      renameFile tmp (root </> packagesFile)
    said file (Listed imports without) = intercalate "\n" $
      [ "hago: wrote " ++ file ++ ", so that go mod tidy keeps " ++ intercalate " and " imports ++ " in go.mod; commit it" | not (null imports) ]
        ++ [ "hago: go mod tidy removes " ++ m ++ " from go.mod, since it has no Go package: go get it again after that (with a Go file in it, as a doc.go, it would stay)" | m <- without ]

-- | Whether a directory has a Go package.
hasGo :: FilePath -> IO Bool
hasGo dir = do
  r <- try (listDirectory dir) :: IO (Either IOException [FilePath])
  pure (any (\f -> ".go" `isSuffixOf` f && not ("_test.go" `isSuffixOf` f) && take 1 f `notElem` [".", "_"]) (either (const []) id r))

-- | The directory of a Go package in a module, from its root, which comes
-- first (it is ""), then the least deep. Those Go does not look in, or that
-- another module cannot import, are left out.
goPackageIn :: FilePath -> IO (Maybe FilePath)
goPackageIn root = go [""]
  where
    go [] = pure Nothing
    go level = do
      here <- filterM (hasGo . (root </>)) level
      case here of
        d : _ -> pure (Just d)
        [] -> concat <$> mapM below level >>= go
    below d = do
      names <- sort <$> listDirectory (root </> d)
      filterM isPackageDir [if null d then n else d ++ "/" ++ n | n <- names, take 1 n `notElem` [".", "_"], n `notElem` ["internal", "vendor", "testdata"]]
    isPackageDir d = do
      isDir <- doesDirectoryExist (root </> d)
      nested <- doesFileExist (root </> d </> "go.mod")
      pure (isDir && not nested)

-- | The modules hago_packages.go names as having no Go package that are not
-- among the ones go.mod requires now: what go mod tidy removed.
removedByTidy :: FilePath -> [String] -> IO [String]
removedByTidy root required = filter (`notElem` required) . lsWithout <$> readListed root

-- | The go build of a program's Go file (by its absolute path) into exe, with
-- the flags given. With a Go module, whose root is given, it is built in it, so
-- that what its go.mod requires and replaces holds and its own Go packages are
-- found; but the file stays where it is, and an overlay, written next to it,
-- shows it to go as if it were in the module, where nothing is written,
-- whatever becomes of hago.
goBuild :: Maybe FilePath -> FilePath -> FilePath -> [String] -> IO CreateProcess
goBuild root file exe flags = case root of
  Nothing -> pure (go [file])
  Just _ -> do
    writeFile overlay ("{\"Replace\": {" ++ json shown ++ ": " ++ json file ++ "}}")
    pure (go ["-overlay", overlay, shown]) {cwd = root}
  where
    -- without the symbol table and the debugger's information, which a
    -- program that is run and thrown away does not need (a failure still
    -- says where it was): a third smaller, and linked sooner
    go args = proc "go" (["build", "-ldflags=-s -w"] ++ flags ++ ["-o", exe] ++ args)
    overlay = takeDirectory file </> "overlay.json"
    -- relative, as go may know the module's root by another name than hago,
    -- through a symbolic link
    shown = ".hago" </> takeFileName file

-- | Builds a program in parts (see 'Hago.Parts') into exe, with the flags
-- given for go build, and those for Go's compiler, in a directory where its
-- files go. As 'goBuild', it shows the parts to go as if they were in the
-- module, or in one in the cache if there is none, always in the same place:
-- it is one of the things that go looks at to know a package it has compiled.
--
-- False if it is not worth it, which HAGO_PARTS=always and never decide
-- instead (always, in small pieces, which is how check.sh tries them), or if it cannot be, with nothing said: then the program is built
-- as one, and what is wrong with it is said of that.
goBuildParts :: Maybe FilePath -> FilePath -> Pieces -> [(String, FilePath)] -> FilePath -> [String] -> IO Bool
goBuildParts root dir pieces files exe compilerFlags = do
  cache <- cacheDirectory
  goflags <- fromMaybe "" <$> lookupEnv "GOFLAGS"
  asked <- lookupEnv "HAGO_PARTS"
  case (root, cache) of
    _ | "-mod" `isInfixOf` goflags || "gcflags" `isInfixOf` goflags -> pure False
      | asked == Just "never" || asked /= Just "always" && not (worthParts pieces) -> pure False
    (Just r, _) -> do
      -- go would write in go.mod what it finds missing there, which does not
      -- matter to a program in one file: it does in a copy
      vendored <- doesDirectoryExist (r </> "vendor")
      path <- modulePathOf <$> readFile (r </> "go.mod")
      sums <- doesFileExist (r </> "go.sum")
      B.readFile (r </> "go.mod") >>= B.writeFile (dir </> "go.mod")
      when sums (B.readFile (r </> "go.sum") >>= B.writeFile (dir </> "go.sum"))
      maybe (pure False) (\p -> if vendored then pure False else build asked r p ["-mod=mod", "-modfile=" ++ dir </> "go.mod"] []) path
    (Nothing, Just c) -> do
      let here = c </> "parts"
      createDirectoryIfMissing True here
      writeFile (dir </> "go.mod") "module program\n\ngo 1.27\n"
      build asked here "program" [] [("GOWORK", "off")]
    _ -> pure False
  where
    build asked r path more vars = do
      vars0 <- getEnvironment
      let prefix = path ++ "/" ++ partsDirectory
          parts = partsOf (if asked == Just "always" then 2000 else 200000) prefix pieces
          place f = dir </> partsDirectory </> f
      mapM_ (\(f, text) -> createDirectoryIfMissing True (takeDirectory (place f)) >> B.writeFile (place f) text) parts
      unless (null files) $ do
        writeFile (place "rt/files.go") "package rt\n"
        appendFiles (place "rt/files.go") [("X" ++ v, f) | (v, f) <- files]
      let shown = [(partsDirectory </> f, place f) | f <- map fst parts ++ ["rt/files.go" | not (null files)]] ++ [("go.mod", dir </> "go.mod") | Nothing <- [root]]
          args = ["build", "-ldflags=-s -w", "-buildvcs=false", "-overlay", dir </> "parts.json"] ++ more
            ++ ["-gcflags=" ++ prefix ++ "/...=" ++ unwords (withoutDebugger : ("-d=" ++ withoutClosures) : compilerFlags)] ++ ["-o", exe, "./" ++ partsDirectory ++ "/main"]
      writeFile (dir </> "parts.json") ("{\"Replace\": {" ++ intercalate ", " [json f ++ ": " ++ json at | (f, at) <- shown] ++ "}}")
      (code, _, err) <- readCreateProcessWithExitCode ((proc "go" args) {cwd = Just r, env = Just (vars ++ [v | v <- vars0, fst v `notElem` map fst vars])}) ""
      when (code /= ExitSuccess && asked == Just "always") (hPutStrLn stderr err)
      pure (code == ExitSuccess)

-- | For Go's compiler not to copy a function that has others inside into its
-- callers, since it compiles those again for each copy, and for the copies
-- inside the copies: of the 90,000 of a big program in a monad of
-- functions it made 200,000, in twice the time. A small program goes up to
-- a quarter slower without it, and has it.
withoutClosures :: String
withoutClosures = "inlfuncswithclosures=0"

-- | For Go's compiler not to make what a debugger needs, which the linker
-- would leave out (see 'goBuild'): an eighth of the time of a big program,
-- and a quarter of what Go keeps of it in its cache. A failure still says
-- where it was.
withoutDebugger :: String
withoutDebugger = "-dwarf=false"

-- | A string of JSON.
json :: String -> String
json str = "\"" ++ concatMap (\c -> if c `elem` ("\"\\" :: String) then ['\\', c] else [c]) str ++ "\""

-- | What the executable that go makes of a Go file depends on besides the
-- file, if it uses only Go's standard library: go's version and its
-- settings. Nothing if a go.mod or a go.work here says more.
goSettings :: IO (Maybe String)
goSettings = do
  r <- try (readCreateProcessWithExitCode (proc "go" ("env" : names)) "") :: IO (Either IOException (ExitCode, String, String))
  pure $ case r of
    Right (ExitSuccess, out, _) | mod' : work : _ <- lines out, mod' `elem` ["", "/dev/null", "NUL"], work `elem` ["", "off"] -> Just out
    _ -> Nothing
  where
    names = ["GOMOD", "GOWORK", "GOVERSION", "GOROOT", "GOFLAGS", "GOEXPERIMENT", "GODEBUG", "GOOS", "GOARCH", "GO386", "GOAMD64", "GOARM", "GOARM64", "GOMIPS", "GOMIPS64", "GOPPC64", "GORISCV64", "GOWASM", "GOFIPS140"
      , "CGO_ENABLED", "CC", "CXX", "CGO_CFLAGS", "CGO_CPPFLAGS", "CGO_CXXFLAGS", "CGO_LDFLAGS"]

-- | After go has refused a program: says so if it is older than what Hago
-- needs, since then its own message is about something that it does not have.
tellOldGo :: IO ()
tellOldGo = do
  r <- try (readCreateProcessWithExitCode (proc "go" ["env", "GOVERSION"]) "") :: IO (Either IOException (ExitCode, String, String))
  case r of
    Right (ExitSuccess, out, _) | Just v <- stripPrefix "go1." (filter (/= '\n') out), minor@(_ : _) <- takeWhile isDigit v, read minor < (27 :: Int) ->
      hPutStrLn stderr ("hago: this is Go 1." ++ v ++ ", and Hago needs Go 1.27 or later, from go.dev/dl")
    _ -> pure ()

-- | Builds a program's Go file as 'goBuild', with Go's messages on stderr as
-- they come, optimised for a profile: the one given, as go build's -pgo, or
-- the one hago makes of the program (see 'callProfile'), which only the
-- program is compiled with. With -pgo, Go's libraries are too, which takes
-- it half a minute the first time. In a big program Go copies less (see
-- 'withoutClosures').
--
-- The form of hago's profile is Go's own, which another version may change:
-- then the program is built again without it.
goBuildFast :: Maybe FilePath -> [String] -> FilePath -> B.ByteString -> FilePath -> Maybe FilePath -> IO ExitCode
goBuildFast root own file go exe given = do
  goflags <- fromMaybe "" <$> lookupEnv "GOFLAGS"
  let calls = takeDirectory file </> "calls.pgo"
      build flags = goBuild root file exe (own ++ flags) >>= \command ->
        withCreateProcess command {std_err = CreatePipe} $ \_ _ err h -> do
          told <- maybe (pure False) (echoing False) err
          (,) told <$> waitForProcess h
  case given of
    Just profile -> snd <$> build ["-pgo=" ++ profile]
    -- flags of the user's for the compiler, which ours would be in place of
    Nothing | "gcflags" `isInfixOf` goflags || '\'' `elem` calls -> snd <$> build []
    Nothing -> do
      B.writeFile calls (callProfile go)
      -- the threshold first, since go refuses flags that start with a quote
      (told, code) <- build ["-gcflags=-d=pgoinlinecdfthreshold=100" ++ concat ["," ++ withoutClosures | B.length go > 1000000] ++ " " ++ withoutDebugger ++ " '-pgoprofile=" ++ calls ++ "'"]
      if code == ExitSuccess || not told then pure code else do
        hPutStrLn stderr "hago: this version of go does not take the profile hago makes; building without it"
        snd <$> build []
  where
    -- whether a message was about the profile
    echoing told err = hIsEOF err >>= \end ->
      if end then pure told else do
        l <- B.hGetLine err
        B.hPutStrLn stderr l
        echoing (told || any (`B.isInfixOf` l) (map B.pack ["PGO", "pgoprofile", "pgoinline", "inlfuncswithclosures", "preprocessed profile"])) err
