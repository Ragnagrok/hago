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
import Data.Char (chr, isAlpha, isAlphaNum, isAscii, isDigit, isHexDigit, isSpace, isUpper, ord, toLower)
import Data.IORef
import Data.List (dropWhileEnd, intercalate, isPrefixOf, stripPrefix)
import qualified Data.Map as M
import Data.Maybe (fromMaybe, listToMaybe, mapMaybe)
import qualified Data.Text as T
import qualified Data.Text.Encoding as T
import Hago.Doc (Kind (..))
import Hago.Cache (cacheDirectory)
import Hago.Driver (Looked (..), Looker (..), Problem (..), SearchPath (..), isLibraryFile, libraryModules, lookAt, problemsIn, searchPath, tokenWidth)
import Hago.Format (format, isCodeAt)
import Hago.GoModule (goModRoot)
import Hago.Json
import Hago.Look
import Numeric (readHex, showHex)
import System.Directory (createDirectoryIfMissing, doesFileExist, getModificationTime)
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
  , svLooked :: IORef (M.Map FilePath (String, Looked))
    -- ^ each file open, as it was the last time that it could be checked, with its key in the cache
  , svGiven :: [FilePath]                 -- ^ the directories given to hago lsp with -i
  , svStopped :: IORef Bool               -- ^ whether the editor asked to shut down
  }

-- | Serves an editor until it says exit, or closes the input.
serve :: [FilePath] -> String -> IO ()
serve given version = do
  hSetBinaryMode stdin True
  hSetBinaryMode stdout True
  hSetBuffering stdout (BlockBuffering Nothing)
  server <- Server <$> newIORef M.empty <*> newIORef [] <*> newIORef M.empty <*> newIORef M.empty <*> pure given <*> newIORef False
  inbox <- newChan
  _ <- forkIO (let go = receive >>= \m -> writeChan inbox m >> maybe (pure ()) (const go) m in go)
  let -- what changed is checked when nothing comes for a tenth of a second
      loop changed = (if changed then timeout 100000 (readChan inbox) else Just <$> readChan inbox) >>= \case
        Nothing -> checkOpen server >> loop False
        Just Nothing -> pure ()
        -- a question is about what was typed before it
        Just (Just m) | changed, asks m -> checkOpen server >> handle server version m >>= loop
                      | otherwise -> handle server version m >>= \c -> loop (changed || c)
      asks m = maybe False (`elem` ["textDocument/hover", "textDocument/definition", "textDocument/completion", "textDocument/codeAction"]) (textOf (m .: "method"))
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
            , ("documentSymbolProvider", Bool True)
            , ("hoverProvider", Bool True)
            , ("definitionProvider", Bool True)
            , ("completionProvider", Object [("triggerCharacters", List [Text "."])])
            , ("codeActionProvider", Object [("codeActionKinds", List [Text "quickfix"])]) ])
        , ("serverInfo", Object [("name", Text "hago"), ("version", Text version)]) ]))
      "shutdown" -> Right Null <$ writeIORef (svStopped server) True
      "textDocument/formatting" -> withDoc $ \d -> case format path (docText d) of
        -- what does not parse is said as it is checked
        Left _ -> Null
        Right new -> List (edits (docText d) new)
      "textDocument/documentSymbol" -> withDoc (List . symbols . docText)
      "textDocument/hover" -> atName $ \d lk f -> pure $ case describe lk f of
        ([], []) -> Null
        (code, doc) -> Object
          [ ("contents", Object [("kind", Text "markdown"), ("value", Text (intercalate "\n" (["```haskell" | not (null code)] ++ code ++ ["```" | not (null code)] ++ [""] ++ doc)))])
          , ("range", rangeOn d f) ]
      "textDocument/definition" -> atName $ \d lk f -> case definitionIn lk (fdTarget f) of
        Nothing -> pure Null
        Just (home, (l, c)) -> do
          target <- maybe (pure (Just (path, docText d))) (sourceOf lk) home
          pure $ case target of
            Nothing -> Null
            Just (file, src) ->
              let line = lineOf (lines src) l
                  from = indexAt line c
               in Object [("uri", Text (if file == path then docUri d else uriOf file)), ("range", range (l - 1, units (take from line)) (l - 1, units (take (from + tokenWidth (drop from line)) line)))]
      "textDocument/completion" -> withDocIO (\d -> complete server path d (placeIn d (params .: "position")))
      "textDocument/codeAction" -> withDocIO (\d -> do
        lk <- fmap snd . M.lookup path <$> readIORef (svLooked server)
        pure (List (actions d lk (params .: "range" .: "start" .: "line") (listOf (params .: "context" .: "diagnostics")))))
      _ -> pure (Left (-32601, "hago lsp does not have " ++ method))
    withDocIO f = Right <$> (maybe (pure Null) f . M.lookup path =<< readIORef docs)
    -- the name that is asked about, in the file as it was looked at
    atName f = withDocIO $ \d -> (M.lookup path <$> readIORef (svLooked server)) >>= \case
      Just (_, lk) | Just found <- nameAt lk (docText d) (placeIn d (params .: "position")) -> f d lk found
      _ -> pure Null
    rangeOn d f = range (at (fdFrom f)) (at (fdTo f))
      where
        line = lineOf (lines (docText d)) (fdLine f)
        at c = (fdLine f - 1, units (take (indexAt line c) line))
    withDoc f = Right . maybe Null f . M.lookup path <$> readIORef docs

    notified = \case
      "textDocument/didOpen" -> case textOf (params .: "textDocument" .: "text") of
        Just text | not (null path) -> True <$ modifyIORef' docs (M.insert path (Doc uri (params .: "textDocument" .: "version") text))
        _ -> pure False
      "textDocument/didChange" -> case mapMaybe (textOf . (.: "text")) (listOf (params .: "contentChanges")) of
        [] -> pure False
        texts -> True <$ modifyIORef' docs (M.adjust (\d -> d {docText = last texts, docVersion = params .: "textDocument" .: "version"}) path)
      "textDocument/didClose" -> True <$ modifyIORef' docs (M.delete path) <* modifyIORef' (svLooked server) (M.delete path)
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
  let pathFor f = (\p -> p {spUnsaved = Just (fmap docText differs), spLook = Just looker}) <$> searchPathOf server (takeDirectory f)
      -- what an editor will ask of a file, kept until it changes
      looker = Looker
        { loWants = \f key -> if M.member f docs then maybe True ((/= key) . fst) . M.lookup f <$> readIORef (svLooked server) else pure False
        , loSees = \f key lk -> atomicModifyIORef' (svLooked server) (\m -> (M.insert f (key, lk) m, ())) }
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

-- | The file of a module that what was looked at uses, with its source: of
-- one that is compiled into hago, a copy beside what it keeps.
sourceOf :: Looked -> String -> IO (Maybe (FilePath, String))
sourceOf lk m = case [(p, s) | (n, p, s, _) <- lkUnits lk, n == m] of
  (p, s) : _ | isLibraryFile p -> cacheDirectory >>= \case
    Nothing -> pure Nothing
    Just dir -> do
      let file = dir </> "sources" </> p
      there <- onDisk file
      written <- if there == Just s then pure (Right ()) else try (createDirectoryIfMissing True (takeDirectory file) >> BS.writeFile file (T.encodeUtf8 (T.pack s)))
      pure (case written of { Left (_ :: IOException) -> Nothing; Right () -> Just (file, s) })
             | otherwise -> pure (Just (p, s))
  [] -> pure Nothing

-- Completion ------------------------------------------------------------------------

-- | What can be written at a place. The file is checked with a hole there,
-- whose type says what fits; while it has errors of syntax, what was in
-- scope the last time is offered.
complete :: Server -> FilePath -> Doc -> (Int, Int) -> IO Json
complete server path d (l, column)
  | not (isCodeAt (docText d) (length (unlines before) + cursor - 1)) || any isDigit (take 1 word) = pure Null
  | "import " `isPrefixOf` line = withLast $ \lk -> case break (== '(') upTo of
      (_, "") -> offer start (moduleNames (M.keys libraryModules) word)
      (h, _) -> offer start (exportsOfModule lk (concat (take 1 [w | w <- drop 1 (words h), w /= "qualified"])) start)
  -- a field, of what is before the dot, which is looked at without it
  | (_, '.' : base) <- break (== '.') (reverse word), not (any isUpper (take 1 word)) = do
      let from = cursor - length word
          at = from + maybe 0 id (listToMaybe [i | (i, '.') <- reverse (zip [0 ..] (reverse base))])
      looked <- lookWith (take (cursor - length start - 1) line ++ rest)
      withLast' looked (\lk -> offer start (fieldsAt lk (l, columnAt line at) start))
  | otherwise = do
      looked <- lookWith (take (cursor - length word) line ++ holeName ++ rest)
      withLast' looked (\lk -> offer start (completions lk word))
  where
    ls = lines (docText d)
    (before, line) = (take (l - 1) ls, lineOf ls l)
    cursor = indexAt line column
    (upTo, after) = splitAt cursor line
    isWord c = isAlphaNum c || c `elem` "_'"
    word = reverse (takeWhile (\c -> isWord c || c == '.') (reverse upTo))
    start = reverse (takeWhile isWord (reverse word))
    rest = dropWhile isWord after
    withLast f = maybe Null (f . snd) . M.lookup path <$> readIORef (svLooked server)
    withLast' looked f = maybe (withLast f) (pure . f) looked
    lookWith text = do
      seen <- newIORef Nothing
      dirs <- searchPathOf server (takeDirectory path)
      docs <- readIORef (svDocs server)
      lookAt dirs { spUnsaved = Just (M.insert path (unlines (before ++ [text] ++ drop l ls)) (fmap docText docs))
                  , spLook = Just (Looker (\f _ -> pure (f == path)) (\_ _ lk -> writeIORef seen (Just lk))) } path
      readIORef seen
    offer typed items = Object
      [ ("isIncomplete", Bool (length items > most))
      , ("items", List
          [ Object ([ ("label", Text (itText i)), ("kind", Number (kindOf (itKind i))), ("sortText", Text (replicate (4 - length (show n)) '0' ++ show n))
                    , ("textEdit", Object [("range", range (l - 1, units (take (cursor - length typed) line)) (l - 1, units (take (length line - length rest) line))), ("newText", Text (itText i))]) ]
                    ++ [("detail", Text (itType i)) | not (null (itType i))])
          | (n, i) <- zip [0 :: Int ..] (take most items) ]) ]
    most = 200
    kindOf = \case { AFunction -> 3; AConstructor -> 4; AField -> 5; AVariable -> 6; AClass -> 8; AModule -> 9; AKeyword -> 14; AType -> 22 }

-- Changes ---------------------------------------------------------------------------

-- | What can be done about the problems at a place, out of what they say
-- themselves, and a signature for a definition there that has none.
actions :: Doc -> Maybe Looked -> Json -> [Json] -> [Json]
actions d looked at problems = concatMap ofProblem problems ++
  [ action ("Add the signature " ++ sig) [] [insertAt line (sig ++ "\n")] | Just lk <- [looked], lkSource lk == docText d, (_, line, sig) <- unsigned lk, Just (line - 1) == intOf at ]
  where
    src = docText d
    ofProblem p =
      let said = lines (fromMaybe "" (textOf (p .: "message")))
          imports = [(m, name) | l <- said, Just r <- [stripPrefix "    import " l], (m, ' ' : '(' : name') <- [break (== ' ') r], let name = takeWhile (/= ')') name']
          near = concat [commas (dropWhileEnd (== '?') r) | l <- said, start <- ["Did you mean one of these? ", "Did you mean "], Just r <- [stripPrefix start l], start /= "Did you mean " || not ("one of these" `isPrefixOf` r)]
       in [action ("Import " ++ name ++ " from " ++ m) [p] [if there then replaceLine line text else insertAt line (text ++ "\n")] | (m, name) <- imports, let (line, there, text) = importing src m name]
            ++ [action ("Write " ++ n) [p] [Object [("range", p .: "range"), ("newText", Text n)]] | n <- near, marked p `elem` concatMap words (take 1 said), not (null (marked p))]
    commas s = case break (== ',') s of
      (a, ',' : ' ' : r) -> a : commas r
      (a, _) -> [a]
    -- the text that a problem marks
    marked p = case (intOf (p .: "range" .: "start" .: "line"), intOf (p .: "range" .: "start" .: "character"), intOf (p .: "range" .: "end" .: "character")) of
      (Just l, Just a, Just b) -> let line = lineOf (lines src) (l + 1) in take (fromUnits line b - fromUnits line a) (drop (fromUnits line a) line)
      _ -> ""
    insertAt line text = Object [("range", range (line - 1, 0) (line - 1, 0)), ("newText", Text text)]
    replaceLine line text = Object [("range", range (line - 1, 0) (line - 1, units (lineOf (lines src) line))), ("newText", Text text)]
    action title ps es = Object ([("title", Text title), ("kind", Text "quickfix"), ("edit", Object [("changes", Object [(docUri d, List es)])])] ++ [("diagnostics", List ps) | not (null ps)])

-- Problems, in the protocol ---------------------------------------------------------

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

-- | The column of hago's of a character of a line, from 0.
columnAt :: String -> Int -> Int
columnAt line i = foldl (\c ch -> if ch == '\t' then ((c - 1) `div` 8 + 1) * 8 + 1 else c + 1) 1 (take i line)

-- | How many characters are in the first units of a line.
fromUnits :: String -> Int -> Int
fromUnits line n = length (takeWhile (<= n) (drop 1 (scanl (\u c -> u + units [c]) 0 line)))

-- | The line and column of hago's of a position of the protocol.
placeIn :: Doc -> Json -> (Int, Int)
placeIn d p = (l + 1, columnAt line (fromUnits line (fromMaybe 0 (intOf (p .: "character")))))
  where
    l = fromMaybe 0 (intOf (p .: "line"))
    line = lineOf (lines (docText d)) (l + 1)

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
