{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE ScopedTypeVariables #-}

-- | hago fmt, as gofmt: it keeps the author's lines, and lays out what is on
-- them. Every line keeps its tokens and comments; what changes is
--
-- * the indentation: an item of a layout block (a declaration, a statement
--   of a do, an alternative of a case) starts at its block's column, and the
--   lines that go on with an item move as far as its block moved, so that
--   what the author aligned inside an item stays aligned. A block whose
--   first item is on the line after the keyword that opens it (where, let,
--   do, of, \case) goes two columns in from that keyword's line, and the
--   top-level one at the first column; one whose first item follows its
--   keyword on the same line is where that item lands. Either way a block
--   stays to the right of every line that ends it by being less indented, so
--   the layout rule reads the same blocks;
-- * the spaces between the tokens of a line: one between words and around
--   operators, none inside brackets that close on the same line (one after
--   an opening bracket that closes on another, as in [ 1 / , 2 / ]), none
--   before a comma and one after it, none after a unary minus, a lambda's
--   backslash, a bang or around an as-pattern's @;
-- * alignment: where consecutive lines have their =, ->, <-, :: or comment
--   at the end of the line in the same column, they keep it in one column,
--   the one the longest needs; nothing else is aligned;
-- * whitespace: tabs, whitespace at the ends of lines, and blank lines in a
--   row, as before ('layoutOnly').
--
-- A comment on a line of its own goes to the indentation of the code line
-- after it when it was there, or to the one before it. A file with a string
-- or comment that goes over lines and shares a line with code keeps its
-- layout and only gets the whitespace changes. Before giving its result,
-- 'format' checks that the result parses to the same syntax tree, that the
-- comments are the same, and that formatting it again changes nothing.
module Hago.Format (format, comments, isCodeAt) where

import Data.Char (isAlpha, isAlphaNum, isDigit, isSpace)
import Data.Data (Data, gmapT)
import Data.List (dropWhileEnd, sortOn)
import qualified Data.Map as M
import Data.Maybe (fromMaybe, listToMaybe, mapMaybe)
import Data.Typeable (cast)
import Hago.Lexer (Tok (..), Token (..), layout, lexChar, lexer)
import Hago.Parser (parseModule)
import Hago.Syntax hiding (Item)

-- | The source formatted, or why it cannot be: it does not parse, or (a bug
-- in hago fmt) the result would not keep the program or its comments.
format :: FilePath -> String -> Either String String
format path src = do
  before <- parseModule path src
  let spaced = layoutOnly src
      out = fromMaybe spaced (layoutCode spaced)
  -- what is laid out already is as it was, and there is nothing to check
  if spaced == src && out == src then pure src else checked before out
  where
    checked before out = do
      after <- either (\e -> Left (path ++ ": hago fmt made a file that does not parse (a bug in hago fmt): " ++ e)) Right (parseModule path out)
      check (shape before == shape after) "changed the syntax tree"
      check (map snd (comments src) == map snd (comments out)) "changed a comment"
      check (fromMaybe out (layoutCode out) == out) "does not give the same file when run again"
      pure out
    check ok what = if ok then Right () else Left (path ++ ": hago fmt " ++ what ++ " (a bug in hago fmt); the file is left as it is")

-- | What a character of the source is part of.
data Part = Code | Literal | LineComment | BlockComment
  deriving (Eq, Show)

-- | Each character of the source with what it is part of, as the lexer reads
-- them: an operator that starts with -- (|--) is code, x' is a name and not
-- the start of a character, and block comments nest.
classify :: String -> [(Char, Part)]
classify = code
  where
    code s = case s of
      [] -> []
      '{' : '-' : rest -> block (1 :: Int) "-{" rest  -- acc is reversed
      '-' : '-' : rest
        | not (startsOp (dropWhile (== '-') rest)) ->
            let (c, more) = break (== '\n') rest in tag LineComment ("--" ++ c) ++ code more
      '"' : '"' : '"' : rest -> multiline "\"\"\"" rest
      '"' : rest -> string "\"" rest
      '\'' : rest | Just n <- charLiteral rest -> tag Literal ('\'' : take n rest) ++ code (drop n rest)
      c : _
        | isAlpha c || c == '_' -> let (w, more) = span isIdChar s in tag Code w ++ code more
        | isDigit c -> let (w, more) = span isAlphaNum s in tag Code w ++ code more
        | symChar c -> let (o, more) = span symChar s in tag Code o ++ code more
      c : rest -> (c, Code) : code rest
    -- a string ends at its closing quote, or at the end of the line, where the lexer fails;
    -- a gap (a backslash, whitespace and another) may go over lines
    string acc s = case s of
      '\\' : rest@(c : _) | isSpace c, (ws, '\\' : more) <- span isSpace rest -> string ('\\' : reverse ws ++ '\\' : acc) more
      '\\' : c : rest | c /= '\n' -> string (c : '\\' : acc) rest
      '"' : rest -> tag Literal (reverse ('"' : acc)) ++ code rest
      '\n' : _ -> tag Literal (reverse acc) ++ code s
      c : rest -> string (c : acc) rest
      [] -> tag Literal (reverse acc)
    -- """ to """, over lines (MultilineStrings)
    multiline acc s = case s of
      '"' : '"' : '"' : rest -> tag Literal (reverse ('"' : '"' : '"' : acc)) ++ code rest
      '\\' : c : rest -> multiline (c : '\\' : acc) rest
      c : rest -> multiline (c : acc) rest
      [] -> tag Literal (reverse acc)
    block d acc s = case s of
      _ | d == 0 -> tag BlockComment (reverse acc) ++ code s
      '-' : '}' : rest -> block (d - 1) ('}' : '-' : acc) rest
      '{' : '-' : rest -> block (d + 1) ('-' : '{' : acc) rest
      c : rest -> block d (c : acc) rest
      [] -> tag BlockComment (reverse acc)
    tag p = map (\c -> (c, p))
    startsOp = \case
      c : _ -> symChar c
      [] -> False
    isIdChar c = isAlphaNum c || c == '_' || c == '\''

-- | Whether the character at a place of the source, counted from 0, is code,
-- and not of a comment or a literal.
isCodeAt :: String -> Int -> Bool
isCodeAt src i = all ((== Code) . snd) (take 1 (drop i (classify src)))

-- | How many characters after an opening quote make a character literal with
-- its closing quote, as the lexer's lexChar reads one.
charLiteral :: String -> Maybe Int
charLiteral s = case lexChar s of
  Just (Just _, n, '\'' : _) -> Just (n + 1)
  _ -> Nothing

symChar :: Char -> Bool
symChar c = c `elem` ("!#$%&*+./<=>?@\\^|-~:" :: String)

-- | The formatting itself.
layoutOnly :: String -> String
layoutOnly src = finish (squeeze (zip startsInComment (map (expand 1 . dropWhileEnd trailing) (splitLines parts))))
  where
    parts = classify (crlf src)
    crlf = \case
      '\r' : '\n' : rest -> '\n' : crlf rest
      c : rest -> c : crlf rest
      [] -> []
    -- a line that starts inside a block comment or a string (one in """, or
    -- a gap) is part of it, blank or not, and its spaces are the string's
    startsInComment = False : [p `elem` [BlockComment, Literal] | ('\n', p) <- parts]
    trailing (c, p) = isSpace c && p /= Literal
    -- columns as the lexer counts them: a tab in code moves to the next multiple
    -- of 8, and every other character, a tab in a literal or comment too, takes one
    expand :: Int -> [(Char, Part)] -> String
    expand col = \case
      [] -> []
      ('\t', Code) : rest -> let next = ((col - 1) `div` 8 + 1) * 8 + 1 in replicate (next - col) ' ' ++ expand next rest
      (c, _) : rest -> c : expand (col + 1) rest
    squeeze ls = case ls of
      (False, "") : rest@((False, "") : _) -> squeeze rest
      l : rest -> l : squeeze rest
      [] -> []
    finish ls =
      let blank (inComment, l) = not inComment && null l
       in concatMap ((++ "\n") . snd) (dropWhileEnd blank (dropWhile blank ls))

-- | The characters of each line, without the newline.
splitLines :: [(Char, Part)] -> [[(Char, Part)]]
splitLines cs = case break ((== '\n') . fst) cs of
  (l, []) -> [l]
  (l, _ : rest) -> l : splitLines rest

-- Laying out the code ------------------------------------------------------------

-- | A token or a comment of a line, at its column in the source.
data Item
  = ITok {iCol :: Int, iText :: String, iTok :: Tok, iIdx :: Int}  -- ^ iIdx: the token's place in the file
  | IComment {iCol :: Int, iText :: String}

isTok :: Item -> Bool
isTok = \case
  ITok {} -> True
  _ -> False

-- | What the layout rule says of a token: whether it starts an item of an
-- implicit block, the innermost block it is in, whether it is a block's
-- first token, and the blocks the layout closes right before it.
data Info = Info
  { inItem :: Maybe Int
  , inBlock :: Maybe Int
  , inFirstOf :: Maybe Int
  , inCloses :: [Int]
  }

-- | An implicit block: the column of its items in the source, the line of
-- the keyword that opens it, the line of its first token, how many blocks
-- it is in, and the block it is in.
data Block = Block {bCol :: Int, bOpener :: Int, bFirst :: Int, bDepth :: Int, bParent :: Maybe Int}

-- | A line of the source: blank, verbatim (inside a comment that goes over
-- lines), or its items.
data Line = Blank | Verbatim String | Items [Item]

-- | The source laid out, or Nothing when only whitespace can be changed: a
-- string or a comment over lines that shares a line with code.
layoutCode :: String -> Maybe String
layoutCode src = do
  toks <- either (const Nothing) Just (lexer src)
  ls <- sourceLines src toks
  let (infos, blocks) = layoutInfo toks
      closers = M.fromListWith (++) [(b, [l]) | (l, Items is) <- numbered ls, ITok {iIdx = i} : _ <- [filter isTok is], b <- inCloses (infos M.! i)]
      env = Env (M.fromList (numbered ls)) infos blocks closers
      groups = alignGroups ls
  pure (layoutOnly (concatMap (++ "\n") (render env (settle env groups M.empty))))
  where
    numbered = zip [1 ..]

data Env = Env
  { eLines :: M.Map Int Line
  , eInfo :: M.Map Int Info
  , eBlocks :: M.Map Int Block
  , eClosers :: M.Map Int [Int]  -- ^ for a block, the lines that end it, beginning with a token less indented
  }

-- | The lines of the source as items, or Nothing for a string or a comment
-- over lines that shares a line with code.
sourceLines :: String -> [Token] -> Maybe [Line]
sourceLines src toks = go 1 (zip (splitLines parts) (map continues nlParts ++ repeat False))
  where
    parts = classify src
    -- whether each line ends inside a comment or a string
    nlParts = [p | ('\n', p) <- parts]
    continues p = p == BlockComment || p == Literal
    byLine = M.fromListWith (flip (++)) [(tokLine t, [(i, t)]) | (i, t) <- zip [0 :: Int ..] toks]
    go :: Int -> [([(Char, Part)], Bool)] -> Maybe [Line]
    go _ [] = Just []
    go n ((l, cont) : rest)
      -- a comment over lines, alone on them, stays as it is
      | cont =
          let (inside, more) = span snd rest
           in case more of
                (lastLine, _) : rest' | all noCode (l : map fst inside ++ [lastLine]) ->
                  (map (Verbatim . map fst) (l : map fst inside ++ [lastLine]) ++) <$> go (n + length inside + 2) rest'
                _ -> Nothing
      | all (isSpace . fst) l = (Blank :) <$> go (n + 1) rest
      | otherwise = (Items (items n l) :) <$> go (n + 1) rest
    noCode = all (\(c, p) -> p == BlockComment || p == LineComment || isSpace c)
    items n l =
      let ts = M.findWithDefault [] n byLine
          tokItems = [ITok (tokCol t) (tokenText l t) (tokVal t) i | (i, t) <- ts]
          commentItems = [IComment c txt | (c, txt) <- lineComments l]
       in sortOn iCol (tokItems ++ commentItems)
    -- the text of a token: a literal to its end, \case as one, anything
    -- else up to the next space or the next item
    tokenText l t =
      let rest = drop (tokCol t - 1) l
       in case tokVal t of
            TKey "\\case" -> "\\case"
            TKey "\\cases" -> "\\cases"
            TStr _ -> map fst (takeWhile ((== Literal) . snd) rest)
            TChar _ -> map fst (takeWhile ((== Literal) . snd) rest)
            _ -> map fst (takeWhile (\(c, p) -> p == Code && not (isSpace c)) (take (nextStart l t - tokCol t) rest))
    nextStart l t =
      let later = [tokCol u | (_, u) <- M.findWithDefault [] (tokLine t) byLine, tokCol u > tokCol t]
            ++ [c | (c, _) <- lineComments l, c > tokCol t]
       in if null later then length l + 1 else minimum later

-- | The comments of a line, with their columns.
lineComments :: [(Char, Part)] -> [(Int, String)]
lineComments = go 1
  where
    go col = \case
      [] -> []
      xs@((_, p) : _) | p == LineComment || p == BlockComment ->
        let (c, rest) = span ((== p) . snd) xs
         in (col, dropWhileEnd isSpace (map fst c)) : go (col + length c) rest
      _ : rest -> go (col + 1) rest

-- | What the layout rule says of each token (by its place), and the blocks.
layoutInfo :: [Token] -> (M.Map Int Info, M.Map Int Block)
layoutInfo toks = walk (layout toks) (zip [0 ..] toks) [] Nothing False [] 0 0 M.empty M.empty
  where
    walk :: [Token] -> [(Int, Token)] -> [Int] -> Maybe Int -> Bool -> [Int] -> Int -> Int -> M.Map Int Info -> M.Map Int Block -> (M.Map Int Info, M.Map Int Block)
    walk [] _ _ _ _ _ _ _ infos blocks = (infos, blocks)
    walk (v : vs) real stack pending semi closes next prevLine infos blocks = case tokVal v of
      TVOpen ->
        let b = Block (tokCol v) prevLine (tokLine v) (length stack + 1) (listToMaybe stack)
         in walk vs real (next : stack) (Just next) semi closes (next + 1) prevLine infos (M.insert next b blocks)
      TVSemi -> walk vs real stack pending True closes next prevLine infos blocks
      TVClose -> closeTop
      TEndBlock -> closeTop
      _ -> case real of
        (i, t) : real' | t == v ->
          let info = Info
                { inItem = if pending /= Nothing || semi then listToMaybe stack else Nothing
                , inBlock = listToMaybe stack
                , inFirstOf = pending
                , inCloses = reverse closes }
              blocks' = maybe blocks (\b -> M.adjust (\blk -> blk {bFirst = tokLine t, bCol = tokCol t}) b blocks) pending
           in walk vs real' stack Nothing False [] next (tokLine t) (M.insert i info infos) blocks'
        _ -> walk vs real stack pending semi closes next prevLine infos blocks
      where
        closeTop = case stack of
          b : rest ->
            let pending' = if pending == Just b then Nothing else pending
             in walk vs real rest pending' semi (b : closes) next prevLine infos blocks
          [] -> walk vs real stack pending semi closes next prevLine infos blocks

-- | The lines laid out, with extra spaces before some items (for alignment):
-- each code line's items with their new columns, keyed by line.
data Laid = Laid
  { lIndent :: M.Map Int Int          -- ^ each code line's indentation
  , lCols :: M.Map Int [Int]          -- ^ each code line's items' columns
  , lBlockCol :: M.Map Int Int        -- ^ each block's column
  }

-- | Lays out every line, given the extra spaces before items.
layoutAll :: Env -> M.Map (Int, Int) Int -> Laid
layoutAll env pads = foldl' step (Laid M.empty M.empty M.empty) (M.toList (eLines env))
  where
    step laid (n, Items is@(first : _))
      | any isTok is =
          let ind = indentOf env laid n
              (cols, laid') = placeLine env pads laid n ind is
           in laid' {lIndent = M.insert n ind (lIndent laid'), lCols = M.insert n cols (lCols laid')}
      | otherwise =
          let ind = commentIndent env laid n (iCol first)
           in laid {lIndent = M.insert n ind (lIndent laid), lCols = M.insert n (scanCols ind is) (lCols laid)}
    step laid _ = laid
    -- a line of comments only: one space between them
    scanCols ind is = scanl (\c (a, _) -> c + length (iText a) + 1) ind (zip is (drop 1 is))

-- | The indentation of a code line, from what the lines before it gave.
indentOf :: Env -> Laid -> Int -> Int
indentOf env laid n = case M.lookup n (eLines env) of
  Just (Items is@(first : _)) | ITok {iIdx = i} : _ <- filter isTok is, let c = iCol first ->
    let info = eInfo env M.! i
     in case inItem info of
          Just b
            | inFirstOf info == Just b -> blockColAt env laid b
            | otherwise -> M.findWithDefault c b (lBlockCol laid)
          Nothing -> case inBlock info of
            Just b -> c + shiftOf env laid b
            Nothing -> c
  _ -> 1

-- | Where a line's code starts, laid out and in the source: after a bracket or
-- a comma that leads it ({ load = do, , update = ...), where its first word is.
lineBase :: Env -> Laid -> Int -> (Int, Int)
lineBase env laid n = case M.lookup n (eLines env) of
  Just (Items is) ->
    let cols = M.findWithDefault [] n (lCols laid)
        leads = \case
          ITok {iTok = t} -> t `elem` [TSpecial "{", TSpecial ",", TSpecial "(", TSpecial "["]
          _ -> False
     in case dropWhile (leads . fst) (zip is cols) of
          (i, c) : _ -> (c, iCol i)
          [] -> (M.findWithDefault 1 n (lIndent laid), origIndent env n)
  _ -> (M.findWithDefault 1 n (lIndent laid), origIndent env n)

-- | The indentation of a line in the source.
origIndent :: Env -> Int -> Int
origIndent env n = case M.lookup n (eLines env) of
  Just (Items (i : _)) -> iCol i
  _ -> 1

-- | How far a block moved.
shiftOf :: Env -> Laid -> Int -> Int
shiftOf env laid b = case (M.lookup b (lBlockCol laid), M.lookup b (eBlocks env)) of
  (Just new, Just blk) -> new - bCol blk
  _ -> 0

-- | The column of a block whose first item is on a line after its keyword's:
-- two in from that line, or from the item the keyword is in if that is
-- further in (let f = do), when it was a usual indentation, up to four in;
-- where it was further, aligned with something on the line above
-- (case ... of with its alternatives under the case), as far as that line
-- moved. The top-level block is at the first column, and every block to
-- the right of the block it is in and of every line that ends it.
blockColAt :: Env -> Laid -> Int -> Int
blockColAt env laid b = case M.lookup b (eBlocks env) of
  Just blk
    | bDepth blk == 1 -> 1
    | otherwise ->
        let (line, origLine) = lineBase env laid (bOpener blk)
            item = maybe 1 (\p -> M.findWithDefault 1 p (lBlockCol laid)) (bParent blk)
            wanted
              | bCol blk - origLine <= 4 = max line item + 2
              | otherwise = bCol blk + line - origLine
         in maximum (wanted : item + 1 : enders)
  Nothing -> 1
  where
    enders = endersOf env laid b

-- | The least column of a block for each line that ends it by being less
-- indented: one more than the line's, or the same for a where, which ends a
-- block in its column, and for the deriving of a data type's constructors
-- given by their signatures, which can be one of them.
endersOf :: Env -> Laid -> Int -> [Int]
endersOf env laid b =
  [ indentOf env laid l + (if startsWithKey l then 0 else 1)
  | l <- M.findWithDefault [] b (eClosers env) ]
  where
    startsWithKey l = case M.lookup l (eLines env) of
      Just (Items is) | ITok {iTok = TKey k} : _ <- filter isTok is -> k `elem` ["where", "deriving"]
      _ -> False

-- | A comment on a line of its own: at the indentation of the code line after
-- it if it was there, or else of the one before it if it was there, or as
-- far as the one after it moved.
commentIndent :: Env -> Laid -> Int -> Int -> Int
commentIndent env laid n col = case (codeLine [n + 1 .. maybe n fst (M.lookupMax (eLines env))], codeLine [n - 1, n - 2 .. 1]) of
  (Just (after, c), _) | c == col -> indentOf env laid after
  (_, Just (before, c)) | c == col -> M.findWithDefault c before (lIndent laid)
  (Just (after, c), _) -> max 1 (col + indentOf env laid after - c)
  _ -> col
  where
    codeLine = listToMaybe . mapMaybe (\l -> case M.lookup l (eLines env) of
      Just (Items is@(i : _)) | any isTok is -> Just (l, iCol i)
      _ -> Nothing)

-- | The columns of a line's items, from its indentation, and the columns of
-- the blocks whose first item is on it.
placeLine :: Env -> M.Map (Int, Int) Int -> Laid -> Int -> Int -> [Item] -> ([Int], Laid)
placeLine env pads laid0 n ind is = go laid0 ind Nothing (0 :: Int) (zip [0 ..] is) []
  where
    go laid _ _ _ [] acc = (reverse acc, laid)
    go laid col prev ticks ((k, it) : rest) acc =
      let base = case prev of
            Nothing -> col
            Just p -> col + length (iText p) + gap env n p it ticks
          padded = base + M.findWithDefault 0 (n, k) pads
          -- the first item of a block on this line sets its column, to the
          -- right of every line that ends the block
          (at, laid') = case it of
            ITok {iIdx = i} | Just b <- inFirstOf (eInfo env M.! i), k > 0 ->
              let need = maximum (padded : endersOf env laid b)
               in (need, laid {lBlockCol = M.insert b need (lBlockCol laid)})
            ITok {iIdx = i} | Just b <- inFirstOf (eInfo env M.! i) ->
              (padded, laid {lBlockCol = M.insert b padded (lBlockCol laid)})
            _ -> (padded, laid)
          ticks' = case it of
            ITok {iTok = TSpecial "`"} -> ticks + 1
            _ -> ticks
       in go laid' at (Just it) ticks' rest (at : acc)

-- | The spaces between two items of a line. ticks counts the backquotes
-- before the second, which says whether one opens or closes.
gap :: Env -> Int -> Item -> Item -> Int -> Int
gap env n prev next ticks
  | IComment {} <- next = 1
  | IComment {} <- prev = 1
  | otherwise = apart (rule (iTok prev) (iTok next))
  where
    rule p q
      | TProj _ <- q = 0
      -- forall f. t
      | q == TKey "." = 0
      -- braces keep the author's spaces: { x = 1 } and {x = 1} are both usual
      | p == TSpecial "{" || q == TSpecial "}" = written
      | isOpen p = if closesOnLine env n prev then 0 else written
      | isClose q = if opensOnLine env n next then 0 else written
      | q == TSpecial "," || q == TSpecial ";" = 0
      | p == TSpecial "," || p == TSpecial ";" = 1
      | p == TSpecial "`" = if odd ticks then 0 else 1
      | q == TSpecial "`" = if even ticks then 1 else 0
      | p == TKey "\\" || p == TKey "!" || p == TKey "@" || q == TKey "@" || p == TTypeArg = 0
      | p == TVarSym "-", unary = 0
      | otherwise = 1
    -- inside a bracket that goes over lines, a space if the author put one
    written = if iCol next > iCol prev + length (iText prev) then 1 else 0
    -- a minus with nothing before it that it could be subtracted from
    unary = case before of
      Nothing -> True
      Just b -> case iTok b of
        TSpecial s -> s `elem` ["(", "[", ",", ";", "{", "`"]
        TKey _ -> True
        TVarSym _ -> True
        TConSym _ -> True
        _ -> False
    before = case M.lookup n (eLines env) of
      Just (Items is) -> listToMaybe (reverse (takeWhile (\i -> iCol i < iCol prev) is))
      _ -> Nothing
    -- two items that would read as one if they touched keep a space
    apart g
      | g == 0, Just a <- lastChar (iText prev), Just b <- firstChar (iText next), joins a b = 1
      | otherwise = g
    -- {- would open a comment
    joins a b = (symbolChar a && symbolChar b) || (wordChar a && wordChar b) || (a == '{' && b == '-')
    lastChar t = if null t then Nothing else Just (last t)
    firstChar = listToMaybe
    wordChar c = isAlphaNum c || c == '_' || c == '\''
    symbolChar c = symChar c || (not (isAscii' c) && not (isAlphaNum c) && not (isSpace c) && c `notElem` ("()[]{},;`\"" :: String))
    isAscii' c = fromEnum c < 128
    isOpen t = t `elem` [TSpecial "(", TSpecial "[", TSpecial "{"]
    isClose t = t `elem` [TSpecial ")", TSpecial "]", TSpecial "}"]

-- | Whether an opening bracket closes on its line, and whether a closing one
-- opened on it.
closesOnLine, opensOnLine :: Env -> Int -> Item -> Bool
closesOnLine env n it = case M.lookup n (eLines env) of
  Just (Items is) -> balanced 0 (dropWhile ((< iCol it) . iCol) is)
  _ -> True
  where
    balanced :: Int -> [Item] -> Bool
    balanced d = \case
      [] -> False
      ITok {iTok = t} : rest
        | opening t -> balanced (d + 1) rest
        | closing t -> d == 1 || balanced (d - 1) rest
      _ : rest -> balanced d rest
opensOnLine env n it = case M.lookup n (eLines env) of
  Just (Items is) -> balanced 0 (reverse (takeWhile ((<= iCol it) . iCol) is))
  _ -> True
  where
    balanced :: Int -> [Item] -> Bool
    balanced d = \case
      [] -> False
      ITok {iTok = t} : rest
        | closing t -> balanced (d + 1) rest
        | opening t -> d == 1 || balanced (d - 1) rest
      _ : rest -> balanced d rest

opening, closing :: Tok -> Bool
opening t = t `elem` [TSpecial "(", TSpecial "[", TSpecial "{"]
closing t = t `elem` [TSpecial ")", TSpecial "]", TSpecial "}"]

-- | Runs of consecutive lines whose =, ->, <-, :: or comment at the end were
-- in one column: each line, with the place of that item in it.
alignGroups :: [Line] -> [[(Int, Int)]]
alignGroups ls = concatMap groupsOf kinds
  where
    numbered = zip [1 ..] ls
    kinds = [Left (TKey "="), Left (TKey "->"), Left (TKey "<-"), Left (TKey "::"), Right ()]
    anchor kind is = case kind of
      Left t -> listToMaybe [(k, iCol i) | (k, i@ITok {iTok = t'}) <- drop 1 (zip [0 ..] is), t' == t]
      Right () -> case reverse (zip [0 ..] is) of
        (k, i@IComment {}) : _ | k > 0 -> Just (k, iCol i)
        _ -> Nothing
    groupsOf kind = filter ((> 1) . length) (runs [(n, anchor kind is) | (n, Items is) <- numbered])
    runs xs = case xs of
      [] -> []
      (n, Just (k, c)) : rest ->
        let (same, more) = spanRun n c rest
         in ((n, k) : same) : runs more
      _ : rest -> runs rest
    spanRun n c rest = case rest of
      (m, Just (k, c')) : more | m == n + 1, c' == c -> let (s, r) = spanRun m c more in ((m, k) : s, r)
      _ -> ([], rest)

-- | The extra spaces that put each group in one column, found by laying the
-- lines out until the groups stay aligned.
settle :: Env -> [[(Int, Int)]] -> M.Map (Int, Int) Int -> M.Map (Int, Int) Int
settle env groups = go (10 :: Int)
  where
    go 0 pads = pads
    go k pads =
      let laid = layoutAll env pads
          colOf (n, i) = M.findWithDefault [] n (lCols laid) !! i
          more = M.fromListWith (+) [(p, target - colOf p) | g <- groups, let target = maximum (map colOf g), p <- g, colOf p < target]
       in if M.null more then pads else go (k - 1) (M.unionWith (+) pads more)

-- | The lines, laid out.
render :: Env -> M.Map (Int, Int) Int -> [String]
render env pads = [line n l | (n, l) <- M.toList (eLines env)]
  where
    laid = layoutAll env pads
    line n = \case
      Blank -> ""
      Verbatim s -> s
      Items is ->
        let cols = M.findWithDefault [] n (lCols laid)
         in foldl' (\acc (c, i) -> acc ++ replicate (c - 1 - length acc) ' ' ++ iText i) "" (zip cols is)

-- | The comments of a source, each without the whitespace at the end of its
-- lines and with the column it starts at: what formatting must keep.
comments :: String -> [(Int, String)]
comments src = go 1 (classify src)
  where
    go col = \case
      [] -> []
      xs@((_, p) : _) | p == LineComment || p == BlockComment ->
        let (c, rest) = span ((== p) . snd) xs
         in (col, unlines' (map (dropWhileEnd isSpace) (lines (map fst c)))) : go (col + length c) rest
      ('\n', _) : rest -> go 1 rest
      ('\t', Code) : rest -> go (((col - 1) `div` 8 + 1) * 8 + 1) rest
      _ : rest -> go (col + 1) rest
    unlines' = foldr1' (\a b -> a ++ "\n" ++ b)
    foldr1' f xs = if null xs then "" else foldr1 f xs

-- | A module without the places of its parts, which layout moves: also in
-- the names the parser gives pattern bindings (_pb12_5, by line and
-- column), numbered here by their order instead.
shape :: Module -> (Name, String, [String], String)
shape m =
  ( modName m
  , show (modExports m)
  , [show i {impLoc = noLoc} | i <- modImports m]
  , renumber [] (show (map erase (modDecls m))) )
  where
    renumber seen s = case s of
      '_' : 'p' : 'b' : rest
        | (l, '_' : rest') <- span isDigit rest, not (null l)
        , (c, more) <- span isDigit rest', not (null c) ->
            let key = l ++ "_" ++ c
                (n, seen') = case lookup key seen of
                  Just k -> (k, seen)
                  Nothing -> (length seen, seen ++ [(key, length seen)])
             in "_pb#" ++ show n ++ renumber seen' more
      ch : rest -> ch : renumber seen rest
      [] -> []

noLoc :: Loc
noLoc = ("", 0, 0)

-- | Every location inside a value set to nothing.
erase :: forall a. Data a => a -> a
erase x = case cast x :: Maybe Loc of
  Just _ -> maybe x id (cast noLoc)
  Nothing -> gmapT erase x
