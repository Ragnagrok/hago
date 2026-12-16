-- | The files a program has inside, declared with
-- @foreign import go embed "PATH" name :: String@ (a ByteString, or a list of
-- pairs of path and contents for a directory or a pattern), as Go's
-- @//go:embed@. The rules of which files can be embedded are Go's
-- (resolveEmbed in cmd/go), so that what is embedded in a module is also in
-- the package others get.
--
-- The generated Go has the contents as string literals, not a @//go:embed@
-- of its own, which needs the files in the directory of the Go file or below
-- it: so it stays one file that go build takes wherever it is. The binary is
-- the same.
module Hago.Files (findFiles, appendFiles) where

import Control.Exception (IOException, try)
import Control.Monad (filterM)
import qualified Data.ByteString as B
import qualified Data.ByteString.Builder as BB
import qualified Data.ByteString.Builder.Prim as P
import Data.ByteString.Builder.Prim ((>$<), (>*<))
import Data.List (intercalate, isPrefixOf, sort, stripPrefix)
import Hago.Core (Embed (..))
import Hago.Suggest (didYouMean)
import System.Directory (doesDirectoryExist, doesFileExist, doesPathExist, listDirectory, pathIsSymbolicLink)
import System.FilePath (normalise, takeDirectory, takeFileName, (</>))
import System.IO (IOMode (..), withBinaryFile)

-- | The files an import embeds, by their paths from the directory of the
-- .hgo file that declares it, in order, and from here; or what is wrong. One
-- file if it is not for several (a String or a ByteString), and its path is
-- then only that; for several, *, ? and [...] in it match part of a name, as
-- in Go, and a directory is every file in it.
findFiles :: Bool -> Embed -> IO (Either String [(FilePath, FilePath)])
findFiles several (Embed (source, _, _) written _)
  | null written = failed "the path of the file to embed is empty" ""
  | "/" `isPrefixOf` path = failed "the path of a file to embed cannot be absolute" ("Write it from " ++ place ++ ".")
  | ".." `elem` parts = failed "the path of a file to embed cannot go up with .."
      ("As with Go's //go:embed, the file has to be in " ++ place ++ " or below it, so that it goes wherever its package does.")
  | any (`elem` ["", "."]) parts = failed "the path of a file to embed cannot have . or empty parts"
      ("Write it as in Go, " ++ show (intercalate "/" (if null named then ["dir", "page.html"] else named)) ++ (if several then "; \"*\" is everything in the directory." else "."))
  | not several = single
  | otherwise = matches "" parts >>= \found -> if null found then missing else collect found
  where
    -- what is typed at the prompt is in no file
    place = if "<" `isPrefixOf` source then "the current directory" else "the directory of " ++ takeFileName source
    named = filter (`notElem` ["", "."]) parts
    (hiddenToo, path) = case stripPrefix "all:" written of
      Just p | several -> (True, p)
      _ -> (False, written)
    parts = split path
    -- what is wrong, and after the line quoted, what to do
    failed wrong advice = pure (Left (wrong ++ (if null advice then "" else "\n\n" ++ advice)))
    at rel = normalise (takeDirectory source </> rel)
    below dir n = if null dir then n else dir ++ "/" ++ n

    single = do
      isDir <- doesDirectoryExist (at path)
      there <- doesPathExist (at path)
      link <- linkIn parts
      case link of
        _ | not there -> missing
        Just l -> linked l
        Nothing
          | isDir -> failed (path ++ " is a directory, not a file") ("The files in it are a list of each one's path and contents: " ++ lists ++ ".")
          | otherwise -> foreignModule [path] (pure (Right [(path, at path)]))

    -- what is missing: the first part of the path that is not there, and
    -- the names in its directory it may be a misspelling of
    missing = do
      (dir, part, rest) <- firstMissing "" parts
      names <- listDirectory (at dir)
      pure . Left $ "there is no file " ++ (if several && any isWild path then "that matches " else "") ++ path ++ " in " ++ place
        ++ (if several || not (any isWild path) then "" else "\n\nThe files that match a pattern are a list of each one's path and contents: " ++ lists ++ ".")
        ++ didYouMean (written' dir part rest) [written' dir n rest | not (any isWild part), part `notElem` names, n <- names]
      where
        written' dir part rest = intercalate "/" ([dir | not (null dir)] ++ part : rest)
    lists = "[(String, String)] or [(String, ByteString)]"
    firstMissing dir = \ps -> case ps of
      [p] -> pure (dir, p, [])
      p : rest -> do
        there <- doesDirectoryExist (at (below dir p))
        if there then firstMissing (below dir p) rest else pure (dir, p, rest)
      [] -> pure (dir, "", [])
    isWild c = c `elem` "*?["

    -- the paths that match a pattern, a part at a time
    matches dir ps = case ps of
      [] -> pure [dir]
      p : rest -> do
        isDir <- doesDirectoryExist (at (if null dir then "." else dir))
        names <- if isDir then sort <$> listDirectory (at (if null dir then "." else dir)) else pure []
        concat <$> mapM (\n -> matches (below dir n) rest) (filter (glob p) names)

    -- the files matched, and those in the directories matched
    collect found = do
      links <- filterM (isLink . at) (concatMap prefixes found)
      case links of
        l : _ -> linked l
        [] -> foreignModule found $ do
          files <- concat <$> mapM (\f -> doesDirectoryExist (at f) >>= \d -> if d then walk f else pure [f]) found
          pure $ if null files
            then Left (intercalate ", " found ++ " has no file to embed" ++ (if hiddenToo then "" else "\n\nThose whose names start with . or _ are left out, unless the path is \"all:" ++ path ++ "\"."))
            else Right [(f, at f) | f <- dedupe (sort files)]
    walk dir = do
      names <- sort <$> listDirectory (at dir)
      fmap concat . mapM (entry . below dir) $ [n | n <- names, n `notElem` versionControl, hiddenToo || take 1 n `notElem` [".", "_"]]
    entry f = do
      link <- isLink (at f)
      isDir <- doesDirectoryExist (at f)
      nested <- doesFileExist (at f </> "go.mod")
      case () of
        _ | link || (isDir && nested) -> pure []
          | isDir -> walk f
          | otherwise -> pure [f]
    dedupe = foldr (\x xs -> if take 1 xs == [x] then xs else x : xs) []

    -- a symbolic link is not in what Go packs of a module, nor the files of
    -- another module below it, nor those of version control
    linkIn ps = do
      links <- filterM (isLink . at) (prefixes (intercalate "/" ps))
      pure (case links of { l : _ -> Just l; [] -> Nothing })
    linked l = failed (l ++ " is a symbolic link, which cannot be embedded") "As with Go's //go:embed, since a package that go get brings does not have it. Embed what it points at."
    foreignModule fs ok = do
      others <- filterM (\d -> doesFileExist (at d </> "go.mod")) (concatMap prefixes fs)
      case (others, [f | f <- fs, any (`elem` versionControl) (split f)]) of
        (d : _, _) -> failed (d ++ " is another Go module, whose files this one cannot embed") "It has a go.mod of its own, and as with Go's //go:embed, its files are not part of this package."
        (_, f : _) -> failed (f ++ " is version control's, and cannot be embedded") ""
        _ -> ok
    prefixes f = scanl1 below (split f)
    isLink f = either (\e -> const False (e :: IOException)) id <$> try (pathIsSymbolicLink f)

versionControl :: [String]
versionControl = [".git", ".hg", ".svn", ".bzr"]

split :: String -> [String]
split s = case break (== '/') s of
  (a, _ : rest) -> a : split rest
  (a, []) -> [a]

-- | Whether a name matches a part of a pattern, as Go's path.Match: * is any
-- characters, ? is one, [a-z] one of those and [^a-z] one of the others, and
-- a backslash takes the next as it is.
glob :: String -> String -> Bool
glob pat s = case (pat, s) of
  ([], _) -> null s
  ('*' : ps, _) -> any (glob ps) (suffixes s)
  ('?' : ps, _ : cs) -> glob ps cs
  ('[' : ps, c : cs) ->
    let (negated, ps') = maybe (False, ps) ((,) True) (stripPrefix "^" ps)
        (ranges, rest) = ranged ps'
     in (any (\(a, b) -> a <= c && c <= b) ranges /= negated) && glob rest cs
  ('\\' : p : ps, c : cs) -> p == c && glob ps cs
  (p : ps, c : cs) -> p == c && glob ps cs
  _ -> False
  where
    suffixes t = t : case t of { _ : more -> suffixes more; [] -> [] }
    ranged ps = case ps of
      ']' : rest -> ([], rest)
      [] -> ([], [])
      _ -> let (a, ps') = one ps
               (b, ps'') = maybe (a, ps') one (stripPrefix "-" ps')
               (more, rest) = ranged ps''
            in ((a, b) : more, rest)
    one ps = case ps of
      '\\' : c : rest -> (c, rest)
      c : rest -> (c, rest)
      [] -> ('\0', [])

-- | Writes after the Go of a program the contents of each file it embeds, as
-- a string variable of the name given. Go's compiler takes a long string
-- joined from pieces in a fifth of the time it takes one written whole
-- (100 MB: 4 s and 19 s).
appendFiles :: FilePath -> [(String, FilePath)] -> IO ()
appendFiles _ [] = pure ()
appendFiles out files = withBinaryFile out AppendMode $ \h -> mapM_ (\(name, f) -> B.readFile f >>= BB.hPutBuilder h . variable name) files
  where
    variable name b = BB.string7 ("\nvar " ++ name ++ " = ") <> literals b <> BB.char7 '\n'
    literals b = case B.splitAt 65536 b of
      (piece, rest) | B.null rest -> literal piece
                    | otherwise -> literal piece <> BB.string7 " +\n\t" <> literals rest
    literal piece = BB.char7 '"' <> P.primMapByteStringBounded character piece <> BB.char7 '"'
    character = P.condB (\c -> c >= 32 && c < 127 && c /= 34 && c /= 92) (P.liftFixedToBounded P.word8) $
      P.condB (== 10) (P.liftFixedToBounded (const ('\\', 'n') >$< P.char7 >*< P.char7))
        (P.liftFixedToBounded ((\c -> ('\\', ('x', c))) >$< P.char7 >*< P.char7 >*< P.word8HexFixed))
