{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE StandaloneDeriving #-}
{-# OPTIONS_GHC -Wno-orphans #-}

-- | Separate compilation: what compiling a module gives the modules after
-- it, kept on disk under a key made of the compiler, the module's source and
-- the interfaces of its imports. A module whose key has not changed is not renamed
-- or type checked again; specialisation and code generation still see the
-- whole program, as monomorphisation does in Rust.
module Hago.Cache (Iface (..), interfaceOf, interfaceKey, moduleKey, contentKey, readIface, writeIface, writesDone, trimCache, keptProgram, keepProgram, cacheDirectory, compilerStamp) where

import Control.Concurrent (MVar, forkIO, newEmptyMVar, putMVar, readMVar)
import Control.Exception (IOException, bracketOnError, catch, finally, try)
import Control.Monad (filterM, forM, forM_, unless, void, when)
import Data.Bits (xor)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Lazy as B
import Data.Char (ord)
import Data.IORef (IORef, atomicModifyIORef', newIORef)
import Data.List (isSuffixOf, sortOn)
import qualified Data.Map as M
import Data.Ord (Down (..))
import Data.Time.Clock (NominalDiffTime, UTCTime, addUTCTime, getCurrentTime)
import Data.Word (Word64)
import GHC.Generics (Generic)
import Hago.Core
import Hago.Rename (Renamed (..), Table (..))
import Hago.Store
import Hago.Syntax
import Hago.TcMonad (InstHead (..), Record (..))
import Hago.Typecheck (Checked (..))
import Numeric (showHex)
import System.Directory (XdgDirectory (..), copyFile, createDirectoryIfMissing, doesFileExist, getFileSize, getModificationTime, getXdgDirectory, listDirectory, removeFile, renameFile, setModificationTime)
import System.Environment (getExecutablePath, lookupEnv)
import System.FilePath ((<.>), (</>))
import System.IO (hClose, openBinaryTempFile)
import System.IO.Unsafe (unsafePerformIO)

-- | What compiling a module gives the modules after it: its names, type
-- synonyms and fixities, and its checked declarations.
data Iface = Iface
  { ifRenamed :: Renamed
  , ifSynonyms :: M.Map Name ([Name], SType)
  , ifFixities :: [(Name, (Assoc, Int))]
  , ifChecked :: Checked
  , ifDatas :: M.Map Name DataDecl
    -- ^ the data types whose constructors are exported, as declared, for
    -- deriving instance in the modules that import them
  }
  deriving (Generic)

instance Semigroup Iface where
  a <> b = Iface (ifRenamed a <> ifRenamed b) (M.union (ifSynonyms a) (ifSynonyms b)) (ifFixities a ++ ifFixities b) (ifChecked a <> ifChecked b) (M.union (ifDatas a) (ifDatas b))

instance Monoid Iface where
  mempty = Iface mempty M.empty [] mempty M.empty

-- | A key for a module: FNV-1a over the compiler's stamp, the module's
-- source, and the keys of the interfaces below it.
moduleKey :: String -> String -> [String] -> String
moduleKey stamp src deps = showHex (fnv (concat (stamp : "\0" : src : "\0" : deps))) ""
  where
    fnv :: String -> Word64
    fnv = foldl' (\h c -> (h `xor` fromIntegral (ord c)) * 1099511628211) 14695981039346656037

-- | What the modules that import a module are checked with: all of it but the
-- bodies of its definitions and of its instances, and where it uses
-- Debug.Trace.
interfaceOf :: Iface -> Iface
interfaceOf i = i {ifChecked = (ifChecked i) {ckBinds = [], ckInstInfos = [], ckDebug = []}}

-- | The key of an interface: while it is the same, what imports the module
-- need not be checked again, whatever changed inside.
interfaceKey :: Iface -> String
interfaceKey = contentKey . B.toStrict . toBytes . interfaceOf

-- | A key for the bytes of a file, by the same hash.
contentKey :: BS.ByteString -> String
contentKey bytes = showHex (BS.foldl' (\h c -> (h `xor` fromIntegral c) * 1099511628211) (14695981039346656037 :: Word64) bytes) ""

-- | Identifies the compiler binary, so a new compiler does not reuse what
-- an old one kept.
compilerStamp :: IO String
compilerStamp = do
  exe <- getExecutablePath
  r <- try (do
    t <- getModificationTime exe
    n <- getFileSize exe
    pure (show t ++ " " ++ show n)) :: IO (Either IOException String)
  pure (either (const "unknown") id r)

-- | $HAGO_CACHE, or the user's cache directory; Nothing turns caching off
-- (HAGO_CACHE=off).
cacheDirectory :: IO (Maybe FilePath)
cacheDirectory = lookupEnv "HAGO_CACHE" >>= \case
  Just "off" -> pure Nothing
  Just dir | not (null dir) -> pure (Just dir)
  _ -> Just <$> getXdgDirectory XdgCache "hago"

ifacePath :: FilePath -> Name -> String -> FilePath
ifacePath dir m key = dir </> (m ++ "-" ++ key) <.> "hgi"

-- | What a module gives, as it was kept, with the key of its interface.
readIface :: FilePath -> Name -> String -> IO (Maybe (String, Iface))
readIface dir m key = do
  r <- try (BS.readFile file) :: IO (Either IOException BS.ByteString)
  case fromBytes <$> r of
    Right (Just iface) -> Just iface <$ used file
    _ -> pure Nothing
  where
    file = ifacePath dir m key

-- | Writes through a temporary file of its own, so a reader never sees half
-- of one. Several compilers can write the same module at once (the book's
-- checker runs a hago repl per chapter, all compiling the Prelude after a
-- new build): with one temporary name for all, one truncated the file the
-- other was writing and renaming, and a reader could decode the zeros left
-- in it as an interface with things missing.
--
-- It is done while the compiler goes on: see 'writesDone'.
writeIface :: FilePath -> Name -> String -> (String, Iface) -> IO ()
writeIface dir m key iface = do
  done <- newEmptyMVar
  atomicModifyIORef' writing (\others -> (done : others, ()))
  void (forkIO (write `finally` putMVar done ()))
  where
    write = do
      createDirectoryIfMissing True dir `catch` ignored
      -- a cache that cannot be written only makes the next compilation slower
      bracketOnError (openBinaryTempFile dir (m ++ "-" ++ key ++ ".tmp") >>= \(tmp, h) -> hClose h >> pure tmp) removeFile (\tmp -> do
        B.writeFile tmp (toBytes iface)
        renameFile tmp (ifacePath dir m key)) `catch` ignored

-- | Waits until nothing is being written in the cache: before hago ends, and
-- before it reads what it may have written.
writesDone :: IO ()
writesDone = atomicModifyIORef' writing ((,) []) >>= mapM_ readMVar

writing :: IORef [MVar ()]
writing = unsafePerformIO (newIORef [])
{-# NOINLINE writing #-}

-- | Notes that a file of the cache was used, by its time, which is what
-- 'trimCache' looks at: once a day is enough.
used :: FilePath -> IO ()
used file = (do
  now <- getCurrentTime
  before <- getModificationTime file
  when (before < addUTCTime (-day) now) (setModificationTime file now)) `catch` ignored

day :: NominalDiffTime
day = 24 * 60 * 60

ignored :: IOException -> IO ()
ignored _ = pure ()

-- | Takes away the modules that nothing has used in five days, once a day,
-- as go does with its cache: each change to a module leaves one behind.
trimCache :: FilePath -> IO ()
trimCache dir = (do
  now <- getCurrentTime
  due <- olderThan now day mark
  when due $ do
    -- first, so that another hago does not do it too
    writeFile mark ""
    files <- filter (\f -> any (`isSuffixOf` f) [".hgi", ".tmp"]) <$> listDirectory dir
    old <- filterM (olderThan now (5 * day)) (map (dir </>) files)
    forM_ old (\f -> removeFile f `catch` ignored)) `catch` ignored
  where
    mark = dir </> "trimmed"

-- | Whether a file was last used before some time ago, or is not there.
olderThan :: UTCTime -> NominalDiffTime -> FilePath -> IO Bool
olderThan now age file = either gone (< addUTCTime (-age) now) <$> try (getModificationTime file)
  where
    gone :: IOException -> Bool
    gone _ = True

-- Programs --------------------------------------------------------------------------

-- | The executable kept under a key, if there is one.
keptProgram :: String -> IO (Maybe FilePath)
keptProgram key = cacheDirectory >>= \case
  Nothing -> pure Nothing
  Just dir -> do
    let exe = programs dir </> key
    there <- doesFileExist exe
    when there ((getCurrentTime >>= setModificationTime exe) `catch` ignored)
    pure (if there then Just exe else Nothing)

-- | Keeps an executable under a key, and with it the last thirty-two that
-- were used: they are of some megabytes each, and a change makes another.
keepProgram :: String -> FilePath -> IO ()
keepProgram key exe = cacheDirectory >>= \case
  Nothing -> pure ()
  Just dir -> (do
    createDirectoryIfMissing True (programs dir)
    -- through a temporary file of its own, as copyFile does
    copyFile exe (programs dir </> key)
    kept <- map (programs dir </>) <$> listDirectory (programs dir)
    unless (length kept <= 32) $ do
      dated <- forM kept (\f -> (,) f <$> getModificationTime f)
      forM_ (drop 32 (sortOn (Down . snd) dated)) (\(f, _) -> removeFile f `catch` ignored)) `catch` ignored

programs :: FilePath -> FilePath
programs dir = dir </> "programs"

-- Serialisation, derived ------------------------------------------------------------

-- | The body of a definition is decoded only if it is looked at, and so are
-- those of an instance's methods: a program uses a few of those of the
-- modules it imports, and hago check fewer.
instance Store TopBind where
  put (TopBind n vs ds t ar body shared l) = put n <> put vs <> put ds <> put t <> put ar <> later (put body) <> put shared <> put l
  get = TopBind <$> get <*> get <*> get <*> get <*> get <*> laterGet get <*> get <*> get

instance Store InstInfo where
  put (InstInfo i c vs ctx ts ms supers l) = put i <> put c <> put vs <> put ctx <> put ts <> later (put ms) <> put supers <> put l
  get = InstInfo <$> get <*> get <*> get <*> get <*> get <*> laterGet get <*> get <*> get

deriving instance Generic Pred
deriving instance Generic Scheme
deriving instance Generic Dict
deriving instance Generic VRef
deriving instance Generic CExpr
deriving instance Generic CBind
deriving instance Generic CRow
deriving instance Generic CPat
deriving instance Generic CStmt
deriving instance Generic ConInfo
deriving instance Generic DataInfo
deriving instance Generic Foreign
deriving instance Generic Embed
deriving instance Generic ClassInfo
deriving instance Generic Lit
deriving instance Generic SType
deriving instance Generic DataDecl
deriving instance Generic ConDecl
deriving instance Generic Assoc
deriving instance Generic InstHead
deriving instance Generic Record
deriving instance Generic Checked
deriving instance Generic Table
deriving instance Generic Renamed

instance Store Pred
instance Store Scheme
instance Store Dict
instance Store VRef
instance Store CExpr
instance Store CBind
instance Store CRow
instance Store CPat
instance Store CStmt
instance Store ConInfo
instance Store DataInfo
instance Store Foreign
instance Store Embed
instance Store ClassInfo
instance Store Lit
instance Store SType
instance Store DataDecl
instance Store ConDecl
instance Store Assoc
instance Store InstHead
instance Store Record
instance Store Checked
instance Store Table
instance Store Renamed
instance Store Iface
