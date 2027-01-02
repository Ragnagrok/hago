{-# LANGUAGE CPP #-}
-- | What hago needs of the machine it runs in: its text as UTF-8, whatever the
-- machine says, and Go, its own if it was installed with one.
module Hago.Host (prepare, orNoGo, versions, hagoVersion, nowhere) where

import Control.Exception (IOException, handleJust, try)
import Control.Monad (guard)
import GHC.IO.Encoding (mkTextEncoding, setFileSystemEncoding, setForeignEncoding, setLocaleEncoding)
import System.Directory (doesFileExist, exeExtension, findExecutable)
import System.Environment (getExecutablePath, lookupEnv, setEnv)
import System.Exit (ExitCode (..), exitFailure)
import System.FilePath (searchPathSeparator, takeDirectory, (<.>), (</>))
import System.Info (os)
import System.IO (hPutStrLn, hSetEncoding, stderr, stdin, stdout, utf8)
import System.IO.Error (ioeGetFileName, isDoesNotExistError)
import System.Process (readProcessWithExitCode)

-- | To run before anything else, the arguments included: a source file is
-- UTF-8 also where the locale is C, as in most containers, or a code page of
-- Windows. What is not UTF-8 in a file's name comes out as it came in.
prepare :: IO ()
prepare = do
  setLocaleEncoding utf8
  names <- mkTextEncoding "UTF-8//ROUNDTRIP"
  setFileSystemEncoding names
  -- and what is given to other programs, that would lose what is not ASCII
  setForeignEncoding names
  mapM_ (`hSetEncoding` names) [stdin, stdout, stderr]
  own <- ownGo
  mapM_ (\dir -> lookupEnv "PATH" >>= setEnv "PATH" . maybe dir ((dir ++ [searchPathSeparator]) ++)) own

-- | The Go that hago's installer leaves beside it where there was none, or an
-- old one: DIR/go for DIR/bin/hago. It goes before any other.
ownGo :: IO (Maybe FilePath)
ownGo = do
  exe <- getExecutablePath
  let dir = takeDirectory (takeDirectory exe) </> "go" </> "bin"
  -- a go/bin may also be where go install leaves programs
  there <- doesFileExist (dir </> "go" <.> exeExtension)
  pure (dir <$ guard there)

-- | Runs a command, which ends saying what is missing if there is no Go.
orNoGo :: IO a -> IO a
orNoGo = handleJust noGo (const (hPutStrLn stderr message >> exitFailure))
  where
    noGo e = guard (isDoesNotExistError e && ioeGetFileName e == Just "go")
    message = "hago: there is no go in the PATH: Hago compiles to Go, and needs Go 1.27 or later, from go.dev/dl"

hagoVersion :: String
hagoVersion = CURRENT_PACKAGE_VERSION

-- | hago's version, and that of the Go it uses.
versions :: IO String
versions = do
  go <- try (readProcessWithExitCode "go" ["env", "GOVERSION"] "") :: IO (Either IOException (ExitCode, String, String))
  at <- findExecutable "go"
  pure $ "hago " ++ hagoVersion ++ "\n" ++ case (go, at) of
    (Right (ExitSuccess, v, _), Just path) -> takeWhile (/= '\n') v ++ " (" ++ path ++ ")\n"
    _ -> "no go in the PATH: it needs Go 1.27 or later, from go.dev/dl\n"

-- | The file that is always empty, in Windows by the name that GHC opens it by.
nowhere :: FilePath
nowhere = if os == "mingw32" then "\\\\.\\NUL" else "/dev/null"
