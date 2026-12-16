{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE TemplateHaskell #-}

-- | From a source file to Go source: loading modules, renaming, type
-- synonyms, deriving, type checking, specialisation, newtype erasure, code
-- generation.
module Hago.Driver (Virtual, SearchPath (..), Package (..), compileFile, checkFile, reportError, checkProgram, checkProgramExports, generateProgram, noLines, quoteSource, quoteIn, libraryInterfaces, interfacesOf, searchPath, packageSearchPath) where

import Control.Applicative ((<|>))
import Control.Exception (IOException, try)
import Control.Monad (filterM, foldM, when)
import Data.Char (isAlphaNum, isDigit, isSpace, isUpper)
import Data.List (dropWhileEnd, intercalate, isPrefixOf, nub, stripPrefix)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.Maybe (listToMaybe, mapMaybe)
import qualified Data.Map as M
import qualified Data.Set as S
import Hago.CodeGen (Lines (..), Runtime (..), RuntimePart (..), generate, noLines, symbolPackage)
import Hago.Derive (expandDeriving)
import Hago.Embed (embedFile)
import Hago.Expand (expandSynonyms, synonymsOf)
import Hago.GoModule (goModRoot, keepInGoMod, removedByTidy)
import Hago.Inline (inlineSmall)
import Hago.Tail (endless, tailBools)
import Hago.Lift (floatStatics, liftLocals, uniqueBinders)
import Hago.Newtype (eraseNewtypes)
import Hago.Parser (fixityConflict, fixitiesOf, parseModule, resolveFixity)
import Hago.Cache
import Hago.Rename (Renamed (..), Table (..), renameModule)
import Hago.Sink (sinkLocals)
import Hago.Eta (etaValues)
import Hago.Specialize (endlessTypes, specialize)
import Hago.Syntax
import Hago.Typecheck (Checked (..), instanceText, overlappingHeads, programOf, typecheckModule)
import Hago.Core (ClassInfo (..), Program, TopBind (..), reachableFromMain)
import Hago.TcMonad (InstHead (..))
import System.Directory (canonicalizePath, doesFileExist, getCurrentDirectory, makeAbsolute)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import qualified System.Process as P
import System.IO (hIsTerminalDevice, hPutStrLn, stderr)
import System.FilePath (joinPath, splitDirectories, splitSearchPath, takeDirectory, takeFileName, (<.>), (</>))

preludeSource :: String
preludeSource = $(embedFile "prelude/Prelude.hgo")

-- | The standard library, compiled into hago: a program's own module of the
-- same name comes first.
libraryModules :: M.Map Name String
libraryModules = M.fromList
  [ ("Data.Functor.Identity", $(embedFile "lib/Data/Functor/Identity.hgo"))
  , ("Data.Functor.Const", $(embedFile "lib/Data/Functor/Const.hgo"))
  , ("Control.Lens", $(embedFile "lib/Control/Lens.hgo"))
  , ("Control.Monad", $(embedFile "lib/Control/Monad.hgo"))
  , ("Control.Monad.Trans", $(embedFile "lib/Control/Monad/Trans.hgo"))
  , ("Control.Monad.State", $(embedFile "lib/Control/Monad/State.hgo"))
  , ("Control.Monad.Except", $(embedFile "lib/Control/Monad/Except.hgo"))
  , ("Control.Monad.Reader", $(embedFile "lib/Control/Monad/Reader.hgo"))
  , ("Control.Monad.Writer", $(embedFile "lib/Control/Monad/Writer.hgo"))
  , ("System.Environment", $(embedFile "lib/System/Environment.hgo"))
  , ("System.IO", $(embedFile "lib/System/IO.hgo"))
  , ("System.Exit", $(embedFile "lib/System/Exit.hgo"))
  , ("System.FilePath", $(embedFile "lib/System/FilePath.hgo"))
  , ("System.Directory", $(embedFile "lib/System/Directory.hgo"))
  , ("System.Random", $(embedFile "lib/System/Random.hgo"))
  , ("Control.Concurrent", $(embedFile "lib/Control/Concurrent.hgo"))
  , ("Control.Concurrent.Channel", $(embedFile "lib/Control/Concurrent/Channel.hgo"))
  , ("Control.Concurrent.Async", $(embedFile "lib/Control/Concurrent/Async.hgo"))
  , ("Control.Exception", $(embedFile "lib/Control/Exception.hgo"))
  , ("Control.Parallel", $(embedFile "lib/Control/Parallel.hgo"))
  , ("Data.Vector", $(embedFile "lib/Data/Vector.hgo"))
  , ("Data.ByteString", $(embedFile "lib/Data/ByteString.hgo"))
  , ("Data.ByteString.Binary", $(embedFile "lib/Data/ByteString/Binary.hgo"))
  , ("Data.Iter", $(embedFile "lib/Data/Iter.hgo"))
  , ("Data.Ratio", $(embedFile "lib/Data/Ratio.hgo"))
  , ("Numeric", $(embedFile "lib/Numeric.hgo"))
  , ("Debug.Trace", $(embedFile "lib/Debug/Trace.hgo"))
  , ("Debug.Profile", $(embedFile "lib/Debug/Profile.hgo"))
  , ("Data.Time", $(embedFile "lib/Data/Time.hgo"))
  , ("Text.Regex", $(embedFile "lib/Text/Regex.hgo"))
  , ("Text.Parser", $(embedFile "lib/Text/Parser.hgo"))
  , ("Text.Pretty", $(embedFile "lib/Text/Pretty.hgo"))
  , ("Test.QuickCheck", $(embedFile "lib/Test/QuickCheck.hgo"))
  , ("Data.String.Builder", $(embedFile "lib/Data/String/Builder.hgo"))
  , ("Crypto.Hash", $(embedFile "lib/Crypto/Hash.hgo"))
  , ("Data.Encoding", $(embedFile "lib/Data/Encoding.hgo"))
  , ("System.Process", $(embedFile "lib/System/Process.hgo"))
  , ("Network.HTTP", $(embedFile "lib/Network/HTTP.hgo"))
  , ("Data.String", $(embedFile "lib/Data/String.hgo"))
  , ("Data.Array", $(embedFile "lib/Data/Array.hgo"))
  , ("Data.Char", $(embedFile "lib/Data/Char.hgo"))
  , ("Data.Complex", $(embedFile "lib/Data/Complex.hgo"))
  , ("Data.Ix", $(embedFile "lib/Data/Ix.hgo"))
  , ("Data.Monoid", $(embedFile "lib/Data/Monoid.hgo"))
  , ("Control.Applicative", $(embedFile "lib/Control/Applicative.hgo"))
  , ("Data.Ord", $(embedFile "lib/Data/Ord.hgo"))
  , ("Data.List", $(embedFile "lib/Data/List.hgo"))
  , ("Data.Map", $(embedFile "lib/Data/Map.hgo"))
  , ("Data.Set", $(embedFile "lib/Data/Set.hgo"))
  , ("Control.Monad.ST.Unsafe", $(embedFile "lib/Control/Monad/ST/Unsafe.hgo"))
  , ("Control.Monad.ST", $(embedFile "lib/Control/Monad/ST.hgo"))
  , ("Data.IORef", $(embedFile "lib/Data/IORef.hgo"))
  , ("Data.STRef", $(embedFile "lib/Data/STRef.hgo"))
  , ("Data.Vector.Mutable", $(embedFile "lib/Data/Vector/Mutable.hgo"))
  , ("Data.HashTable", $(embedFile "lib/Data/HashTable.hgo"))
  , ("Data.Memo", $(embedFile "lib/Data/Memo.hgo"))
  , ("Data.Symbol", $(embedFile "lib/Data/Symbol.hgo"))
  , ("Data.Bits", $(embedFile "lib/Data/Bits.hgo"))
  , ("Data.Word", $(embedFile "lib/Data/Word.hgo"))
  , ("Data.Int", $(embedFile "lib/Data/Int.hgo"))
  , ("Data.Maybe", $(embedFile "lib/Data/Maybe.hgo"))
  , ("Data.IntMap", $(embedFile "lib/Data/IntMap.hgo"))
  , ("Data.IntMap.Strict", $(embedFile "lib/Data/IntMap/Strict.hgo"))
  , ("Data.Map.Strict", $(embedFile "lib/Data/Map/Strict.hgo"))
  , ("Data.Sequence", $(embedFile "lib/Data/Sequence.hgo"))
  , ("Data.Foldable", $(embedFile "lib/Data/Foldable.hgo")) ]

-- | The runtime copied into every program: runtime.go, and the thunks of
-- thunk_sequential.go, or concurrent.go for a program that starts goroutines.
runtimeSource :: Bool -> String
runtimeSource concurrent = body shared ++ body (if concurrent then conc else seqThunks)
  where
    body raw = unlines (drop 1 (dropWhile (not . ("// --- runtime ---" `isPrefixOf`)) (lines raw)))
    shared = $(embedFile "runtime/runtime.go")
    seqThunks = $(embedFile "runtime/thunk_sequential.go")
    conc = concurrentRuntime

concurrentRuntime :: String
concurrentRuntime = $(embedFile "runtime/concurrent.go")

-- | The runtime, with the parts a program gets only if it uses them.
runtime :: Runtime
runtime = Runtime
  { rtCore = runtimeSource
  , rtConcurrentSymbols = definedIn concurrentRuntime
  , rtParts = map part
      [ $(embedFile "runtime/lib_codec.go")
      , $(embedFile "runtime/lib_process.go")
      , $(embedFile "runtime/lib_http.go")
      , $(embedFile "runtime/lib_mutable.go")
      , $(embedFile "runtime/lib_bits.go")
      , $(embedFile "runtime/lib_exception.go")
      , $(embedFile "runtime/lib_files.go")
      , $(embedFile "runtime/lib_directory.go")
      , $(embedFile "runtime/lib_bytes.go")
      , $(embedFile "runtime/lib_binary.go")
      , $(embedFile "runtime/lib_numeric.go")
      , $(embedFile "runtime/lib_debug.go")
      , $(embedFile "runtime/lib_symbol.go")
      , $(embedFile "runtime/lib_memo.go") ]
  }
  where
    part src = RuntimePart (afterMarker src) (definedIn src) (importsOf src)
    afterMarker src = unlines (drop 1 (dropWhile (not . ("// --- runtime ---" `isPrefixOf`)) (lines src)))
    -- the lines of the import block, as "rt_http \"net/http\""
    importsOf src =
      [ unwords (words l) | l <- takeWhile (/= ")") (drop 1 (dropWhile (/= "import (") (lines src))) ]

-- | The functions, types and variables a part of the runtime defines.
definedIn :: String -> [String]
definedIn src =
  [ takeWhile (\c -> isAlphaNum c || c == '_') rest
  | l <- lines src
  , Just rest <- [fmap ("rt_" ++) (stripPrefix "func rt_" l <|> stripPrefix "type rt_" l <|> stripPrefix "var rt_" l)] ]

-- | Eq, Ord, Show, Bounded and Read for every size of tuple, written out as
-- Prelude source.
tupleInstances :: String
tupleInstances = unlines (concatMap instances [2 .. maxTuple])
  where
    instances n =
      let xs = ["x" ++ show i | i <- [1 .. n]]
          ys = ["y" ++ show i | i <- [1 .. n]]
          ts = ["t" ++ show i | i <- [1 .. n]]
          tuple vs = "(" ++ intercalate ", " vs ++ ")"
          ctx c = "(" ++ intercalate ", " [c ++ " " ++ t | t <- ts] ++ ")"
          chain op = foldr1 (\a b -> a ++ " " ++ op ++ " (" ++ b ++ ")")
       in [ ""
          , "instance " ++ ctx "Eq" ++ " => Eq " ++ tuple ts ++ " where"
          , "  " ++ tuple xs ++ " == " ++ tuple ys ++ " = " ++ chain "&&" (zipWith (\x y -> x ++ " == " ++ y) xs ys)
          , ""
          , "instance " ++ ctx "Ord" ++ " => Ord " ++ tuple ts ++ " where"
          , "  compare " ++ tuple xs ++ " " ++ tuple ys ++ " = " ++ chain "<>" (zipWith (\x y -> "compare " ++ x ++ " " ++ y) xs ys)
          , ""
          , "instance " ++ ctx "Show" ++ " => Show " ++ tuple ts ++ " where"
          , "  show " ++ tuple xs ++ " = \"(\" ++ " ++ intercalate " ++ \",\" ++ " ["show " ++ x | x <- xs] ++ " ++ \")\""
          , ""
          , "instance " ++ ctx "Bounded" ++ " => Bounded " ++ tuple ts ++ " where"
          , "  minBound = " ++ tuple (map (const "minBound") ts)
          , "  maxBound = " ++ tuple (map (const "maxBound") ts)
          , ""
          , "instance " ++ ctx "Read" ++ " => Read " ++ tuple ts ++ " where"
          , "  readsPrec = readParens (\\_ s0 -> do"
          , "    r0 <- expectToken \"(\" s0" ]
          ++ concat
            [ [ "    (" ++ x ++ ", s" ++ show i ++ ") <- readsPrec 0 r" ++ show (i - 1)
              , "    r" ++ show i ++ " <- expectToken \"" ++ (if i == n then ")" else ",") ++ "\" s" ++ show i ]
            | (i, x) <- zip [1 :: Int ..] xs ]
          ++ [ "    pure (" ++ tuple xs ++ ", r" ++ show n ++ "))" ]

-- | Compiles one module, given what its imports give.
compileModule :: Iface -> (FilePath, Module) -> Either String Iface
compileModule before (path, m) = do
  maybe (pure ()) Left (declaredTwice path (modDecls m))
  (renamed, rn, spelt, visibleFields) <- renameModule (ifRenamed before) m
  expanded <- expandSynonyms (ifSynonyms before) renamed
  decls <- expandDeriving (ifDatas before) expanded
  maybe (pure ()) Left (fixityConflict (ifFixities before) decls)
  checked <- typecheckModule (not (isLibraryFile path)) path (modName m) spelt visibleFields (ifChecked before) (resolveFixity (ifFixities before) decls)
  -- the types whose constructors the module exports, for deriving instance elsewhere
  let exported = maybe S.empty (S.fromList . M.elems . tVals) (M.lookup (modName m) (rnExports rn))
      datas = M.fromList [(ddName d, d) | DData d <- expanded, ddForeign d == Nothing, not (null (ddCons d)), and [S.member k exported | ConDecl k _ _ <- ddCons d]]
  pure (Iface rn (synonymsOf renamed) (fixitiesOf renamed) checked datas)

-- | A type or class declared twice in a module: the second would take the
-- place of the first.
declaredTwice :: FilePath -> [Decl] -> Maybe String
declaredTwice path ds = case [(n, [k | (n', k, _) <- named, n' == n], [l | (n', _, Just l) <- named, n' == n]) | (n, c) <- counts, c > 1] of
  (n, kinds, locs) : _ ->
    Just (maybe path showLoc (listToMaybe (drop 1 locs) <|> listToMaybe locs) ++ ": " ++ n ++ " is declared twice"
      ++ case nub kinds of
        [_] -> ""
        ks -> ", as " ++ intercalate " and as " ks)
  [] -> Nothing
  where
    named = [(ddName d, "a data type", Just (ddLoc d)) | DData d <- ds] ++ [(n, "a type synonym", Nothing) | DType n _ _ <- ds]
      ++ [(n, "a class", Nothing) | DClass _ n _ _ _ <- ds]
    counts = M.toList (M.fromListWith (+) [(n, 1 :: Int) | (n, _, _) <- named])

-- | A module to compile: its file, name, source, and, but for the Prelude,
-- which is parsed only when it has to be checked, its parse.
data Unit = Unit FilePath Name String (Maybe Module)

-- | Modules given as text instead of files, by name: the path their errors
-- name, and their source. A program's main module can be one of them.
type Virtual = M.Map Name (FilePath, String)

-- | Where modules are looked for, besides the main file's directory, which
-- comes first: directories, the first that has a module giving it, then the
-- standard library, then the packages, which must not both have it. The
-- packages are asked for the first time a module is in none of the others,
-- so a program that uses none does not call go, and then kept. With the
-- directory of the go.mod that requires them, if there is one, in whose Go
-- module the program is built.
data SearchPath = SearchPath {spDirs :: [FilePath], spPackages :: IO (Either String [Package]), spRoot :: Maybe FilePath}

-- | A Go module that a go.mod requires, directly or not, as a package of
-- Hago modules: its path, its path and version as go names them, and its directory,
-- in Go's module cache or where a replace directive points. Module A.B is
-- A/B.hgo at its root.
data Package = Package {pkgPath :: String, pkgName :: String, pkgDir :: FilePath}

-- | The search path of a program in a directory: the directories given
-- (hago's -i), then those of HAGO_PATH, separated as PATH's are, and the
-- packages of the nearest go.mod at or above the directory, if there is one.
-- Without a go.mod, go is never called.
searchPath :: [FilePath] -> FilePath -> IO SearchPath
searchPath given from = do
  env <- lookupEnv "HAGO_PATH"
  root <- makeAbsolute from >>= goModRoot
  packages <- once (maybe (pure (Right [])) packagesAt root)
  pure (SearchPath (given ++ filter (not . null) (maybe [] splitSearchPath env)) packages root)

-- | The search path of a package's own modules, at the root of its Go
-- module: that directory, and the packages its go.mod requires.
packageSearchPath :: FilePath -> IO SearchPath
packageSearchPath dir = do
  packages <- once (packagesAt dir)
  pure (SearchPath [dir] packages (Just dir))

noPackages :: IO (Either String [Package])
noPackages = pure (Right [])

-- | An action that runs the first time it is needed, and gives the same
-- after that.
once :: IO a -> IO (IO a)
once act = do
  kept <- newIORef Nothing
  pure (readIORef kept >>= maybe (act >>= \a -> writeIORef kept (Just a) >> pure a) pure)

-- | Every module the go.mod in a directory requires, directly or not, but
-- the directory's own: what go list -m all lists, downloaded first if the
-- module cache does not have it yet. Versions, downloads and checksums are
-- Go's; with the cache full it works offline. A directory without a go.mod
-- has none.
packagesAt :: FilePath -> IO (Either String [Package])
packagesAt root = do
  hasMod <- doesFileExist (root </> "go.mod")
  if not hasMod then pure (Right []) else do
    own <- canonicalizePath root
    listed <- list
    fetched <- case listed of
      Right mods | missing@(_ : _) <- [path | (path, _, _, "") <- mods] ->
        either (pure . Left) (const list) =<< go "go mod download" ("mod" : "download" : missing)
      other -> pure other
    case fetched of
      Left e -> pure (Left e)
      Right mods -> do
        -- the program's own module, which go lists first, is not a package
        others <- filterM (\(_, _, main, dir) -> if main == "true" then (/= own) <$> canonicalizePath dir else pure True) [m | m@(_, _, _, dir) <- mods, not (null dir)]
        pure (Right [Package path (unwords (filter (not . null) [path, version])) dir | (path, version, _, dir) <- others])
  where
    -- -mod=readonly: go.mod is left as it is, and a vendor directory, which
    -- has Go's files and not Hago's, is not looked at
    list = fmap (map fields . lines) <$> go "go list -m all" ["list", "-mod=readonly", "-m", "-f", "{{.Path}}\t{{.Version}}\t{{.Main}}\t{{.Dir}}", "all"]
    fields l = case splitOn '\t' l of
      [path, version, main, dir] -> (path, version, main, dir)
      _ -> (l, "", "", "")
    splitOn c t = case break (== c) t of
      (a, _ : rest) -> a : splitOn c rest
      (a, []) -> [a]
    go what args = do
      r <- try (P.readCreateProcessWithExitCode (P.proc "go" args) {P.cwd = Just root} "") :: IO (Either IOException (ExitCode, String, String))
      pure $ case r of
        Left _ -> Left (root </> "go.mod" ++ ": hago asks go for the packages this go.mod requires, and go is not installed; install it from go.dev")
        Right (ExitSuccess, out, _) -> Right out
        Right (_, _, err) -> Left (root </> "go.mod" ++ ": " ++ what ++ " failed, so hago cannot find the packages it requires:\n" ++ dropWhileEnd isSpace err)

-- | Compiles a program, looking for its modules next to it and in the
-- directories given.
compileFile :: SearchPath -> FilePath -> IO (Either String String)
compileFile dirs file = do
  checked <- checkProgram dirs M.empty file
  either (const (pure ())) warnDebug checked
  cwd <- getCurrentDirectory
  optimise <- (/= Just "0") <$> lookupEnv "HAGO_OPTIMISE"
  either (fmap Left . quoteSource) (pure . Right) (checked >>= generateProgram optimise (sourceLines cwd) file)

-- | A warning on standard error for each use of Debug.Trace left in the
-- program, which is for looking into a program, not for keeping in it.
warnDebug :: [(Name, Checked)] -> IO ()
warnDebug modules =
  mapM_ (\(l, x) -> reportError (showLoc l ++ ": warning: " ++ x ++ " is still in the program (Debug.Trace)"))
    (concatMap (ckDebug . snd) modules)

-- | Writes an error or a warning on standard error, in colour when that is
-- a terminal and NO_COLOR is not set (see no-color.org): the place bold,
-- the marks under the code red, a warning yellow, a hint's label bold.
reportError :: String -> IO ()
reportError msg = do
  tty <- hIsTerminalDevice stderr
  noColour <- lookupEnv "NO_COLOR"
  term <- lookupEnv "TERM"
  let colour = tty && maybe True null noColour && term /= Just "dumb"
  hPutStrLn stderr (if colour then colourise msg else msg)

colourise :: String -> String
colourise = intercalate "\n" . map line . lines
  where
    line l
      | Just _ <- location l, (place, rest) <- splitPlace l = bold place ++ case stripPrefix " warning:" rest of
          Just more -> " " ++ yellow "warning:" ++ more
          Nothing -> rest
      | '^' `elem` l, all (`elem` (" \t|^" :: String)) l, (before, marks) <- break (== '^') l = before ++ red marks
      | Just rest <- stripPrefix "Hint:" l = bold "Hint:" ++ rest
      | otherwise = l
    -- file:line:column:
    splitPlace l = case break (== ':') l of
      (path, ':' : more) -> let (n, more') = break (== ':') more; (c, more'') = break (== ':') (drop 1 more')
                             in (path ++ ":" ++ n ++ ":" ++ c ++ ":", drop 1 more'')
      _ -> ("", l)
    bold t = "\ESC[1m" ++ t ++ "\ESC[0m"
    red t = "\ESC[1;31m" ++ t ++ "\ESC[0m"
    yellow t = "\ESC[1;33m" ++ t ++ "\ESC[0m"

-- | The files the Go's line directives name: a file of the program by its
-- full path, and the Prelude and the library, which are compiled into
-- hago, under <hago>/, which rt_failed does not count as the program's.
sourceLines :: FilePath -> Lines
sourceLines cwd = Lines
  { lineFile = \p -> Just $ if p == "Prelude.hgo" then "<hago>/prelude/Prelude.hgo"
      else if isLibraryFile p then "<hago>/" ++ p
      else cwd </> p
  , lineGenerated = Just "<hago>/generated"
  }

-- | The Prelude's file or one of the standard library's, as their places
-- name them.
isLibraryFile :: FilePath -> Bool
isLibraryFile p = p == "Prelude.hgo" || p `S.member` library
  where
    library = S.fromList ["lib" </> moduleFile n | n <- M.keys libraryModules]

-- | Every module of the program, type checked, dependencies first, with the
-- Prelude. Errors are not quoted yet.
checkProgram :: SearchPath -> Virtual -> FilePath -> IO (Either String [(Name, Checked)])
checkProgram dirs virtual file = fmap (\(mods, _, _) -> mods) <$> checkProgramExports dirs virtual file

-- | checkProgram, also giving what each module exports, and the type
-- synonyms, by internal name.
checkProgramExports :: SearchPath -> Virtual -> FilePath -> IO (Either String ([(Name, Checked)], Renamed, M.Map Name ([Name], SType)))
checkProgramExports dirs virtual file = checkUnitsExports ("Prelude.hgo", preludeSource) virtual "Main" dirs {spDirs = takeDirectory file : spDirs dirs} file

-- | The Prelude, at the path its errors name, with the modules loaded from
-- the roots, starting from the named one.
checkUnits :: (FilePath, String) -> Virtual -> Name -> SearchPath -> FilePath -> IO (Either String [(Name, Checked)])
checkUnits prelude virtual name roots file = fmap (\(mods, _, _) -> mods) <$> checkUnitsExports prelude virtual name roots file

-- | checkUnits, also giving what each module exports, and the type synonyms.
checkUnitsExports
  :: (FilePath, String) -> Virtual -> Name -> SearchPath -> FilePath
  -> IO (Either String ([(Name, Checked)], Renamed, M.Map Name ([Name], SType)))
checkUnitsExports (preludePath, prelude) virtual name roots file = do
  loaded <- loadAll virtual name roots file
  -- the prompt, whose modules are virtual, leaves the module's files alone
  when (M.null virtual) (either (const (pure ())) (keepPackages roots file) loaded)
  stamp <- compilerStamp
  cache <- cacheDirectory
  let preludeUnit = Unit preludePath "Prelude" (prelude ++ tupleInstances) Nothing
  result <- case loaded of
    Left e -> pure (Left e)
    Right mods -> compileUnits stamp cache (preludeUnit : [Unit path (modName m) src (Just m) | (path, src, m) <- mods])
  pure ((\ifaces -> (map (fmap ifChecked) ifaces, mconcat (map (ifRenamed . snd) ifaces), M.unions (map (ifSynonyms . snd) ifaces))) <$> result)

-- | Lists what a program's modules use in the hago_packages.go of its Go
-- module, so that go mod tidy keeps it in go.mod (see "Hago.GoModule"), and
-- says so if that changed the file.
keepPackages :: SearchPath -> FilePath -> [(FilePath, String, Module)] -> IO ()
keepPackages roots file mods = case spRoot roots of
  Nothing -> pure ()
  Just root -> do
    -- go is asked about the packages only if one was used, as when loading
    packages <- if all ownOrLibrary mods then pure [] else either (const []) id <$> spPackages roots
    let used = [(pkgPath k, pkgDir k) | k <- packages, or [pkgDir k </> moduleFile (modName m) == path | (path, _, m) <- mods]]
    keepInGoMod root used (mapMaybe symbolPackage (concat [foreignSymbols m | (path, _, m) <- mods, not (isLibraryFile path)])) >>= mapM_ reportError
  where
    ownOrLibrary (path, _, m) = path == file || isLibraryFile path || path `elem` [dir </> moduleFile (modName m) | dir <- spDirs roots]
    foreignSymbols m = concat [case d of { DForeign _ sym _ _ -> [sym]; DData dd -> maybe [] pure (ddForeign dd); _ -> [] } | d <- modDecls m]

-- | Type checks a file and the modules it imports, without generating Go.
-- The file is a program, one of its modules (whose imports are looked for
-- from the directory its name implies: Data/Json.hgo's are next to Data/),
-- a module of the standard library, or the Prelude (a file named
-- Prelude.hgo without a module header). The directories given are looked in
-- after that one. Errors are quoted.
checkFile :: SearchPath -> FilePath -> IO (Either String ())
checkFile dirs file = do
  src <- readFile file
  result <- case parseModule file src of
    Left e -> pure (Left e)
    Right m -> case modName m of
      -- the Prelude has no header
      "Main" | takeFileName file == "Prelude.hgo" -> fmap (const ()) <$> checkUnits (file, src) M.empty "Prelude" (SearchPath [takeDirectory file] noPackages Nothing) file
      "Main" -> do
        checked <- checkProgram dirs M.empty file
        either (const (pure ())) warnDebug checked
        pure (checked >>= fmap (const ()) . specializeProgram file)
      name -> fmap (const ()) <$> checkUnits ("Prelude.hgo", preludeSource) M.empty name dirs {spDirs = rootOf name : spDirs dirs} file
  either (fmap Left . quoteSource) (pure . Right) result
  where
    -- the directory A.B's imports are under, if the file is at <root>/A/B.hgo
    rootOf name =
      let parts = splitOn name
          above = splitDirectories (takeDirectory file)
          depth = length parts - 1
       in if depth > 0 && drop (length above - depth) above == init parts
            then (if length above == depth then "." else joinPath (take (length above - depth) above))
            else takeDirectory file
    splitOn n = case break (== '.') n of
      (a, '.' : rest) -> a : splitOn rest
      (a, _) -> [a]

-- | The Prelude and every module of the standard library, as compiled into
-- hago, dependencies first: each module's name, file, source, and what it
-- gives. For hago doc.
libraryInterfaces :: IO (Either String [(Name, FilePath, String, Iface)])
libraryInterfaces = interfacesOf (SearchPath [] noPackages Nothing) (M.keys libraryModules)

-- | The modules named, found on the search path, with every module they
-- import and the Prelude, compiled, dependencies first: each one's name,
-- file, source, and what it gives. For hago doc and hago diff. Errors are not
-- quoted yet.
interfacesOf :: SearchPath -> [Name] -> IO (Either String [(Name, FilePath, String, Iface)])
interfacesOf roots names = do
  let importer = unlines (["module Main where"] ++ ["import " ++ n ++ " ()" | n <- names] ++ ["main :: IO ()", "main = pure ()"])
  loaded <- loadAll (M.singleton "Main" ("<modules>", importer)) "Main" roots "<modules>"
  stamp <- compilerStamp
  cache <- cacheDirectory
  case loaded of
    Left e -> pure (Left e)
    Right mods -> do
      let mods' = [(p, modName m, src, m) | (p, src, m) <- mods, modName m /= "Main"]
          units = Unit "Prelude.hgo" "Prelude" (preludeSource ++ tupleInstances) Nothing : [Unit p n src (Just m) | (p, n, src, m) <- mods']
          sources = M.fromList (("Prelude", ("prelude/Prelude.hgo", preludeSource)) : [(n, (p, src)) | (p, n, src, _) <- mods'])
      result <- compileUnits stamp cache units
      pure (fmap (\done -> [(n, p, src, iface) | (n, iface) <- done, Just (p, src) <- [M.lookup n sources]]) result)

-- | Two modules that do not import each other can still give the same
-- instance, which only the whole program sees.
duplicateInstances :: FilePath -> [Checked] -> Either String ()
duplicateInstances file checked =
  case [(c, k) | ((c, k), n) <- M.toList (M.fromListWith (+) [(key, 1 :: Int) | ck <- checked, key <- M.keys (ckInsts ck)]), n > 1] of
    (c, k) : _ -> Left (file ++ ": two modules define the instance " ++ c ++ " " ++ k)
    [] -> case overlapping of
      (c, a, b) : _ -> Left (file ++ ": two modules define instances that overlap, " ++ instanceText c a ++ " and " ++ instanceText c b)
      [] -> pure ()
  where
    -- as FlexibleInstances allows: C (T a) in one, C (T Int) in another
    classes = M.unions (map ckClasses checked)
    insts = nubOn (\(_, ih) -> ihId ih) [(c, ih) | ck <- checked, ((c, _), ih) <- M.toList (ckInsts ck)]
    nubOn f = M.elems . M.fromList . map (\x -> (f x, x))
    overlapping =
      [ (c, a, b) | ((c, a), i) <- zip insts [0 :: Int ..], ((c', b), j) <- zip insts [0 ..], i < j, c == c'
      , overlappingHeads (maybe 0 clsKey (M.lookup c classes)) a b ]

-- Without optimising (HAGO_OPTIMISE=0, for fuzz/, whose programs must print
-- the same either way), functions are not copied into their callers, local
-- functions and constants stay where they are, lists are not fused into
-- loops and maps are not built in place. What makes a call at the end a
-- loop stays, since without it a program may run out of stack.
generateProgram :: Bool -> Lines -> FilePath -> [(Name, Checked)] -> Either String String
generateProgram optimise lns file modules = do
  prog <- specializeProgram file modules
  let passes = if optimise then floatStatics . liftLocals . inlineSmall . etaValues else uniqueBinders
  pure (generate optimise runtime lns (reachableFromMain (tailBools (passes (eraseNewtypes prog)))))

-- | The checked program as one, specialised: what hago build makes Go of,
-- and where hago check finds the errors only the whole program shows (the
-- types an existential constructor holds).
specializeProgram :: FilePath -> [(Name, Checked)] -> Either String Program
specializeProgram file modules = do
  let checked = map snd modules
  duplicateInstances file checked
  -- an error with a place of its own keeps it; any other is the program's
  either (\e -> Left (maybe (file ++ ": " ++ e) (const e) (location e))) Right $ do
    prog <- specialize (sinkLocals (programOf (mconcat checked)))
    -- a newtype is what it holds in the Go, so f at Identity a is f at a:
    -- looked at again without them only if there is something to look at
    case endless prog >> endless (eraseNewtypes prog) of
      Just (tb, t) -> Left (endlessTypes (tbName tb) (tbLoc tb) (Just t))
      Nothing -> pure prog

-- | Compiles each module, dependencies first, reusing what the cache keeps
-- for a module whose source and imports have not changed. Each module is
-- checked with what its imports give, directly or not, and nothing else.
compileUnits :: String -> Maybe FilePath -> [Unit] -> IO (Either String [(Name, Iface)])
compileUnits stamp cache = go M.empty M.empty []
  where
    go _ _ done [] = pure (Right (reverse done))
    go keys deps done (Unit path name src parsed : rest) = do
      let direct = [i | name /= "Prelude", i <- "Prelude" : maybe [] (map impModule . modImports) parsed]
          below = S.unions (S.fromList direct : [M.findWithDefault S.empty i deps | i <- direct])
          -- the path too: what is kept says where each definition is written
          key = moduleKey stamp (path ++ "\0" ++ src) [M.findWithDefault "" i keys | i <- direct]
          before = mconcat [iface | (n, iface) <- reverse done, S.member n below]
      kept <- if "<" `isPrefixOf` path then pure Nothing else maybe (pure Nothing) (\dir -> readIface dir name key) cache
      r <- case kept of
        Just iface -> pure (Right iface)
        Nothing -> case maybe (parseModule path src) Right parsed of
          Left e -> pure (Left e)
          Right m -> case compileModule before (path, m {modName = name}) of
            Left e -> pure (Left e)
            Right iface -> do
              -- the prompt's module changes with every line
              mapM_ (\dir -> writeIface dir name key iface) (if "<" `isPrefixOf` path then Nothing else cache)
              pure (Right iface)
      case r of
        Left e -> pure (Left e)
        Right iface -> go (M.insert name key keys) (M.insert name below deps) ((name, iface) : done) rest

-- | Follows an error that starts with file:line:column with that line of the
-- source and a mark under the place:
--
-- > rejected/mismatch.hgo:3:18: in main: type mismatch: expected String, got Int
-- >   |
-- > 3 | main = putStrLn (length [1, 2, 3])
-- >   |                  ^^^^^^
quoteSource :: String -> IO String
quoteSource err = case location err of
  Nothing -> pure err
  Just (path, _, _) -> do
    exists <- doesFileExist path
    src <- if exists then readFile path else pure ""
    pure (quoteIn src err)

-- | quoteSource, given the source of the file the error is in.
quoteIn :: String -> String -> String
quoteIn src err = intercalate "\n\n" (map (quoteOne src) (splitErrors err))

-- | The errors of a message that has several.
splitErrors :: String -> [String]
splitErrors s = case breakOn s of
  (a, Nothing) -> [a]
  (a, Just rest) -> a : splitErrors rest
  where
    breakOn t
      | Just rest <- stripPrefix errorSeparator t = ("", Just rest)
      | c : more <- t = let (a, r) = breakOn more in (c : a, r)
      | otherwise = ("", Nothing)

quoteOne :: String -> String -> String
quoteOne src err = case location err of
  Nothing -> err
  Just (_, l, c) -> case drop (l - 1) (lines src) of
      line : _ | l >= 1, c >= 1, c <= length line + 1 ->
        let n = show l
            pad = replicate (length n) ' '
            rest = drop (c - 1) line
            (headline, details) = break (== '\n') err
         in intercalate "\n"
              [ headline
              , pad ++ " |"
              , n ++ " | " ++ line
              , pad ++ " | " ++ map (\ch -> if ch == '\t' then '\t' else ' ') (take (c - 1) line) ++ replicate (tokenWidth rest) '^' ]
              ++ wrapped details
      _ -> err
  where
    -- the paragraphs after the quote at 90 columns; indented lines, code,
    -- as they are
    wrapped d = intercalate "\n" (map wrapLine (splitLines (paragraph d)))
    -- what follows the quote starts after a blank line
    paragraph d = case d of
      '\n' : '\n' : _ -> d
      '\n' : _ -> '\n' : d
      _ -> d
    splitLines t = case break (== '\n') t of
      (a, _ : b) -> a : splitLines b
      (a, []) -> [a]
    wrapLine l
      | length l <= 90 || take 1 l == " " = l
      | otherwise = intercalate "\n" (fill (words l))
    fill = go ""
      where
        go cur [] = [cur | not (null cur)]
        go "" (w : ws) = go w ws
        go cur (w : ws)
          | length cur + 1 + length w > 90 = cur : go w ws
          | otherwise = go (cur ++ " " ++ w) ws
    -- a word, a qualified name like Map.lookup, an operator, or a field
    -- access like .name
    tokenWidth rest = case rest of
      '.' : more@(ch : _) | isWordChar ch -> 1 + length (takeWhile isWordChar more)
      ch : _
        | isUpper ch, (w, '.' : more@(c2 : _)) <- span isWordChar rest, isWordChar c2 || isSymbolChar c2 -> length w + 1 + tokenWidth more
        | isWordChar ch -> length (takeWhile isWordChar rest)
        | isSymbolChar ch -> length (takeWhile isSymbolChar rest)
      _ -> 1
    isWordChar ch = isAlphaNum ch || ch == '_' || ch == '\''
    isSymbolChar ch = ch `elem` ("!#$%&*+./<=>?@\\^|-~:" :: String)

location :: String -> Maybe (FilePath, Int, Int)
location s = case break (== ':') s of
      (path, ':' : more) | not (null path), (l, ':' : more') <- span isDigit more, (c, ':' : _) <- span isDigit more', not (null l), not (null c) ->
        Just (path, read l, read c)
      _ -> Nothing

-- | The first module and everything it imports, dependencies first. A module
-- A.B lives in root/A/B.hgo, in the first of the roots that has it (the main
-- file's directory first), or in the standard library, or in the one
-- package that has it.
loadAll :: Virtual -> Name -> SearchPath -> FilePath -> IO (Either String [(FilePath, String, Module)])
loadAll virtual first roots firstFile
  | first == "Prelude" = pure (Right [])
  | otherwise = do
      r <- load [] (Right (M.empty, [])) (first, Just firstFile, Nothing)
      pure (fmap (reverse . snd) r)
  where
    load stack acc (name, path, from) = case acc of
      Left e -> pure (Left e)
      Right (seen, done)
        | M.member name seen -> pure acc
        | name `elem` stack -> pure (Left ("import cycle: " ++ intercalate " -> " (reverse (name : stack))))
        | otherwise -> do
            let candidates = maybe [root </> moduleFile name | root <- spDirs roots] pure path
                at = maybe "" ((++ ": ") . showLoc) from
                notFound more = at ++ "cannot find module " ++ name ++ " (looked for " ++ intercalate ", " candidates ++ more
            onDisk <- filterM doesFileExist candidates
            found <- case (M.lookup name virtual, onDisk, M.lookup name libraryModules) of
              (Just v, _, _) -> pure (Right v)
              (_, p : _, _) -> Right . (,) p <$> readFile p
              (_, [], Just src) -> pure (Right ("lib" </> moduleFile name, src))
              _ | path /= Nothing -> pure (Left (notFound ")"))
              _ -> spPackages roots >>= \case
                Left e -> pure (Left (notFound ")\n" ++ e))
                Right packages -> filterM (doesFileExist . (</> moduleFile name) . pkgDir) packages >>= \case
                  [pkg] -> let p = pkgDir pkg </> moduleFile name in Right . (,) p <$> readFile p
                  pkg : pkg' : _ -> pure . Left $
                    at ++ "cannot tell which module " ++ name ++ " to use, since two packages go.mod requires have it:\n"
                      ++ concat ["  " ++ pkgName k ++ ", in " ++ pkgDir k </> moduleFile name ++ "\n" | k <- [pkg, pkg']]
                      ++ "A package's modules need names of their own, as Go's packages have their paths: require only one of the two, or ask their authors to rename theirs."
                  [] -> do
                    removed <- maybe (pure []) (`removedByTidy` map pkgPath packages) (spRoot roots)
                    pure . Left . notFound $ (case packages of
                      [] -> ")"
                      [k] -> ", and in the package go.mod requires, " ++ pkgName k ++ ")"
                      _ -> ", and in the " ++ show (length packages) ++ " packages go.mod requires)")
                      ++ case spRoot roots of
                        Nothing -> ""
                        Just _
                          | null removed -> "\n\nHint: if it is a package's, go get the package, which go.mod does not require \
                              \(go mod tidy removes one that no program compiled with hago has used yet)."
                          | otherwise -> "\n\nHint: go.mod no longer requires " ++ intercalate " and " removed
                              ++ ", which go mod tidy removes, since it has no Go package. Put it back with:\n  go get " ++ unwords removed
            case found of
              Left e -> pure (Left e)
              Right (path', src) ->
                case parseModule path' src of
                  Left e -> pure (Left e)
                  Right m
                    | modName m /= name, not (M.member name virtual) ->
                        pure (Left (path' ++ ": declares module " ++ modName m ++ ", but should be " ++ name))
                    | otherwise -> do
                        let deps = [(impModule i, Nothing, Just (impLoc i)) | i <- modImports m, impModule i /= "Prelude"]
                        r <- foldM (load (name : stack)) (Right (seen, done)) deps
                        pure (fmap (\(seen', done') -> (M.insert name () seen', (path', src, m {modName = name}) : done')) r)

-- | The file module A.B lives in: A/B.hgo.
moduleFile :: Name -> FilePath
moduleFile n = map (\c -> if c == '.' then '/' else c) n <.> "hgo"
