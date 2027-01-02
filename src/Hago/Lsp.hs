{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE ScopedTypeVariables #-}

-- | hago lsp: what editors ask of a language, by the Language Server
-- Protocol, on the standard input and output.
--
-- Messages are answered in order, by one thread. A change is checked once
-- nothing else comes for a moment, with the text of the editor in place of
-- what the disk has, and with what the cache keeps of the other modules:
-- it is hago check, which takes less than what one waits for to ask.
module Hago.Lsp (serve) where

import Control.Concurrent (forkIO, newChan, readChan, writeChan)
import Control.Exception (IOException, SomeException, evaluate, try)
import Control.Monad (filterM, forM, forM_)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as B
import Data.Char (chr, isAlpha, isAlphaNum, isAscii, isHexDigit, isSpace, ord, toLower)
import Data.IORef
import Data.List (isPrefixOf, stripPrefix)
import qualified Data.Map as M
import Data.Maybe (fromMaybe, listToMaybe, mapMaybe)
import qualified Data.Text as T
import qualified Data.Text.Encoding as T
import Hago.Doc (Kind (..))
import Hago.Driver (Problem (..), SearchPath (..), problemsIn, searchPath, tokenWidth)
import Hago.Format (format)
import Hago.GoModule (goModRoot)
import Hago.Json
import Hago.Look (Outline (..), outline)
import Numeric (readHex, showHex)
import System.Directory (doesFileExist, getModificationTime)
import System.Exit (ExitCode (..), exitWith)
import System.FilePath (normalise, takeDirectory, (</>))
import System.IO
import System.Timeout (timeout)

-- | A file open in the editor: its address there, its version, its text, and
-- whether it is as the disk has it.
data Doc = Doc {docUri :: String, docVersion :: Json, docText :: String}

data Server = Server
  { svDocs :: IORef (M.Map FilePath Doc)
  , svShown :: IORef [FilePath]           -- ^ the files that the editor has problems of
  , svPaths :: IORef (M.Map FilePath (Maybe String, SearchPath))
    -- ^ the search path of each directory, with the state of its go.mod: to ask go for the packages takes long
  , svGiven :: [FilePath]                 -- ^ the directories given to hago lsp with -i
  , svStopped :: IORef Bool               -- ^ whether the editor asked to shut down
  }

-- | Serves an editor until it says exit, or closes the input.
serve :: [FilePath] -> String -> IO ()
serve given version = do
  hSetBinaryMode stdin True
  hSetBinaryMode stdout True
  hSetBuffering stdout (BlockBuffering Nothing)
  server <- Server <$> newIORef M.empty <*> newIORef [] <*> newIORef M.empty <*> pure given <*> newIORef False
  inbox <- newChan
  _ <- forkIO (let go = receive >>= \m -> writeChan inbox m >> maybe (pure ()) (const go) m in go)
  let -- what changed is checked when nothing comes for a tenth of a second
      loop changed = (if changed then timeout 100000 (readChan inbox) else Just <$> readChan inbox) >>= \case
        Nothing -> checkOpen server >> loop False
        Just Nothing -> pure ()
        Just (Just m) -> handle server version m >>= \c -> loop (changed || c)
  loop False

-- | The next message, or Nothing at the end of the input. One that is not
-- JSON is as an empty one, which asks for nothing.
receive :: IO (Maybe Json)
receive = header Nothing
  where
    header size = (try (B.hGetLine stdin) :: IO (Either IOException B.ByteString)) >>= \case
      Left _ -> pure Nothing
      Right l -> case B.unpack (B.dropWhileEnd isSpace l) of
        "" | Just n <- size -> body n
           | otherwise -> header size
        text | Just n <- stripPrefix "content-length:" (map toLower text) -> header (listToMaybe (map fst (reads n)))
             | otherwise -> header size
    body n = do
      bytes <- BS.hGet stdin n
      pure (if BS.length bytes < n then Nothing else Just (fromMaybe Null (parseJson (T.unpack (T.decodeUtf8With (\_ _ -> Just '\xFFFD') bytes)))))

send :: Json -> IO ()
send j = do
  let bytes = T.encodeUtf8 (T.pack (writeJson j))
  B.hPutStr stdout (B.pack ("Content-Length: " ++ show (BS.length bytes) ++ "\r\n\r\n"))
  BS.hPut stdout bytes
  hFlush stdout

notify :: String -> Json -> IO ()
notify method params = send (Object [("jsonrpc", Text "2.0"), ("method", Text method), ("params", params)])

-- | Does what a message says, and gives whether the files have to be
-- checked after it.
handle :: Server -> String -> Json -> IO Bool
handle server version m = case (textOf (m .: "method"), m .: "id") of
  (Nothing, _) -> pure False        -- an answer, and nothing is asked of the editor
  (Just method, Null) -> notified method
  (Just method, ident) -> do
    stopped <- readIORef (svStopped server)
    r <- if stopped then pure (Left (-32600, "hago lsp was asked to shut down")) else try (asked method >>= force) >>= \case
      Left (e :: SomeException) -> pure (Left (-32603, "hago lsp failed: " ++ show e))
      Right r -> pure r
    send (Object ([("jsonrpc", Text "2.0"), ("id", ident)] ++ case r of
      Right v -> [("result", v)]
      Left (code, why) -> [("error", Object [("code", Number code), ("message", Text why)])]))
    pure False
  where
    params = m .: "params"
    uri = fromMaybe "" (textOf (params .: "textDocument" .: "uri"))
    path = pathOf uri
    docs = svDocs server
    -- so that a failure is of this request, and not of writing its answer
    force r = r <$ evaluate (either (length . snd) (length . writeJson) r)

    asked method = case method of
      "initialize" -> pure (Right (Object
        [ ("capabilities", Object
            [ ("positionEncoding", Text "utf-16")
            , ("textDocumentSync", Object [("openClose", Bool True), ("change", Number 1), ("save", Bool True)])
            , ("documentFormattingProvider", Bool True)
            , ("documentSymbolProvider", Bool True) ])
        , ("serverInfo", Object [("name", Text "hago"), ("version", Text version)]) ]))
      "shutdown" -> Right Null <$ writeIORef (svStopped server) True
      "textDocument/formatting" -> withDoc $ \d -> case format path (docText d) of
        -- what does not parse is said as it is checked
        Left _ -> Null
        Right new -> List (edits (docText d) new)
      "textDocument/documentSymbol" -> withDoc (List . symbols . docText)
      _ -> pure (Left (-32601, "hago lsp does not have " ++ method))
    withDoc f = Right . maybe Null f . M.lookup path <$> readIORef docs

    notified = \case
      "textDocument/didOpen" -> case textOf (params .: "textDocument" .: "text") of
        Just text | not (null path) -> True <$ modifyIORef' docs (M.insert path (Doc uri (params .: "textDocument" .: "version") text))
        _ -> pure False
      "textDocument/didChange" -> case mapMaybe (textOf . (.: "text")) (listOf (params .: "contentChanges")) of
        [] -> pure False
        texts -> True <$ modifyIORef' docs (M.adjust (\d -> d {docText = last texts, docVersion = params .: "textDocument" .: "version"}) path)
      "textDocument/didClose" -> True <$ modifyIORef' docs (M.delete path)
      "textDocument/didSave" -> pure True
      "workspace/didChangeWatchedFiles" -> pure True
      "exit" -> readIORef (svStopped server) >>= \s -> hFlush stdout >> exitWith (if s then ExitSuccess else ExitFailure 1)
      _ -> pure False

-- Problems --------------------------------------------------------------------------

-- | Checks the files open, and what they import, and says what is wrong in
-- each, or that nothing is any more.
checkOpen :: Server -> IO ()
checkOpen server = do
  docs <- readIORef (svDocs server)
  differs <- M.fromList <$> filterM (\(f, d) -> (/= Just (docText d)) <$> onDisk f) (M.toList docs)
  let pathFor f = (\p -> p {spUnsaved = Just (fmap docText differs)}) <$> searchPathOf server (takeDirectory f)
  result <- try (problemsIn pathFor (M.keys docs) >>= \ps -> ps <$ evaluate (length (show ps)))
  case result of
    Left (e :: SomeException) -> notify "window/logMessage" (Object [("type", Number 1), ("message", Text ("hago lsp: the check failed: " ++ show e))])
    Right problems -> do
      let found = M.fromListWith (flip (++)) [(f, [p]) | (f, p) <- mapMaybe (placed (M.keys docs)) problems]
      before <- readIORef (svShown server)
      let files = M.unions [found, M.map (const []) docs, M.fromList [(f, []) | f <- before]]
      forM_ (M.toList files) $ \(f, ps) -> do
        text <- maybe (fromMaybe "" <$> onDisk f) (pure . docText) (M.lookup f docs)
        notify "textDocument/publishDiagnostics" (Object
          ([("uri", Text (maybe (uriOf f) docUri (M.lookup f docs)))]
            ++ [("version", docVersion d) | Just d <- [M.lookup f docs], docVersion d /= Null]
            ++ [("diagnostics", List (map (diagnostic (lines text)) ps))]))
      writeIORef (svShown server) (M.keys found)
  where
    -- one without a place, which is of the whole program, goes at the start of its file
    placed open p = case prAt p of
      Just (f, _, _) -> Just (normalise f, p)
      Nothing -> case [(f, rest) | f <- open, Just rest <- [stripPrefix (f ++ ": ") (prText p)]] of
        (f, rest) : _ -> Just (f, p {prText = rest})
        [] | "and " `isPrefixOf` prText p -> Nothing
           | otherwise -> (\f -> (f, p)) <$> listToMaybe open

diagnostic :: [String] -> Problem -> Json
diagnostic ls p = Object
  [ ("range", case prAt p of
      Just (_, l, c) ->
        let line = lineOf ls l
            from = indexAt line c
         in range (l - 1, units (take from line)) (l - 1, units (take (from + tokenWidth (drop from line)) line))
      Nothing -> range (0, 0) (0, 0))
  , ("severity", Number (if prWarning p then 2 else 1))
  , ("source", Text "hago")
  , ("message", Text (prText p)) ]

onDisk :: FilePath -> IO (Maybe String)
onDisk f = (try (T.unpack . T.decodeUtf8With (\_ _ -> Just '\xFFFD') <$> BS.readFile f) :: IO (Either IOException String)) >>= pure . either (const Nothing) Just

-- | The search path of a directory, as it was, while its go.mod is.
searchPathOf :: Server -> FilePath -> IO SearchPath
searchPathOf server dir = do
  root <- goModRoot dir
  stamp <- forM root $ \r -> concat <$> forM ["go.mod", "go.sum"] (\f -> do
    there <- doesFileExist (r </> f)
    if there then show <$> getModificationTime (r </> f) else pure "")
  known <- M.lookup dir <$> readIORef (svPaths server)
  case known of
    Just (s, p) | s == stamp -> pure p
    _ -> do
      p <- searchPath (svGiven server) dir
      p <$ modifyIORef' (svPaths server) (M.insert dir (stamp, p))

-- Places ----------------------------------------------------------------------------

-- | A range, of lines and columns from 0.
range :: (Int, Int) -> (Int, Int) -> Json
range from to = Object [("start", position from), ("end", position to)]
  where position (l, c) = Object [("line", Number (fromIntegral (max 0 l))), ("character", Number (fromIntegral c))]

lineOf :: [String] -> Int -> String
lineOf ls l = fromMaybe "" (listToMaybe (drop (l - 1) ls))

-- | How many characters of a line are before a column of hago's, which
-- counts a tab as up to the next multiple of eight.
indexAt :: String -> Int -> Int
indexAt line column = length (takeWhile (< column) (take (length line) (scanl step 1 line)))
  where step c ch = if ch == '\t' then ((c - 1) `div` 8 + 1) * 8 + 1 else c + 1

-- | The length of a text as the protocol counts it, in units of UTF-16.
units :: String -> Int
units = sum . map (\c -> if ord c > 0xFFFF then 2 else 1)

-- | What changes one text into another: the lines between those that are the
-- same at the start and at the end.
edits :: String -> String -> [Json]
edits old new
  | old == new = []
  | otherwise = [Object [("range", range (from, 0) (to, 0)), ("newText", Text (concat (middle newLines)))]]
  where
    oldLines = whole old
    newLines = whole new
    from = length (takeWhile id (zipWith (==) oldLines newLines))
    end = length (takeWhile id (zipWith (==) (reverse (drop from oldLines)) (reverse (drop from newLines))))
    to = length oldLines - end
    middle ls = take (length ls - from - end) (drop from ls)
    -- each line with its end
    whole t = case break (== '\n') t of
      (l, _ : rest) -> (l ++ "\n") : whole rest
      ("", []) -> []
      (l, []) -> [l]

symbols :: String -> [Json]
symbols src =
  [ Object
      [ ("name", Text (olName o))
      , ("kind", Number (case olKind o of { KType -> 23; KClass -> 11; KValue -> 12; KOther -> 19 }))
      , ("range", range (a - 1, 0) (b - 1, units (lineOf ls b)))
      , ("selectionRange", range (a - 1, 0) (a - 1, units (lineOf ls a))) ]
  | o <- outline src, let (a, b) = olLines o ]
  where ls = lines src

-- Addresses -------------------------------------------------------------------------

-- | The file of a file: address; empty for any other.
pathOf :: String -> FilePath
pathOf uri = case stripPrefix "file://" uri of
  Nothing -> ""
  -- file:///c%3A/dir, in Windows
  Just rest -> case decode (dropWhile (/= '/') rest) of
    '/' : d : ':' : more | isAlpha d -> normalise (d : ':' : more)
    p -> normalise p
  where
    decode = T.unpack . T.decodeUtf8With (\_ _ -> Just '\xFFFD') . bytes
    bytes = B.pack . unescape . T.unpack . T.decodeLatin1 . T.encodeUtf8 . T.pack
    unescape = \case
      '%' : a : b : rest | isHexDigit a, isHexDigit b, (n, _) : _ <- readHex [a, b] -> chr n : unescape rest
      c : rest -> c : unescape rest
      [] -> []

uriOf :: FilePath -> String
uriOf path = "file://" ++ concatMap escape (B.unpack (T.encodeUtf8 (T.pack (rooted (map slash path)))))
  where
    rooted p = if take 1 p == "/" then p else '/' : p
    slash c = if c == '\\' then '/' else c
    escape c
      | isAscii c && isAlphaNum c || c `elem` "/-._~" = [c]
      | otherwise = '%' : (if length hex < 2 then '0' : hex else hex)
      where hex = showHex (ord c) ""
