{-# LANGUAGE LambdaCase #-}

-- | Tokens and the layout rule (Haskell 2010 report, section 10.3).
module Hago.Lexer (Tok (..), Token (..), lexer, lexerWithEnd, layout, lexChar, keywords) where

import Data.Char
import qualified Data.IntMap as IM
import Data.List (intercalate, isPrefixOf, sortOn)
import Data.Ratio ((%))

data Tok
  = TVarId String
  | TConId String
  | TVarSym String
  | TConSym String
  | TInt Integer
  | TFloat Double
  | TChar Char
  | TStr String
  | TProj String      -- ^ @.x@ written tight against what precedes it: a field
  | TLabel String     -- ^ @#x@, the lens of the field x (see 'labels')
  | TTypeArg          -- ^ the at sign of a type argument, as in read @Int (see 'prefixMarks')
  | TSpecial String   -- ^ ( ) [ ] , ; ` { }
  | TKey String       -- ^ keywords and reserved operators
  | TOpenN String Int -- ^ layout marker {n}, with the keyword that opened it
  | TLineN Int        -- ^ layout marker <n>
  | TEnd              -- ^ the end of the input, right after its last token
  | TVOpen            -- ^ the layout's {, as against one written
  | TVSemi            -- ^ the layout's ;
  | TVClose           -- ^ the layout's }
  | TEndBlock         -- ^ the layout's } that the end of the input puts
  deriving (Eq, Show)

data Token = Token {tokLine :: Int, tokCol :: Int, tokVal :: Tok}
  deriving (Eq, Show)

keywords :: [String]
keywords =
  [ "case", "class", "data", "deriving", "do", "else", "foreign", "if", "import"
  , "in", "infix", "infixl", "infixr", "instance", "let", "module", "newtype"
  , "of", "then", "type", "where", "_" ]

reservedOps :: [String]
reservedOps = ["..", "::", "=", "\\", "|", "<-", "->", "@", "~", "=>"]

-- | A character of an operator: ASCII's, and any Unicode symbol or
-- punctuation (⊕, ∘, ≤), as Haskell 2010's uniSymbol, but the brackets and
-- quotes that are tokens of their own.
symChar :: Char -> Bool
symChar c
  | isAscii c = c `elem` "!#$%&*+./<=>?@\\^|-~:"
  | otherwise = isSymbol c || isPunctuation c

lexer :: String -> Either String [Token]
lexer src = filter ((/= TEnd) . tokVal) <$> lexerWithEnd src

-- | The tokens, and last a TEnd right after the last one, where an error
-- at the end of the input is reported.
lexerWithEnd :: String -> Either String [Token]
lexerWithEnd src = lambdaCase . forallDots . labels . fieldDots . prefixMarks src <$> go (1, 1) 1 1 src
  where
    -- e is the place right after the last token so far
    go :: (Int, Int) -> Int -> Int -> String -> Either String [Token]
    go e _ _ [] = Right [Token (fst e) (snd e) TEnd]
    go e l _ ('\n' : cs) = go e (l + 1) 1 cs
    go e l c ('\t' : cs) = go e l (((c - 1) `div` 8 + 1) * 8 + 1) cs
    go e l c (ch : cs) | isSpace ch = go e l (c + 1) cs
    go e l c ('-' : '-' : cs)
      | not (startsOp (dropWhile (== '-') cs)) = go e l c (dropWhile (/= '\n') cs)
    go e l c ('{' : '-' : '#' : cs) = case languagePragma cs of
      Just exts | bad : _ <- filter (`notElem` extensions) exts ->
        Left (show l ++ ":" ++ show c ++ ": Hago does not have the extension " ++ bad
          ++ if bad `elem` ["TemplateHaskell", "QuasiQuotes"]
               then ", by choice\n\nHint: deriving writes instances, and code that a tool or an LLM writes\n"
                 ++ "once is checked in as .hgo files, as go generate does; see\n"
                 ++ "https://hago.ragnagrok.com/en/status"
               else if bad `elem` ["RankNTypes", "Rank2Types", "PolymorphicComponents"]
                 then ", by choice\n\nHint: a forall at the start of a signature or of a type synonym needs only ExplicitForAll;\n"
                   ++ "for what a rank-2 type does, a class method with type variables of its own does as much; see\n"
                   ++ "https://hago.ragnagrok.com/en/guide"
               else if bad == "ExistentialQuantification"
                 then "\n\nHint: a type that hides others is declared by its constructors' signatures:\n"
                   ++ "data Shape where Shape :: HasArea a => a -> Shape"
               else "; see https://hago.ragnagrok.com/en/status for what it has")
      _ -> blockComment e l (c + 3) (1 :: Int) cs
    go e l c ('{' : '-' : cs) = blockComment e l (c + 2) (1 :: Int) cs
    go _ l c s@(ch : cs)
      | isAlpha ch || ch == '_' =
          let (w, rest) = span isIdChar s
              t | w `elem` keywords = TKey w
                | isUpper ch = TConId w
                | otherwise = TVarId w
           in if isUpper ch then qualified w rest else emit t (length w) rest
      -- 0xFF, 0o17 and 0b101, with underscores between the digits as in
      -- 1_000_000 (NumericUnderscores, BinaryLiterals)
      | ch == '0', x : r <- cs, Just (base, isD) <- lookup x radixes, Just (ds, rest) <- digits isD (dropWhile (== '_') r) =
          let -- 0x1.8, 0x1p-52 and 0x1.8p3 (HexFloatLiterals)
              (frac, rest1) = case rest of
                '.' : r1 | base == 16, Just (f, r2) <- digits isD r1 -> (f, r2)
                _ -> ("", rest)
              (ex, rest2) = maybe ("0", rest1) id (if base == 16 then expo "pP" rest1 else Nothing)
           in if width rest rest2 == 0
                then emit (TInt (inBase base ds)) (width s rest) rest
                else emit (TFloat (hexFloat ds frac (read ex))) (width s rest2) rest2
      | isDigit ch, Just (d, rest) <- digits isDigit s =
          let expoE = fmap (\(ds, r) -> ("e" ++ ds, r)) . expo "eE"
              float text r = emit (TFloat (read text)) (width s r) r
           in case rest of
                '.' : r | Just (frac, rest') <- digits isDigit r ->
                  let mant = d ++ "." ++ frac
                   in case expoE rest' of
                        Just (ex, rest'') -> float (mant ++ ex) rest''
                        Nothing -> float mant rest'
                _ -> case expoE rest of
                  Just (ex, rest'') -> float (d ++ ".0" ++ ex) rest''
                  Nothing -> emit (TInt (read d)) (width s rest) rest
      | ch == '\'' = case lexChar cs of
          Just (Just v, n, '\'' : rest) -> emit (TChar v) (n + 2) rest
          _ -> Left (pos ++ ": bad character literal")
      | ch == '"', '"' : '"' : r <- cs = multiline l (c + 3) "" r
      | ch == '"' = lexString l (c + 1) "" cs
      | ch `elem` "()[],;`{}" = emit (TSpecial [ch]) 1 cs
      | symChar ch =
          let (o, rest) = span symChar s
              t | o `elem` reservedOps = TKey o
                | take 1 o == ":" = TConSym o
                | otherwise = TVarSym o
           in emit t (length o) rest
      | otherwise = Left (pos ++ ": unexpected character " ++ show ch)
      where
        pos = show l ++ ":" ++ show c
        emit t n rest = (Token l c t :) <$> go (l, c + n) l (c + n) rest
        -- A.B.x, A.B.C and A.+ are single qualified tokens
        qualified prefix rest = case rest of
          '.' : r@(x : _)
            | isUpper x ->
                let (w, rest') = span isIdChar r in qualified (prefix ++ "." ++ w) rest'
            | isAlpha x || x == '_' ->
                let (w, rest') = span isIdChar r
                 in if w `elem` keywords
                      then emit (TConId prefix) (length prefix) rest
                      else emit (TVarId (prefix ++ "." ++ w)) (length prefix + 1 + length w) rest'
            -- [False ..] may be written [False..], so A.. is A and two dots
            | (o, rest') <- span symChar r, o `notElem` ["", "."] ->
                let t = if x == ':' then TConSym (prefix ++ "." ++ o) else TVarSym (prefix ++ "." ++ o)
                 in emit t (length prefix + 1 + length o) rest'
          _ -> emit (TConId prefix) (length prefix) rest
        -- the line and column reached, as a gap may span lines
        lexString l' c' acc ('"' : rest) = (Token l c (TStr (reverse acc)) :) <$> go (l', c' + 1) l' (c' + 1) rest
        lexString l' c' acc ('\\' : r@(x : _)) | isSpace x = case gap l' (c' + 1) r of
          Just (l'', c'', rest) -> lexString l'' c'' acc rest
          Nothing -> Left (pos ++ ": a gap in a string must end with a backslash")
        lexString l' c' acc rest = case lexChar rest of
          Just (v, k, rest') -> lexString l' (c' + k) (maybe acc (: acc) v) rest'
          Nothing -> Left (pos ++ ": unterminated string")
        -- """, as in GHC's MultilineStrings: the text up to the next """,
        -- see 'multilineText'
        multiline l' c' acc r = case r of
          '"' : '"' : '"' : rest -> case unescape (multilineText (reverse acc)) of
            Just v -> (Token l c (TStr v) :) <$> go (l', c' + 3) l' (c' + 3) rest
            Nothing -> Left (pos ++ ": bad escape in a string")
          '\\' : x : rest -> multiline (if x == '\n' then l' + 1 else l') (if x == '\n' then 1 else c' + 2) (x : '\\' : acc) rest
          '\n' : rest -> multiline (l' + 1) 1 ('\n' : acc) rest
          x : rest -> multiline l' (c' + 1) (x : acc) rest
          [] -> Left (pos ++ ": unterminated string")
    -- how many characters a number takes, given the text from it on and the
    -- text after it, without going through the rest of the file: what both
    -- begin with that could be a number's is as much longer in the first
    width from after = numeric from - numeric after
    numeric = length . takeWhile (\x -> isAlphaNum x || x `elem` "_.+-")
    -- an exponent after one of the letters, and after underscores as in GHC:
    -- e10, e+10, p-10, _e3; its digits, with a minus if it has one
    expo letters r = case dropWhile (== '_') r of
      e : r1 | e `elem` letters ->
        let (sign, r2) = case r1 of
              '-' : r' -> ("-", r')
              '+' : r' -> ("", r')
              _ -> ("", r1)
         in (\(ds, r3) -> (sign ++ ds, r3)) <$> digits isDigit r2
      _ -> Nothing
    startsOp (x : _) = symChar x
    startsOp [] = False
    blockComment e l c 0 cs = go e l c cs
    blockComment e l _ d ('\n' : cs) = blockComment e l' 1 d cs where l' = l + 1
    blockComment e l c d ('-' : '}' : cs) = blockComment e l (c + 2) (d - 1) cs
    blockComment e l c d ('{' : '-' : cs) = blockComment e l (c + 2) (d + 1) cs
    blockComment e l c d (_ : cs) = blockComment e l (c + 1) d cs
    blockComment e _ _ _ [] = Right [Token (fst e) (snd e) TEnd]
    isIdChar x = isAlphaNum x || x == '_' || x == '\''
    radixes = [(k, v) | (ks, v) <- [("xX", (16, isHexDigit)), ("oO", (8, isOctDigit)), ("bB", (2, (`elem` "01")))], k <- ks]
    -- the line and column after a gap's whitespace and its closing backslash
    gap l c r = case r of
      '\\' : rest -> Just (l, c + 1, rest)
      '\n' : rest -> gap (l + 1) 1 rest
      x : rest | isSpace x -> gap l (c + 1) rest
      _ -> Nothing

-- | The number some digits write in a base.
inBase :: Integer -> String -> Integer
inBase base = foldl (\acc d -> acc * base + toInteger (digitToInt d)) 0

-- | The Double nearest to a hexadecimal literal: the digits before its
-- point, those after it, and its exponent, of 2. An exponent past what any
-- Double has, however many digits there are, is not computed with.
hexFloat :: String -> String -> Integer -> Double
hexFloat whole frac ex
  | m == 0 || e < negate limit = 0
  | e > limit = 1 / 0
  | e >= 0 = fromInteger (m * 2 ^ e)
  | otherwise = fromRational (m % 2 ^ negate e)
  where
    m = inBase 16 (whole ++ frac)
    e = ex - 4 * toInteger (length frac)
    limit = 1100 + 4 * toInteger (length whole + length frac)

-- | Digits that p accepts, the first one first, with underscores between
-- them (1_000_000), and what follows them.
digits :: (Char -> Bool) -> String -> Maybe (String, String)
digits p = \case
  x : r | p x -> Just (more [x] r)
  _ -> Nothing
  where
    more acc r = case r of
      x : r' | p x -> more (x : acc) r'
      '_' : _ | (_, x : r') <- span (== '_') r, p x -> more (x : acc) r'
      _ -> (reverse acc, r)

-- | The extensions of a {-# LANGUAGE ... #-} pragma (after its "{-#"), or
-- Nothing for another pragma.
languagePragma :: String -> Maybe [String]
languagePragma cs =
  let body = takeBody cs
   in case words (map (\x -> if x == ',' then ' ' else x) body) of
        w : exts | map toUpper w == "LANGUAGE" -> Just exts
        _ -> Nothing
  where
    takeBody = \case
      '#' : '-' : '}' : _ -> ""
      x : r -> x : takeBody r
      [] -> ""

-- | The extensions a LANGUAGE pragma may name: what Hago does anyway, so
-- that a program written for GHC keeps its pragmas. Any other is refused,
-- rather than ignored, so that a program never compiles to something its
-- pragma says it is not.
extensions :: [String]
extensions =
  [ "Haskell98", "Haskell2010", "BangPatterns", "Strict", "StrictData", "EmptyDataDecls"
  , "EmptyCase", "EmptyDataDeriving", "NumericUnderscores", "BinaryLiterals", "MultilineStrings"
  , "MultiParamTypeClasses", "FunctionalDependencies", "InstanceSigs", "TypeSynonymInstances"
  , "DeriveFunctor", "DeriveFoldable", "DeriveTraversable", "NamedFieldPuns"
  , "OverloadedRecordDot", "DuplicateRecordFields", "NoFieldSelectors", "LambdaCase"
  , "TupleSections", "MultiWayIf", "BlockArguments", "ImportQualifiedPost", "FlexibleInstances", "StandaloneDeriving"
  , "DerivingStrategies", "GeneralizedNewtypeDeriving", "GeneralisedNewtypeDeriving", "DerivingVia"
  , "TypeApplications", "AllowAmbiguousTypes", "HexFloatLiterals", "ExplicitForAll", "ScopedTypeVariables"
  , "OrPatterns", "PatternGuards", "DoAndIfThenElse", "PostfixOperators", "DisambiguateRecordFields"
  , "TraditionalRecordSyntax", "ListTuplePuns", "ConstrainedClassMethods", "MonomorphismRestriction", "GADTSyntax"
  , "ImplicitPrelude" ]

-- | The text of a multiline string, as GHC's MultilineStrings makes it: gaps
-- collapsed, the indentation common to its lines after the first removed,
-- lines of only spaces emptied, and a newline right after the opening
-- quotes and one right before the closing ones dropped. Escapes are still
-- in it, so that a \n is not a line.
multilineText :: String -> String
multilineText raw = dropEnd (dropStart (intercalate "\n" (first : map strip rest)))
  where
    (first, rest) = case splitLines (collapse raw) of
      l : ls -> (l, ls)
      [] -> ([], [])
    collapse = \case
      '\\' : '\\' : r -> '\\' : '\\' : collapse r
      '\\' : r@(x : _) | isSpace x, '\\' : r' <- dropWhile isSpace r -> collapse r'
      x : r -> x : collapse r
      [] -> []
    splitLines t = case break (== '\n') t of
      (a, _ : b) -> expand a : splitLines b
      (a, []) -> [expand a]
    expand l = let (ind, body) = span (`elem` " \t") l in concatMap (\x -> if x == '\t' then "        " else [x]) ind ++ body
    blank = all isSpace
    common = case [length (takeWhile (== ' ') l) | l <- rest, not (blank l)] of
      [] -> 0
      ns -> minimum ns
    strip l = if blank l then "" else drop common l
    dropStart ('\n' : t) = t
    dropStart t = t
    dropEnd t = if not (null t) && last t == '\n' then init t else t

-- | A string's escapes, interpreted.
unescape :: String -> Maybe String
unescape = \case
  [] -> Just []
  '\n' : r -> ('\n' :) <$> unescape r
  t -> case lexChar t of
    Just (v, _, rest) -> (maybe id (:) v) <$> unescape rest
    Nothing -> Nothing

-- | A ! is a bang pattern when it is a prefix occurrence, as in GHC 9: after
-- a space, the start of a line or an opening bracket, and touching what
-- follows it, as in f !x = ... and let !y = ...; a ! b and a!b are the
-- operator. Hago is strict, so a bang pattern changes nothing, and it is
-- only accepted so that code written for GHC compiles.
--
-- An @ in the same place is a type argument's, as in read @Int; x@(Just _),
-- which touches its variable, stays an as-pattern.
prefixMarks :: String -> [Token] -> [Token]
prefixMarks src = map mark
  where
    ls = IM.fromDistinctAscList (zip [1 ..] (map expandTabs (lines src)))
    mark t
      | Just marked <- lookup (tokVal t) [(TVarSym "!", TKey "!"), (TKey "@", TTypeArg)]
      , Just line <- IM.lookup (tokLine t) ls
      , let before = if tokCol t > 1 then Just (line !! (tokCol t - 2)) else Nothing
            after = drop (tokCol t) line
      , maybe True (\b -> isSpace b || b `elem` "([,;{") before
      , a : _ <- after, not (isSpace a), a `notElem` ")]},;" =
          t {tokVal = marked}
      | otherwise = t
    -- columns as the lexer counts them: a tab goes to the next multiple of 8, plus 1
    expandTabs = go' 1
      where
        go' _ [] = []
        go' c ('\t' : r) = let c' = ((c - 1) `div` 8 + 1) * 8 + 1 in replicate (c' - c) ' ' ++ go' c' r
        go' c (x : r) = x : go' (c + 1) r

-- | A dot is a field access when it touches both the name after it and what
-- comes before: @p.name@, @(f x).name@, @p.pos.x@ and the section @(.name)@.
-- With a space on either side it is composition, as always: @f . g@.
fieldDots :: [Token] -> [Token]
fieldDots = go Nothing
  where
    go prev (d : n : rest)
      | TVarSym "." <- tokVal d
      , TVarId x <- tokVal n
      , '.' `notElem` x
      , tokLine n == tokLine d
      , tokCol n == tokCol d + 1
      , Just p <- prev
      , touches p d =
          let t = d {tokVal = TProj x} in t : go (Just t) rest
    go _ (t : rest) = t : go (Just t) rest
    go _ [] = []
    touches p d = tokLine p == tokLine d && fmap (tokCol p +) (width (tokVal p)) == Just (tokCol d)
    width = \case
      TVarId s -> Just (length s)
      TConId s -> Just (length s)
      TProj s -> Just (length s + 1)
      TSpecial s | s `elem` [")", "]", "}", "("] -> Just 1
      _ -> Nothing

-- | The dot of type T = forall f. ... and of f :: forall a. ..., a key of its
-- own: it binds, and is neither the composition nor the field a dot
-- elsewhere is (forall a.a -> a).
forallDots :: [Token] -> [Token]
forallDots = \case
  t@(Token _ _ (TKey k)) : f@(Token _ _ (TVarId "forall")) : rest | k `elem` ["=", "::"] ->
    let (vs, after) = span isVar rest
     in case after of
          d@(Token _ _ (TVarSym ".")) : more | not (null vs) -> t : f : vs ++ d {tokVal = TKey "."} : forallDots more
          d@(Token l c (TProj x)) : more | not (null vs) -> t : f : vs ++ d {tokVal = TKey "."} : Token l (c + 1) (TVarId x) : forallDots more
          _ -> t : f : forallDots rest
  t : rest -> t : forallDots rest
  [] -> []
  where
    isVar = \case
      Token _ _ (TVarId _) -> True
      _ -> False

-- | A # touching the name after it, and not what comes before, is a label,
-- the lens of the field of that name: #name, (#pos . #x). a # b and a#b stay
-- the operator #.
labels :: [Token] -> [Token]
labels = go Nothing
  where
    go prev (h : n : rest)
      | TVarSym "#" <- tokVal h
      , TVarId x <- tokVal n
      , '.' `notElem` x
      , tokLine n == tokLine h
      , tokCol n == tokCol h + 1
      , maybe True (not . touches h) prev =
          let t = h {tokVal = TLabel x} in t : go (Just t) rest
    go _ (t : rest) = t : go (Just t) rest
    go _ [] = []
    touches h p = tokLine p == tokLine h && tokCol p < tokCol h && case tokVal p of
      TVarId s -> tokCol p + length s == tokCol h
      TConId s -> tokCol p + length s == tokCol h
      TSpecial s | s `elem` [")", "]", "}"] -> tokCol p + 1 == tokCol h
      _ -> False

-- | One (possibly escaped) character: value, characters consumed, rest.
-- The escapes are the Report's (section 2.6): \n and its kind, \^A, the
-- names of the ASCII control characters (\SOH, \DEL), and a code in
-- decimal, octal (\o) or hexadecimal (\x). \& is no character at all, to
-- separate "\SO\&H" from "\SOH" or "\1234\&5" from "\12345".
lexChar :: String -> Maybe (Maybe Char, Int, String)
lexChar ('\\' : e : rest) = case e of
  '&' -> Just (Nothing, 2, rest)
  '^' | x : r <- rest, x >= '@' && x <= '_' -> Just (Just (chr (ord x - 64)), 3, r)
  'x' | (h@(_ : _), r) <- span isHexDigit rest -> code 16 h 2 r
  'o' | (h@(_ : _), r) <- span isOctDigit rest -> code 8 h 2 r
  _ | isDigit e -> let (d, r) = span isDigit (e : rest) in code 10 d 1 r
  _ | Just v <- lookup e simple -> Just (Just v, 2, rest)
  _ | (n, v) : _ <- [(n, v) | (n, v) <- ascii, n `isPrefixOf` (e : rest)] ->
        Just (Just v, 1 + length n, drop (length n - 1) rest)
  _ -> Nothing
  where
    simple = [('n', '\n'), ('t', '\t'), ('r', '\r'), ('a', '\a'), ('b', '\b'), ('f', '\f'), ('v', '\v'), ('\\', '\\'), ('\'', '\''), ('"', '"')]
    -- the code, if it is a character; the escape is its digits and what
    -- comes before them (the backslash, and the x or o)
    code base ds before r =
      let n = foldl (\acc d -> acc * base + toInteger (digitToInt d)) 0 ds
       in if n > 0x10FFFF then Nothing else Just (Just (chr (fromInteger n)), length ds + before, r)
    -- longest first: SOH before SO
    ascii = sortOn (negate . length . fst) (zip names ['\NUL' .. '\US'] ++ [("SP", ' '), ("DEL", '\DEL')])
    names = words "NUL SOH STX ETX EOT ENQ ACK BEL BS HT LF VT FF CR SO SI DLE DC1 DC2 DC3 DC4 NAK SYN ETB CAN EM SUB ESC FS GS RS US"
lexChar ('\n' : _) = Nothing
lexChar (x : rest) = Just (Just x, 1, rest)
lexChar [] = Nothing

-- | Inserts the @{n}@ and @<n>@ markers, then resolves them into explicit
-- braces and semicolons.
layout :: [Token] -> [Token]
layout ts = resolve (markers ts) [] 0

openers :: [String]
openers = ["let", "where", "do", "of", "\\case", "\\cases"]

-- | \case is one token, which opens a block of alternatives as of does, and
-- so is \cases, which opens one of clauses (LambdaCase).
lambdaCase :: [Token] -> [Token]
lambdaCase = \case
  t : u : rest | TKey "\\" <- tokVal t, TKey "case" <- tokVal u -> t {tokVal = TKey "\\case"} : lambdaCase rest
             | TKey "\\" <- tokVal t, TVarId "cases" <- tokVal u -> t {tokVal = TKey "\\cases"} : lambdaCase rest
  t : rest -> t : lambdaCase rest
  [] -> []

markers :: [Token] -> [Token]
markers [] = []
markers (t : ts) = case tokVal t of
  TKey "module" -> go (tokLine t) False (t : ts)
  TSpecial "{" -> go (tokLine t) False (t : ts)
  _ -> t {tokVal = TOpenN "" (tokCol t)} : go (tokLine t) True (t : ts)
  where
    -- the Bool says the token right after an inserted {n} gets no <n>
    go _ _ [] = []
    go prevLine noMark (x : xs) =
      let lineMark = [x {tokVal = TLineN (tokCol x)} | tokLine x > prevLine, not noMark]
       in case (tokVal x, xs) of
            (TKey k, next : _)
              | k `elem` openers, tokVal next /= TSpecial "{" ->
                  lineMark ++ [x, next {tokVal = TOpenN k (tokCol next)}]
                    ++ go (tokLine x) True xs
            (TKey k, [])
              | k `elem` openers -> lineMark ++ [x, x {tokVal = TOpenN k 0}]
            _ -> lineMark ++ [x] ++ go (tokLine x) False xs

-- | An open block: its column (0 for explicit braces), the bracket depth
-- it was opened at, the keyword that opened it, how many @then@s and
-- @else@s of the @if@s inside it are still to come, and the bracket depths
-- of the @let@s whose @in@ is: one in a list comprehension or in a guard
-- has none, and is forgotten where the bracket or the guard ends; whether a guard is open in it (a @|@ whose @=@ or @->@
-- has not come), and whether it is a @let@ opened in a guard, which a
-- comma ends: @| let n = length k, n > 3 = ...@. A comma of the guard itself
-- ends no block.
data Ctx = Ctx {cCol :: Int, cDepth :: Int, cKey :: String, cIfs :: Int, cLets :: [Int], cInGuard :: Bool, cGuardLet :: Bool}

newCtx :: Int -> Int -> String -> Ctx
newCtx col depth k = Ctx col depth k 0 [] False False

-- | The algorithm L. The report's parse-error(t) rule closes an implicit
-- block when the next token cannot continue it; that is approximated by
-- the tokens that cannot: a closing bracket or a comma of an enclosing
-- bracket, an @in@ whose @let@ is outside the block, a @then@ or @else@
-- whose @if@ is outside the block, a @where@ after do or in the block's
-- column, and a @|@ in it.
resolve :: [Token] -> [Ctx] -> Int -> [Token]
resolve [] ctx _ = [Token 0 0 TVClose | c <- ctx, cCol c /= 0]
resolve (t : ts) ctx depth = case (tokVal t, ctx) of
  (TEnd, _) -> [t {tokVal = TEndBlock} | c <- ctx, cCol c /= 0] ++ [t]
  (TLineN n, c : ms)
    -- no item of a block starts with where or a bar, so one in its column ends it
    | cCol c == n, (w : _) <- ts, tokVal w `elem` [TKey "where", TKey "|"] -> sym "}" : resolve ts ms depth
    | cCol c == n -> sym ";" : resolve ts ctx depth
    | n < cCol c -> sym "}" : resolve (t : ts) ms depth
  (TLineN _, _) -> resolve ts ctx depth
  (TOpenN k n, c : _)
    | n > cCol c -> sym "{" : resolve ts ((newCtx n depth k) {cGuardLet = k == "let" && cInGuard c} : ctx) depth
  (TOpenN k n, [])
    | n > 0 -> sym "{" : resolve ts [newCtx n depth k] depth
  (TOpenN _ n, _) -> sym "{" : sym "}" : resolve (t {tokVal = TLineN n} : ts) ctx depth
  -- explicit braces (blocks and records) count as brackets, so a comma
  -- inside a record closes an implicit block opened in a field's value
  (TSpecial "}", c : ms) | cCol c == 0 -> t : resolve ts ms (depth - 1)
  (TSpecial "}", _ : ms) -> sym "}" : resolve (t : ts) ms depth
  (TSpecial "{", _) -> t : resolve ts (newCtx 0 (depth + 1) "" : ctx) (depth + 1)
  (TKey "let", c : ms) -> t : resolve ts (c {cLets = depth : cLets c} : ms) depth
  (TKey "in", c : ms)
    | _ : lets <- cLets c -> t : resolve ts (c {cLets = lets} : ms) depth
    | cCol c /= 0, depth <= cDepth c -> sym "}" : resolve (t : ts) ms depth
  (TKey "if", c : ms) -> t : resolve ts (c {cIfs = cIfs c + 2} : ms) depth
  (TKey k, c : ms)
    | k `elem` ["then", "else"], cIfs c > 0 -> t : resolve ts (c {cIfs = cIfs c - 1} : ms) depth
    | k `elem` ["then", "else"], cCol c /= 0, depth <= cDepth c -> sym "}" : resolve (t : ts) ms depth
  (TKey "where", c : ms) | cKey c == "do", cCol c /= 0 -> sym "}" : resolve (t : ts) ms depth
  -- a guard opens at its bar and closes at its = or ->, outside brackets
  (TKey "|", c : ms) | depth == cDepth c -> t : resolve ts (c {cInGuard = True} : ms) depth
  (TKey k, c : ms) | k `elem` ["=", "->"], cInGuard c, depth == cDepth c -> t : resolve ts (c {cInGuard = False, cLets = []} : ms) depth
  (TSpecial s, c : ms)
    | cCol c /= 0, s `elem` [")", "]"], depth <= cDepth c -> sym "}" : resolve (t : ts) ms depth
    | cCol c /= 0, s == ",", not (cInGuard c), cDepth c > 0 || cGuardLet c, depth <= cDepth c -> sym "}" : resolve (t : ts) ms depth
  (TSpecial s, _)
    | s `elem` ["(", "["] -> t : resolve ts ctx (depth + 1)
    | s `elem` [")", "]"] -> t : resolve ts [if i == 0 then c {cLets = filter (< depth) (cLets c)} else c | (i, c) <- zip [0 :: Int ..] ctx] (depth - 1)
  _ -> t : resolve ts ctx depth
  where
    -- what the layout puts, told apart from what was written
    sym s = t {tokVal = case s of
      "{" -> TVOpen
      ";" -> TVSemi
      _ -> TVClose}
