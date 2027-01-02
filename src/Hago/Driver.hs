{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE TemplateHaskell #-}

-- | From a source file to Go source: loading modules, renaming, type
-- synonyms, deriving, type checking, specialisation, newtype erasure, code
-- generation.
module Hago.Driver (Virtual, SearchPath (..), Package (..), GoSource (..), GoCompiler (..), Compiled (..), writeGo, compileFile, checkFile, checkFiles, Problem (..), problemsIn, Looker (..), Looked (..), lookAt, isLibraryFile, libraryModules, libraryExporting, tokenWidth, reportError, checkProgram, checkProgramExports, generateProgram, noLines, quoteSource, quoteIn, libraryInterfaces, interfacesOf, testInterfaces, compileTests, moduleFile, moduleRoot, searchPath, packageSearchPath) where

import Control.Applicative ((<|>))
import Control.Concurrent (forkIO, newEmptyMVar, putMVar, readMVar)
import Control.Exception (evaluate, IOException, SomeException, throwIO, try)
import Control.Monad (filterM, foldM, forM, forM_, when)
import Data.Char (isAlphaNum, isDigit, isSpace, isUpper)
import Data.List (isInfixOf, dropWhileEnd, intercalate, isPrefixOf, nub, sortOn, stripPrefix, tails)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.Maybe (fromMaybe, isJust, isNothing, listToMaybe, mapMaybe)
import qualified Data.ByteString.Char8 as B
import qualified Data.Map as M
import qualified Data.Set as S
import Hago.CodeGen (Lines (..), Runtime (..), RuntimePart (..), generate, noLines, notForWasm, symbolPackage)
import Hago.Derive (expandDeriving)
import Hago.Embed (embedFile)
import Hago.Expand (expandSynonyms, synonymsOf)
import Hago.Files (appendFiles, findFiles)
import Hago.GoModule (goModRoot, goSettings, keepInGoMod, removedByTidy)
import Hago.Inline (inlineSmall)
import Hago.Tail (endless, tailBools)
import Hago.Lift (floatStatics, liftLocals, uniqueBinders)
import Hago.Newtype (eraseNewtypes)
import Hago.Parts (Pieces)
import Hago.Parallel (manyProcessors)
import Hago.Parser (fixityConflict, fixitiesOf, parseModule, resolveFixity)
import Hago.Cache
import Hago.Rename (Renamed (..), Spelled, Table (..), renameModule)
import Hago.Sink (sinkLocals)
import Hago.Eta (etaValues)
import Hago.Specialize (endlessTypes, specialize)
import Hago.Syntax
import Hago.Typecheck (Checked (..), instanceText, overlappingHeads, programOf, typecheckModule)
import Hago.Concrete (concrete)
import Hago.Core (ClassInfo (..), ConInfo (..), Embed (..), everything, everywhere, Foreign (..), InstInfo (..), monoidTypes, Program (..), reachableFromMain, TopBind (..), Type (..))
import Hago.TcMonad (InstHead (..), joinAnd, Seen)
import System.Directory (canonicalizePath, doesFileExist, getCurrentDirectory, makeAbsolute)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import qualified System.Process as P
import System.IO (hIsTerminalDevice, hPutStrLn, stderr)
import System.FilePath (joinPath, splitDirectories, splitSearchPath, takeDirectory, takeFileName, (<.>), (</>))

preludeSource :: String
preludeSource = $(embedFile "prelude/Prelude.hgo")

-- | Modules of Haskell's that Hago does not have, and where what they give is.
haskellModules :: M.Map Name String
haskellModules = M.fromList
  [ ("Data.Text", "String is not a list here but Go's string, as compact as a Text: its functions are in Data.String.")
  , ("Data.UUID.V4", "nextRandom is in Data.UUID.")
  ]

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
  , ("Control.Concurrent.Context", $(embedFile "lib/Control/Concurrent/Context.hgo"))
  , ("System.Timeout", $(embedFile "lib/System/Timeout.hgo"))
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
  , ("Text.Read", $(embedFile "lib/Text/Read.hgo"))
  , ("Control.Concurrent.MVar", $(embedFile "lib/Control/Concurrent/MVar.hgo"))
  , ("Data.Function", $(embedFile "lib/Data/Function.hgo"))
  , ("Data.Functor", $(embedFile "lib/Data/Functor.hgo"))
  , ("Data.Traversable", $(embedFile "lib/Data/Traversable.hgo"))
  , ("Data.Tuple", $(embedFile "lib/Data/Tuple.hgo"))
  , ("Data.Bifunctor", $(embedFile "lib/Data/Bifunctor.hgo"))
  , ("Text.Parser", $(embedFile "lib/Text/Parser.hgo"))
  , ("Text.Pretty", $(embedFile "lib/Text/Pretty.hgo"))
  , ("Test.QuickCheck", $(embedFile "lib/Test/QuickCheck.hgo"))
  , ("Test.Model", $(embedFile "lib/Test/Model.hgo"))
  , ("Test.Bench", $(embedFile "lib/Test/Bench.hgo"))
  , ("Data.String.Builder", $(embedFile "lib/Data/String/Builder.hgo"))
  , ("Crypto.Hash", $(embedFile "lib/Crypto/Hash.hgo"))
  , ("Data.Hashable", $(embedFile "lib/Data/Hashable.hgo"))
  , ("Data.HashMap.Strict", $(embedFile "lib/Data/HashMap/Strict.hgo"))
  , ("Crypto.Ed25519", $(embedFile "lib/Crypto/Ed25519.hgo"))
  , ("Data.UUID", $(embedFile "lib/Data/UUID.hgo"))
  , ("Data.PQueue.Prio.Min", $(embedFile "lib/Data/PQueue/Prio/Min.hgo"))
  , ("System.Log", $(embedFile "lib/System/Log.hgo"))
  , ("Data.Encoding", $(embedFile "lib/Data/Encoding.hgo"))
  , ("Data.Csv", $(embedFile "lib/Data/Csv.hgo"))
  , ("Data.Json", $(embedFile "lib/Data/Json.hgo"))
  , ("System.Process", $(embedFile "lib/System/Process.hgo"))
  , ("Network.HTTP", $(embedFile "lib/Network/HTTP.hgo"))
  , ("Network.HTTP.Server", $(embedFile "lib/Network/HTTP/Server.hgo"))
  , ("Network.HTTP.Call", $(embedFile "lib/Network/HTTP/Call.hgo"))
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
  , ("Data.Either", $(embedFile "lib/Data/Either.hgo"))
  , ("Data.Foldable", $(embedFile "lib/Data/Foldable.hgo")) ]

-- | The runtime copied into every program: runtime.go, and the thunks of
-- thunk_sequential.go, or concurrent.go for a program that starts goroutines.
--
-- For TinyGo, what they ask of the goroutine they are on is another: the
-- parts of goroutine_tinygo.go go where those two say.
runtimeSource :: Bool -> Bool -> String
runtimeSource tinygo concurrent = (if tinygo then unlines . forTinyGo . lines else id) (body shared ++ body (if concurrent then conc else seqThunks))
  where
    forTinyGo ls = case break (marker `isPrefixOf`) ls of
      (before, mark : rest) ->
        before ++ partNamed (drop (length marker) mark) ++ forTinyGo (drop 1 (dropWhile (/= "// --- the same for both ---") rest))
      (before, []) -> before
    -- "thread ---", up to the next one
    partNamed name = takeWhile (not . ("// --- " `isPrefixOf`)) (drop 1 (dropWhile (/= "// --- " ++ name) (lines $(embedFile "runtime/goroutine_tinygo.go"))))
    marker = "// --- for TinyGo: goroutine_tinygo.go, "
    body raw = unlines (drop 1 (dropWhile (not . ("// --- runtime ---" `isPrefixOf`)) (lines raw)))
    shared = $(embedFile "runtime/runtime.go")
    seqThunks = $(embedFile "runtime/thunk_sequential.go")
    conc = concurrentRuntime

concurrentRuntime :: String
concurrentRuntime = $(embedFile "runtime/concurrent.go")

-- | The runtime, with the parts a program gets only if it uses them.
runtimeFor :: GoCompiler -> Runtime
runtimeFor compiler = Runtime
  { rtCore = runtimeSource (compiler == TinyGo)
  , rtConcurrentSymbols = definedIn concurrentRuntime
  , rtParts = map part
      [ $(embedFile "runtime/lib_codec.go")
      , $(embedFile "runtime/lib_percent.go")
      , $(embedFile "runtime/lib_sign.go")
      , $(embedFile "runtime/lib_uuid.go")
      , $(embedFile "runtime/lib_hashmap.go")
      , $(embedFile "runtime/lib_log.go")
      , $(embedFile "runtime/lib_process.go")
      , $(embedFile "runtime/lib_http.go")
      , $(embedFile "runtime/lib_http_outside.go")
      , $(embedFile "runtime/lib_http_server.go")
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
      , $(embedFile "runtime/lib_memo.go")
      , $(embedFile "runtime/lib_bench.go")
      , $(embedFile "runtime/lib_json.go")
      , $(embedFile "runtime/lib_csv.go") ]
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
compileModule before m = case compileWhatCan False before m of
  (Nothing, Just iface, _) -> Right iface
  (err, _, _) -> Left (fromMaybe "" err)

-- | compileModule, which for a module with errors gives them, and what is
-- known of it all the same, for the modules that import it to be checked.
-- Looking, also what an editor can ask of it.
compileWhatCan :: Bool -> Iface -> (FilePath, Module) -> (Maybe String, Maybe Iface, Maybe (Spelled, [Seen]))
compileWhatCan looking before (path, m) = either (\e -> (Just e, Nothing, Nothing)) id $ do
  maybe (pure ()) Left (declaredTwice path (modDecls m))
  (renamed, rn, spelt, visibleFields, spelled) <- renameModule (ifRenamed before) m
  expanded <- expandSynonyms (ifSynonyms before) renamed
  decls <- expandDeriving (ifDatas before) expanded
  maybe (pure ()) Left (fixityConflict (ifFixities before) decls)
  let (wrong, checked, seen) = typecheckModule looking (not (isLibraryFile path)) path (modName m) spelt visibleFields (M.keysSet (ifDatas before)) (ifChecked before) (resolveFixity (ifFixities before) decls)
  -- the types whose constructors the module exports, for deriving instance elsewhere
      exported = maybe S.empty (S.fromList . M.elems . tVals) (M.lookup (modName m) (rnExports rn))
      datas = M.fromList [(ddName d, d) | DData d <- expanded, ddForeign d == Nothing, not (null (ddCons d)), and [S.member k exported | ConDecl k _ _ <- ddCons d]]
  pure (wrong, (\ck -> Iface rn (synonymsOf renamed) (fixitiesOf renamed) ck datas) <$> checked, Just (spelled, seen))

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
-- which is parsed only when it has to be checked, its parse, or only what it
-- imports (see 'parseHeader').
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
--
-- In an editor (see "Hago.Lsp"), the text of the files that are not saved,
-- by their paths, which is read in place of what the disk has; and then
-- nothing is written next to the program.
data SearchPath = SearchPath {spDirs :: [FilePath], spPackages :: IO (Either String [Package]), spRoot :: Maybe FilePath, spUnsaved :: Maybe (M.Map FilePath String), spLook :: Maybe Looker}

-- | Who looks at the modules as they are checked, which is an editor:
-- whether it wants to look at a file, whose key in the cache is given, and
-- what to do with what is seen in it.
data Looker = Looker {loWants :: FilePath -> String -> IO Bool, loSees :: FilePath -> String -> Looked -> IO ()}

-- | A module as it was checked: its source, its parse, how each name can be
-- written in it, the names in it with their types, and it and the modules
-- below it, those without errors, each with its file and its source.
data Looked = Looked
  { lkSource :: String
  , lkModule :: Module
  , lkSpelled :: Spelled
  , lkSeen :: [Seen]
  , lkUnits :: [(Name, FilePath, String, Iface)]
  }

-- | The text of a source file, which an editor may not have saved.
sourceAt :: SearchPath -> FilePath -> IO String
sourceAt dirs file = maybe (readFile file) pure (unsaved dirs file)

isSourceAt :: SearchPath -> FilePath -> IO Bool
isSourceAt dirs file = if isJust (unsaved dirs file) then pure True else doesFileExist file

unsaved :: SearchPath -> FilePath -> Maybe String
unsaved dirs file = spUnsaved dirs >>= M.lookup file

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
  pure (SearchPath (given ++ filter (not . null) (maybe [] splitSearchPath env)) packages root Nothing Nothing)

-- | The search path of a package's own modules, at the root of its Go
-- module: that directory, and the packages its go.mod requires.
packageSearchPath :: FilePath -> IO SearchPath
packageSearchPath dir = do
  packages <- once (packagesAt dir)
  pure (SearchPath [dir] packages (Just dir) Nothing Nothing)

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

-- | A program whose modules are checked: the key its executable is kept
-- under, if it can be known without making it (see 'executableKey'), and
-- what makes its Go, or says what is wrong with it as a whole.
data Compiled = Compiled {coKey :: Maybe String, coGo :: IO (Either String GoSource)}

-- | Compiles a program, looking for its modules next to it and in the
-- directories given.
compileFile :: SearchPath -> FilePath -> IO (Either String Compiled)
compileFile dirs file = do
  src <- readFile file
  -- a module that is not Main and exports to Go is a library
  let library' = case parseModule file src of
        Right m | modName m /= "Main", or [n == exportsName | DBind n _ <- modDecls m] -> Just (modName m)
        _ -> Nothing
      name = fromMaybe "Main" library'
      root = maybe (takeDirectory file) (`moduleRoot` file) library'
  units <- checkUnitsKeyed ("Prelude.hgo", preludeSource) M.empty name dirs {spDirs = root : spDirs dirs} file
  let checked = map (\(n, _, i) -> (n, ifChecked i)) <$> units
  either (const (pure ())) (warn dirs file) checked
  cwd <- getCurrentDirectory
  optimise <- (/= Just "0") <$> lookupEnv "HAGO_OPTIMISE"
  compiler <- goCompiler
  goos <- lookupEnv "GOOS"
  let wasm = goos `elem` [Just "js", Just "wasip1"]
  let target source = if wasm then source {goText = withoutExec (goText source), goPieces = Nothing} else source
  case (,) <$> units <*> checked of
    Left e -> Left <$> quoteSource e
    Right (us, modules) -> do
      key <- executableKey dirs [file] us
      pure . Right . Compiled key $
        either (fmap Left . quoteSource) (pure . Right . target) (generateLibrary (fmap (\n -> (n, goos == Just "wasip1")) library') optimise compiler (sourceLines cwd) file modules)

-- | The key of the executable of a program: all that it is made from, which
-- are its modules, the files they embed, what else is given, go's version
-- and what the environment says to go and to hago. Nothing with a go.mod
-- above it, whose Go packages only go knows whether they changed, or if the
-- cache is off.
executableKey :: SearchPath -> [String] -> [(Name, String, Iface)] -> IO (Maybe String)
executableKey dirs parts units = cacheDirectory >>= \case
  Just _ | Nothing <- spRoot dirs -> goSettings >>= maybe (pure Nothing) keyed
  _ -> pure Nothing
  where
    keyed settings = do
      stamp <- compilerStamp
      cwd <- getCurrentDirectory
      vars <- mapM lookupEnv ["HAGO_OPTIMISE", "HAGO_GO", "HAGO_INT"]
      -- one that cannot be read is said when the program is made
      files <- try (mapM contents [f | (_, _, i) <- units, d <- M.elems (ckForeign (ifChecked i)), Just e <- [fEmbed d], f <- emFiles e]) :: IO (Either IOException [String])
      pure (either (const Nothing) (\fs -> Just (moduleKey stamp (show (settings, cwd, vars, parts)) ([k | (_, k, _) <- units] ++ fs))) files)
    contents (name, path) = (\bytes -> show (name, path, contentKey bytes)) <$> B.readFile path

-- | The Go of a program for WebAssembly, which cannot start itself again:
-- there syscall.Exec does not exist, so what calls it would not compile.
withoutExec :: B.ByteString -> B.ByteString
withoutExec = B.unlines . go . B.lines
  where
    go ls = case break (== B.pack "// --- starting again ---") ls of
      (before, []) -> before
      (before, rest) -> before ++ drop 1 (dropWhile (/= B.pack "// --- started ---") rest)

-- | What a program that compiles is warned of.
warn :: SearchPath -> FilePath -> [(Name, Checked)] -> IO ()
warn dirs file modules = mapM_ reportWarning (warnings dirs file modules)

warnings :: SearchPath -> FilePath -> [(Name, Checked)] -> [String]
warnings dirs file modules = debugWarnings modules ++ orphanWarnings dirs {spDirs = takeDirectory file : spDirs dirs} file modules

-- | A use of Debug.Trace is said in a line; what else, with the source.
reportWarning :: String -> IO ()
reportWarning w = (if '\n' `elem` w then quoteSource w else pure w) >>= reportError

-- | A warning for each orphan instance: one in a module
-- that defines neither its class nor any of the types it is for, so that
-- another module could have the same one, and no program could use both.
-- Only for the program's own modules, not the library's nor a package's,
-- which the program cannot change, nor for Main, which no other imports.
orphanWarnings :: SearchPath -> FilePath -> [(Name, Checked)] -> [String]
orphanWarnings roots file modules =
  [ showLoc l ++ ": warning: orphan instance\n\n" ++ neither (map unqual (instClass i : named types))
      ++ ": a program that also uses another package with this instance will not compile. \
         \Define it in the module of one of them, or for a newtype of this module."
  | (m, ck) <- modules, m /= "Main"
  , (l@(path, _, _), i) <- M.toList (M.fromList [(l, i) | i <- ckInstInfos ck, Just l <- [instLoc i]])
  , path == file || path `elem` [dir </> moduleFile m | dir <- spDirs roots], not (isLibraryFile path)
  , let types = nub [c | TCon c _ <- everything (instHead i)]
  , all ((/= Just m) . fst . splitQual) (instClass i : types) ]
  where
    -- not lists, tuples and functions, which no module defines
    named = filter (any isUpper . take 1 . unqual)
    neither = \case
      [c] -> c ++ " is not of this module, nor is any type of the instance"
      [c, t] -> "Neither " ++ c ++ " nor " ++ t ++ " is of this module"
      cs -> "None of " ++ joinAnd cs ++ " is of this module"

-- | A warning for each use of Debug.Trace left in the program, which is for
-- looking into a program, not for keeping in it.
debugWarnings :: [(Name, Checked)] -> [String]
debugWarnings modules = [showLoc l ++ ": warning: " ++ x ++ " is still in the program (Debug.Trace)" | (l, x) <- concatMap (ckDebug . snd) modules]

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
checkUnitsExports prelude virtual name roots file =
  fmap (\units -> let ifaces = [i | (_, _, i) <- units] in ([(n, ifChecked i) | (n, _, i) <- units], mconcat (map ifRenamed ifaces), M.unions (map ifSynonyms ifaces)))
    <$> checkUnitsKeyed prelude virtual name roots file

-- | What checkUnits gives of each module, whole, with its key in the cache.
checkUnitsKeyed :: (FilePath, String) -> Virtual -> Name -> SearchPath -> FilePath -> IO (Either String [(Name, String, Iface)])
checkUnitsKeyed (preludePath, prelude) virtual name roots file = do
  loaded <- loadAll virtual name roots file
  -- the prompt, whose modules are virtual, leaves the module's files alone
  when (M.null virtual && isNothing (spUnsaved roots)) (either (const (pure ())) (keepPackages roots file) loaded)
  stamp <- compilerStamp
  cache <- cacheDirectory
  let preludeUnit = Unit preludePath "Prelude" (prelude ++ tupleInstances) Nothing
      (wrong, mods) = either (\(es, some) -> (es, some)) ((,) []) loaded
  compileUnits roots wrong stamp cache (preludeUnit : [Unit path (modName m) src (Just m) | (path, src, m) <- mods])
    >>= either (pure . Left) locateEmbeds

-- | Finds the files the modules embed. Not part of compiling a module, whose
-- interface is cached by its source: a file can go, or another come, while
-- the source stays the same.
locateEmbeds :: [(Name, String, Iface)] -> IO (Either String [(Name, String, Iface)])
locateEmbeds ifaces = fmap sequence . forM ifaces $ \(m, key, iface) -> do
  let checked = ifChecked iface
  found <- forM (M.toList (ckForeign checked)) $ \(n, f) -> case fEmbed f of
    Nothing -> pure (Right (n, f))
    Just e -> either (\msg -> Left (showLoc (emLoc e) ++ ": in " ++ unqual n ++ ": " ++ msg)) (\files -> Right (n, f {fEmbed = Just e {emFiles = files}}))
      <$> findFiles (case fType f of { TCon "[]" _ -> True; _ -> False }) e
  pure (fmap (\fs -> (m, key, iface {ifChecked = checked {ckForeign = M.fromList fs}})) (sequence found))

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
  (result, warned) <- checkRaw dirs file
  mapM_ reportWarning warned
  either (fmap Left . quoteSource) (pure . Right) result

-- | Type checks the files of a project together, each with its own search
-- path, and gives what is wrong in them, quoted, each error once.
checkFiles :: (FilePath -> IO SearchPath) -> [FilePath] -> IO [String]
checkFiles pathOf files = do
  (found, warned) <- checkTogether pathOf files
  mapM_ reportWarning warned
  let errors = nub (map (\e -> fromMaybe e (stripPrefix "./" e)) found)
      most = 12
  (++ ["and " ++ show (length errors - most) ++ " errors more" | length errors > most]) <$> mapM quoteSource (take most errors)

-- | The errors and the warnings of the files of a project. Only those that
-- none of the others imports are checked on their own, since the others are
-- checked with them.
checkTogether :: (FilePath -> IO SearchPath) -> [FilePath] -> IO ([String], [String])
checkTogether pathOf files = do
  parsed <- forM files $ \f -> do
    path <- pathOf f
    (,,) f path . parseModule f <$> sourceAt path f
  let imports = S.fromList [impModule i | (_, _, Right m) <- parsed, i <- modImports m]
      alone = [(f, path) | (f, path, m) <- parsed, either (const True) (\x -> modName x == "Main" || modName x `S.notMember` imports) m]
  results <- forM (if null alone then [(f, path) | (f, path, _) <- parsed] else alone) $ \(f, path) -> checkRaw path f
  pure (concatMap (either splitErrors (const []) . fst) results, nub (concatMap snd results))

-- | What an editor says of the files it has open: where, whether it is only
-- a warning, and what, without the source that 'quoteSource' puts.
data Problem = Problem {prAt :: Maybe (FilePath, Int, Int), prWarning :: Bool, prText :: String}
  deriving (Eq, Show)

problemsIn :: (FilePath -> IO SearchPath) -> [FilePath] -> IO [Problem]
problemsIn pathOf files = (\(errors, warned) -> nub (map problem (errors ++ warned))) <$> checkTogether pathOf files
  where
    problem msg =
      let (headline, details) = break (== '\n') (afterPlace msg)
          (warning, said) = maybe (False, headline) ((,) True) (stripPrefix "warning: " headline)
       in Problem (location msg) warning (said ++ hinted headline details)
    -- what follows file:line:column:
    afterPlace msg = case location msg of
      Just (path, l, c) -> dropWhile isSpace (drop (length path + length (show l) + length (show c) + 3) msg)
      Nothing -> msg

-- | Checks a file as it is, for who looks, and not the program it is of.
lookAt :: SearchPath -> FilePath -> IO ()
lookAt dirs file = do
  src <- sourceAt dirs file
  case parseModule file src of
    Left _ -> pure ()
    Right m -> () <$ checkUnits ("Prelude.hgo", preludeSource) M.empty (modName m)
      dirs {spDirs = (if modName m == "Main" then takeDirectory file else moduleRoot (modName m) file) : spDirs dirs} file

-- | checkFile, with errors that are not quoted, and the warnings.
checkRaw :: SearchPath -> FilePath -> IO (Either String (), [String])
checkRaw dirs file = do
  src <- sourceAt dirs file
  case parseModule file src of
    Left e -> pure (Left e, [])
    Right m -> case modName m of
      -- the Prelude has no header
      "Main" | takeFileName file == "Prelude.hgo" -> alone . fmap (const ()) <$> checkUnits (file, src) M.empty "Prelude" (SearchPath [takeDirectory file] noPackages Nothing (spUnsaved dirs) (spLook dirs)) file
      "Main" -> do
        checked <- checkProgram dirs M.empty file
        pure (checked >>= fmap (const ()) . specializeProgram file, either (const []) (warnings dirs file) checked)
      name -> do
        let roots = dirs {spDirs = moduleRoot name file : spDirs dirs}
        checked <- checkUnits ("Prelude.hgo", preludeSource) M.empty name roots file
        pure (const () <$> checked, either (const []) (orphanWarnings roots file) checked)
  where alone r = (r, [])

-- | The directory A.B's imports are under, if its file is <root>/A/B.hgo.
moduleRoot :: Name -> FilePath -> FilePath
moduleRoot name file =
  let parts = splitOn name
      above = splitDirectories (takeDirectory file)
      depth = length parts - 1
   in if depth > 0 && drop (length above - depth) above == init parts
        then (if length above == depth then "." else joinPath (take (length above - depth) above))
        else takeDirectory file
  where
    splitOn n = case break (== '.') n of
      (a, '.' : rest) -> a : splitOn rest
      (a, _) -> [a]

-- | The Prelude and every module of the standard library, as compiled into
-- hago, dependencies first: each module's name, file, source, and what it
-- gives. For hago doc.
libraryInterfaces :: IO (Either String [(Name, FilePath, String, Iface)])
libraryInterfaces = interfacesOf (SearchPath [] noPackages Nothing Nothing Nothing) (M.keys libraryModules)

-- | The modules named, found on the search path, with every module they
-- import and the Prelude, compiled, dependencies first: each one's name,
-- file, source, and what it gives. For hago doc and hago diff. Errors are not
-- quoted yet.
interfacesOf :: SearchPath -> [Name] -> IO (Either String [(Name, FilePath, String, Iface)])
interfacesOf roots names = fmap (\units -> [(n, p, src, i) | (n, p, src, _, i) <- units]) <$> interfacesWith (const (pure ())) roots names

-- | interfacesOf, for modules to be run, as hago test does: what they use of
-- the go.mod is listed in hago_packages.go. Each one's name, its key in the
-- cache, and what it gives.
testInterfaces :: SearchPath -> [Name] -> IO (Either String [(Name, String, Iface)])
testInterfaces roots names = fmap (\units -> [(n, key, i) | (n, _, _, key, i) <- units]) <$> interfacesWith (keepPackages roots "<modules>") roots names

interfacesWith :: ([(FilePath, String, Module)] -> IO ()) -> SearchPath -> [Name] -> IO (Either String [(Name, FilePath, String, String, Iface)])
interfacesWith whenLoaded roots names = do
  let importer = unlines (["module Main where"] ++ ["import " ++ n ++ " ()" | n <- names] ++ ["main :: IO ()", "main = pure ()"])
  loaded <- loadAll (M.singleton "Main" ("<modules>", importer)) "Main" roots "<modules>"
  either (const (pure ())) whenLoaded loaded
  stamp <- compilerStamp
  cache <- cacheDirectory
  let (wrong, mods) = either id ((,) []) loaded
      mods' = [(p, modName m, src, m) | (p, src, m) <- mods, modName m /= "Main"]
      units = Unit "Prelude.hgo" "Prelude" (preludeSource ++ tupleInstances) Nothing : [Unit p n src (Just m) | (p, n, src, m) <- mods']
      sources = M.fromList (("Prelude", ("prelude/Prelude.hgo", preludeSource)) : [(n, (p, src)) | (p, n, src, _) <- mods'])
  result <- compileUnits roots wrong stamp cache units
  pure (fmap (\done -> [(n, p, src, key, iface) | (n, key, iface) <- done, Just (p, src) <- [M.lookup n sources]]) result)

-- | The Go of a program made of modules compiled already (what
-- testInterfaces gives) and of a Main given as text, which imports them. The
-- values named, by internal name, are computed each time they are read and not
-- when the program starts: a test that fails being computed fails alone.
compileTests :: SearchPath -> [(Name, String, Iface)] -> S.Set Name -> String -> IO (Either String Compiled)
compileTests path compiled tests source = locateEmbeds compiled >>= either (fmap Left . quoteSource) (\units -> do
    key <- executableKey path ("<tests>" : source : S.toList tests) units
    mapM_ reportWarning (debugWarnings [(n, ifChecked i) | (n, _, i) <- units])
    pure (Right (Compiled key (compileWith [(n, i) | (n, _, i) <- units]))))
  where
    compileWith ifaces = do
      cwd <- getCurrentDirectory
      optimise <- (/= Just "0") <$> lookupEnv "HAGO_OPTIMISE"
      compiler <- goCompiler
      either (fmap Left . quoteSource) (pure . Right) $ do
            m <- parseModule "<tests>" source
            ifMain <- compileModule (mconcat (map snd ifaces)) ("<tests>", m)
            generateProgram optimise compiler (sourceLines cwd) "<tests>" ([(n, eachTime (ifChecked i)) | (n, i) <- ifaces] ++ [("Main", ifChecked ifMain)])
    eachTime ck = ck {ckBinds = [if tbName b `S.member` tests then b {tbShared = False} else b | b <- ckBinds ck]}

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
    overlapping =
      [ (c, a, b) | (c, ihs) <- M.toList byClass, let key = maybe 0 clsKey (M.lookup c classes)
      , (a, b) <- couldBeBoth key (M.elems (M.fromList [(ihId ih, ih) | ih <- ihs])), overlappingHeads key a b ]
    byClass = M.fromListWith (++) [(c, [ih]) | ck <- checked, ((c, _), ih) <- M.toList (ckInsts ck)]
    -- those of two types are never the same, and a class may have some for hundreds: unless one is for any type
    couldBeBoth key ihs
      | M.member Nothing byHead = pairs ihs
      | otherwise = concatMap pairs (M.elems byHead)
      where
        byHead = M.fromListWith (flip (++)) [(headOf (ihHead ih !! key), [ih]) | ih <- ihs]
        headOf = \case { TCon c _ -> Just c; TFun _ _ -> Just "->"; _ -> Nothing }
    pairs xs = [(a, b) | a : rest <- tails xs, b <- rest]

-- Without optimising (HAGO_OPTIMISE=0, for fuzz/, whose programs must print
-- the same either way), functions are not copied into their callers, local
-- functions and constants stay where they are, lists are not fused into
-- loops and maps are not built in place. What makes a call at the end a
-- loop stays, since without it a program may run out of stack.
generateProgram :: Bool -> GoCompiler -> Lines -> FilePath -> [(Name, Checked)] -> Either String GoSource
generateProgram = generateLibrary Nothing

-- | A program, or the Go package of a module, by its name, whose functions
-- are those it exports; for WebAssembly without a browser (wasip1), a program
-- that does nothing but have them.
generateLibrary :: Maybe (Name, Bool) -> Bool -> GoCompiler -> Lines -> FilePath -> [(Name, Checked)] -> Either String GoSource
generateLibrary lib optimise compiler lns file modules = do
  prog <- maybe id (const leaveNames) lib <$> specializeProgram file (maybe id (\(name, _) -> map (fmap (exportsFirst name))) lib modules)
  case lib of
    Just (_, True) -> mapM_ (\e -> Left (file ++ ": " ++ e)) (notForWasm prog)
    _ -> pure ()
  let passes = if optimise then floatStatics . liftLocals . inlineSmall . etaValues else uniqueBinders
      written = if optimise then concrete else id
  pure (goSource (generate lib optimise (compiler /= Go) (runtimeFor compiler) lns (written (reachableFromMain (tailBools (passes (eraseNewtypes prog)))))))
  where
    goSource (text, files, pieces) = GoSource text files (if isJust lib || compiler /= Go then Nothing else Just pieces)

-- | The types of 'monoidTypes' that a function exported has the name of, with
-- another.
leaveNames :: Program -> Program
leaveNames prog = (everywhere retype prog) {progData = M.mapKeys other (progData prog), progCons = M.map (\c -> (everywhere retype c) {ciType = other (ciType c)}) (progCons prog)}
  where
    taken = [n | f <- M.elems (progForeign prog), Just n <- [stripPrefix exportSymbol (fSymbol f)], n `elem` monoidTypes]
    other n = if n `elem` taken then "Monoid." ++ n else n
    retype = \case
      TCon c ts -> TCon (other c) ts
      t -> t

-- | The list of what a module exports in place of main, from which all that
-- a program has is reached.
exportsFirst :: Name -> Checked -> Checked
exportsFirst name ck = ck {ckBinds = [if tbName b == name ++ "." ++ exportsName then b {tbName = "main"} else b | b <- ckBinds ck]}

-- | What is to compile the Go: Go, where Int is its int; TinyGo
-- (HAGO_GO=tinygo), whose int has 32 bits in WebAssembly, so Int is int64,
-- and whose goroutines are others; or Go where its int has 32 bits too
-- (HAGO_INT=64), by which check.sh tries what is made for TinyGo without it.
data GoCompiler = Go | GoInt64 | TinyGo
  deriving (Eq)

goCompiler :: IO GoCompiler
goCompiler = do
  compiler <- lookupEnv "HAGO_GO"
  int <- lookupEnv "HAGO_INT"
  pure (if compiler == Just "tinygo" then TinyGo else if int == Just "64" then GoInt64 else Go)

-- | A program in Go, without the contents of the files it embeds: the
-- variables they go in, and where each file is; and what it is made of, if
-- it may be built in parts (see 'Hago.Parts').
data GoSource = GoSource {goText :: B.ByteString, goFiles :: [(String, FilePath)], goPieces :: Maybe Pieces}

-- | Writes a program's Go, laid out by the action given (gofmt, which would
-- take seconds over a big file's contents) before the contents of its files
-- go at its end, and gives it without them.
writeGo :: FilePath -> GoSource -> IO () -> IO B.ByteString
writeGo out go layOut = do
  B.writeFile out (goText go) >> layOut
  laidOut <- B.readFile out
  appendFiles out (goFiles go)
  pure laidOut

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

-- | Compiles each module, reusing what the cache keeps for a module whose
-- source has not changed, nor the interface of those that it imports,
-- directly or not. Each module is checked with those interfaces and nothing
-- else, as soon as they are known: so several are at once. A change inside
-- a function leaves the interface of its module as it was (see
-- 'interfaceOf'), and then only that module is checked again.
--
-- The errors are those of every module, with the ones given, of loading
-- them. With each module goes its key in the cache. A module that imports one with errors is checked with what is known
-- of it, and left out if nothing is: its errors would come from there. A file
-- that is being typed is not kept in the cache.
compileUnits :: SearchPath -> [String] -> String -> Maybe FilePath -> [Unit] -> IO (Either String [(Name, String, Iface)])
compileUnits roots loading stamp cache units = do
  mapM_ trimCache cache
  writesDone
  -- each takes its memory, which what stays open all day, as an editor, is not to hold
  when (many && isNothing (spLook roots)) manyProcessors
  results <- M.fromList <$> mapM (\(Unit _ name _ _) -> (,) name <$> newEmptyMVar) units
  forM_ units $ \unit@(Unit _ name _ _) -> forkIO (try (compile results unit) >>= putMVar (results M.! name))
  collect (reverse loading) [] [results M.! name | Unit _ name _ _ <- units]
    -- none is left that will write in the cache
    <* mapM_ readMVar results
  where
    collect errors done = \case
      slot : rest | length errors < 12 -> readMVar slot >>= \case
        Left e -> throwIO (e :: SomeException)
        Right r -> collect (maybe errors (: errors) (unError r)) (maybe done (: done) (unKnown r)) rest
      _ -> pure (if null errors then Right (reverse done) else Left (intercalate errorSeparator (reverse errors)))
    many = sum [length src | Unit _ _ src _ <- units] > 400000
    order = [name | Unit _ name _ _ <- units]
    -- which of its imports are the program's own is known since it was loaded
    whole header m = maybe m (\h -> m {modImports = modImports h}) header
    nothing = Checking Nothing Nothing M.empty False
    compile results (Unit path name src parsed) = do
      let imports = maybe [] (map impModule . modImports) parsed
          direct = [i | name /= "Prelude", i <- "Prelude" : imports]
      -- what fails in one of them is said when it is its turn
      given <- mapM (\i -> maybe (pure nothing) (fmap (either (const nothing) id) . readMVar) (M.lookup i results)) direct
      let known' = S.fromList [i | (i, r) <- zip direct given, isJust (unKnown r)]
          below = M.unions (map unBelow given)
          -- the path too: what is kept says where each definition is written
          key' = moduleKey stamp (path ++ "\0" ++ src) (concat [["\0", n, " ", k] | (n, (k, _)) <- M.toList below])
          before = mconcat [iface | n <- order, Just (_, iface) <- [M.lookup n below]]
          with (k, iface) = M.insert name (k, interfaceOf iface) below
          clean = null loading && all unClean given
      if name /= "Prelude" && any (`S.notMember` known') imports then pure nothing else do
        looking <- maybe (pure False) (\l -> loWants l path key') (spLook roots)
        kept <- if looking || "<" `isPrefixOf` path then pure Nothing else maybe (pure Nothing) (\dir -> readIface dir name key') cache
        case kept of
          Just (k, iface) -> do
            -- they are decoded when they are looked at, one after the other: with a big program there is who does it before
            when (many && not (isLibraryFile path)) (() <$ forkIO (mapM_ (evaluate . tbBody) (ckBinds (ifChecked iface))))
            pure (Checking Nothing (Just (name, key', iface)) (with (k, iface)) clean)
          Nothing -> case maybe (whole parsed <$> parseModule path src) Right (parsed >>= \m -> if null (modDecls m) then Nothing else Just m) of
            Left e -> pure (Checking (Just e) Nothing M.empty False)
            Right m -> do
              let (wrong, known, looked) = compileWhatCan looking before (path, m {modName = name})
                  withKey = (\iface -> (interfaceKey iface, iface)) <$> known
              case (spLook roots, looked) of
                (Just l, Just (spelled, seen)) | looking -> loSees l path key' $ Looked src m {modName = name} spelled seen
                  [(n, p, if n == "Prelude" then preludeSource else s, i) | Unit p n s _ <- units, Just i <- [if n == name then known else snd <$> M.lookup n below]]
                _ -> pure ()
              -- the prompt's module changes with every line, and one checked
              -- with another that has errors may have more than it seems
              when (null wrong && clean && isNothing (unsaved roots path) && not ("<" `isPrefixOf` path)) $
                sequence_ [writeIface dir name key' iface | Just dir <- [cache], Just iface <- [withKey]]
              pure (Checking wrong (fmap ((,,) name key') known) (maybe below with withKey) (null wrong && clean))

-- | What came of a module: its error, what is known of it with its key, that
-- of it and of all that it imports that they give those above, their
-- interfaces with the keys of them, and whether nothing is wrong in them.
data Checking = Checking
  { unError :: Maybe String
  , unKnown :: Maybe (Name, String, Iface)
  , unBelow :: M.Map Name (String, Iface)
  , unClean :: Bool
  }

-- | Follows an error that starts with file:line:column with that line of the
-- source and a mark under the place:
--
-- > rejected/mismatch.hgo:3:18: in main: type mismatch: expected String, got Int
-- >   |
-- > 3 | main = putStrLn (length [1, 2, 3])
-- >   |                  ^^^^^^
quoteSource :: String -> IO String
quoteSource err = intercalate "\n\n" <$> mapM quote (splitErrors err)
  where
    -- each may be in a file of its own
    quote e = case location e of
      Nothing -> pure e
      Just (path, _, _) -> do
        exists <- doesFileExist path
        src <- if exists then readFile path else pure ""
        pure (quoteOne src e)

-- | quoteSource, given the source of the file the error is in.
quoteIn :: String -> String -> String
quoteIn src err = intercalate "\n\n" (map (quoteOne src) (splitErrors err))

-- | For a name that is not in scope, or that the module of an import has not, and that the library has, where it is:
-- a common one of Haskell's is often in another module than the Prelude, and
-- who writes the program, a person or a tool, need not look for it.
inLibrary :: String -> String
inLibrary headline = case mapMaybe (`after` headline) ["not in scope: ", "unknown type: ", " does not export "] of
  name : _ | Just instead <- lookup name haskellNames -> "\n\nHint: " ++ instead
  name : _ | all (\c -> isAlphaNum c || c `elem` "_'") name, m : others <- libraryExporting name ->
    "\n\nHint: " ++ name ++ " is in " ++ m ++ (if null others then "" else ", and in " ++ joinAnd (take 3 others)) ++ ":\n\n    import " ++ m ++ " (" ++ name ++ ")"
  _ -> ""
  where
    after word t = case t of
      [] -> Nothing
      _ | Just rest <- stripPrefix word t -> Just rest
      _ : rest -> after word rest

-- | The modules of the library that export a name, the likeliest first: of a
-- list's and a map's, the list's; and the shortest name.
libraryExporting :: Name -> [Name]
libraryExporting name = sortOn far [m | (m, src) <- M.toList libraryModules, Right header <- [parseHeader m src], Just items <- [modExports header], any gives items]
  where
    far m = (m `notElem` ["Data.List", "Data.Maybe", "Data.Char", "Control.Monad", "Text.Parser"], length m, m)
    gives = \case
      IVar v -> v == name
      IType t (SubSome cs) -> t == name || name `elem` cs
      IType t _ -> t == name
      IModule _ -> False

-- | What an error says after its first line, or where the library has the
-- name that is missing.
hinted :: String -> String -> String
hinted headline details = if null (inLibrary headline) then details else inLibrary headline

-- | Names that Haskell's programs use and Hago does without, and what to write.
haskellNames :: [(String, String)]
haskellNames =
  [ ("fromJust", "there is no fromJust, which may fail: match the Maybe with case, or give a default with fromMaybe.")
  , ("mappend", "mappend is (<>).")
  , ("throwIO", "a failure that is expected is a value, an Either; error stops the program, and try, of Control.Exception, gives its message.")
  , ("catch", "try, of Control.Exception, gives the failure as a Left with its message; finally and bracket clean up.")
  , ("Text", "String is as compact as Haskell's Text: its functions are in Data.String.")
  , ("trace", "trace is in Debug.Trace:\n\n    import Debug.Trace (trace)")
  ]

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
              ++ wrapped (hinted headline details)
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

-- | How much of a line what starts it takes, to mark it: a word, a
-- qualified name like Map.lookup, an operator, or a field access like .name.
tokenWidth :: String -> Int
tokenWidth rest = case rest of
  '.' : more@(ch : _) | isWordChar ch -> 1 + length (takeWhile isWordChar more)
  ch : _
    | isUpper ch, (w, '.' : more@(c2 : _)) <- span isWordChar rest, isWordChar c2 || isSymbolChar c2 -> length w + 1 + tokenWidth more
    | isWordChar ch -> length (takeWhile isWordChar rest)
    | isSymbolChar ch -> length (takeWhile isSymbolChar rest)
  _ -> 1
  where
    isWordChar ch = isAlphaNum ch || ch == '_' || ch == '\''
    isSymbolChar ch = ch `elem` ("!#$%&*+./<=>?@\\^|-~:" :: String)

location :: String -> Maybe (FilePath, Int, Int)
location s = case s of
  -- a drive of Windows's
  d : ':' : rest@(slash : _) | isAlphaNum d, slash `elem` "\\/" -> (\(path, l, c) -> (d : ':' : path, l, c)) <$> location rest
  _ -> case break (== ':') s of
      (path, ':' : more) | not (null path), (l, ':' : more') <- span isDigit more, (c, ':' : _) <- span isDigit more', not (null l), not (null c) ->
        Just (path, read l, read c)
      _ -> Nothing

-- | The first module and everything it imports, dependencies first. A module
-- A.B lives in root/A/B.hgo, in the first of the roots that has it (the main
-- file's directory first), or in the standard library, or in the one
-- package that has it. If some cannot be found or read, what is wrong with
-- each, and the others.
loadAll :: Virtual -> Name -> SearchPath -> FilePath -> IO (Either ([String], [(FilePath, String, Module)]) [(FilePath, String, Module)])
loadAll virtual first roots firstFile
  | first == "Prelude" = pure (Right [])
  | otherwise = do
      (errors, _, done) <- load [] ([], M.empty, []) (first, Just firstFile, Nothing)
      pure (if null errors then Right (reverse done) else Left (nub (reverse errors), reverse done))
  where
    -- seen says of each module whether it is one of the program's own
    load stack acc@(errors, seen, done) (name, path, from)
        | M.member name seen = pure acc
        | name `elem` stack = pure (failed ("import cycle: " ++ intercalate " -> " (reverse (name : stack))))
        | otherwise = do
            let candidates = maybe [root </> moduleFile name | root <- spDirs roots] pure path
                at = maybe "" ((++ ": ") . showLoc) from
                notFound more = at ++ "cannot find module " ++ name ++ " (looked for " ++ intercalate ", " candidates ++ more
                  ++ maybe "" ("\n\nHint: " ++) (M.lookup name haskellModules)
            onDisk <- filterM (isSourceAt roots) candidates
            found <- case (M.lookup name virtual, onDisk, M.lookup name libraryModules) of
              (Just v, _, _) -> pure (Right v)
              (_, p : _, _) -> Right . (,) p <$> sourceAt roots p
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
            let own = path /= Nothing || M.member name virtual || not (null onDisk)
            case found of
              Left e -> pure (failed e)
              Right (path', src) ->
                case (if M.member name virtual || own && "foreign" `isInfixOf` src then parseModule else parseHeader) path' src of
                  Left e -> pure (failed e)
                  Right m
                    | modName m /= name, not (M.member name virtual) ->
                        pure (failed (path' ++ ": declares module " ++ modName m ++ ", but should be " ++ name))
                    | otherwise -> do
                        let deps = [(impModule i, Nothing, Just (impLoc i)) | i <- modImports m, impModule i /= "Prelude"]
                        (errors', seen', done') <- foldM (load (name : stack)) acc deps
                        let imports = [i {impOwn = M.findWithDefault False (impModule i) seen'} | i <- modImports m]
                        pure (errors', M.insert name own seen', (path', src, m {modName = name, modImports = imports}) : done')
      where
        failed e = (e : errors, M.insert name False seen, done)

-- | A module without its declarations, to know what it imports: of a module
-- kept in the cache nothing else is read, and parsing them all took half of
-- hago check. One of the program's own that names something of Go is parsed
-- whole, for 'keepPackages'. The text up to the
-- first line that starts with something else, or, if that does not parse (a
-- comment or an export list with such a line), all of it.
parseHeader :: FilePath -> String -> Either String Module
parseHeader path src = either (const (parseModule path src)) Right (parseModule path (unlines (takeWhile heading (lines src))))
  where
    heading l = case l of
      c : _ | isAlphaNum c -> takeWhile isAlphaNum l `elem` ["module", "import"]
            | otherwise -> c `notElem` ("([" :: String)
      [] -> True

-- | The file module A.B lives in: A/B.hgo.
moduleFile :: Name -> FilePath
moduleFile n = map (\c -> if c == '.' then '/' else c) n <.> "hgo"
