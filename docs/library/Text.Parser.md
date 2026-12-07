# Text.Parser

Parser combinators in the style of Parsec: a parser that fails after
consuming input does not let <|> try the next one, so a choice looks at one
character and errors point at the place where the input went wrong. An
error lists everything that would have been accepted there; try lets a
choice go back to where an alternative began.

  value = (\c -> ord c - ord '0') <$> digit
  total = chainl1 value ((+) <$ char '+')
  parse total "1+2+3"   -- Right 6

The input is a String, read from the front with Data.String.uncons and
span, which take no copy: unpacking it into a [Char] first made parsing
four times slower. takeWhileP takes a run of characters in one step.

Its source is [`lib/Text/Parser.hgo`](../../lib/Text/Parser.hgo).

```haskell
data Pos = Pos { line :: Int, column :: Int }

instance Eq Pos
instance Ord Pos
instance Show Pos
```

```haskell
data ParseError = ParseError { at :: Pos, expected :: [String], left :: String }

instance Eq ParseError
instance Show ParseError
```

The input left where the error is: only its first character is shown, but
keeping it costs nothing, as it shares the text being parsed.

```haskell
newtype Parser a

instance Alternative Parser
instance Applicative Parser
instance Functor Parser
instance Monad Parser
```

```haskell
parse :: Parser a -> String -> Either ParseError a
showError :: ParseError -> String
satisfy :: (Char -> Bool) -> Parser Char
```

```haskell
takeWhileP :: Maybe String -> (Char -> Bool) -> Parser String
```

The longest run of characters that satisfy f, maybe none, in one step:
many (satisfy f <?> name), without a step per character. Where the run
stops, the error expects the name, if there is one.

```haskell
takeWhile1P :: Maybe String -> (Char -> Bool) -> Parser String
```

The same, but at least one.

```haskell
match :: Parser a -> Parser (String, a)
```

What p consumed, a slice of the input, with its value.

```haskell
label :: String -> Parser a -> Parser a
```

When p fails without consuming, it expected the thing called name. The
lists of what is expected are made once, with the parser, not on each run.

```haskell
infix 0 <?>
(<?>) :: Parser a -> String -> Parser a
char :: Char -> Parser Char
```

```haskell
string :: String -> Parser String
```

The whole string or nothing: a failure consumes no input.

```haskell
eof :: Parser ()
oneOf :: String -> Parser Char
noneOf :: String -> Parser Char
```

```haskell
many :: Parser a -> Parser [a]
```

Zero or more, as a loop. p must consume when it succeeds, or many would
never stop.

```haskell
some :: Parser a -> Parser [a]
```

```haskell
skipMany :: Parser a -> Parser ()
```

many, without keeping what p returns.

```haskell
sepBy :: Parser a -> Parser s -> Parser [a]
sepBy1 :: Parser a -> Parser s -> Parser [a]
between :: Parser o -> Parser c -> Parser a -> Parser a
option :: a -> Parser a -> Parser a
count :: Int -> Parser a -> Parser [a]
```

```haskell
spaces :: Parser ()
```

White space is never what an error says was expected.

```haskell
anyChar :: Parser Char
digit :: Parser Char
letter :: Parser Char
alphaNum :: Parser Char
upper :: Parser Char
lower :: Parser Char
newline :: Parser Char
```

## Combinators

```haskell
try :: Parser a -> Parser a
```

p, but when it fails after consuming input, as if it had consumed none,
so that <|> tries the next alternative from where p began. What p
expected past that place is dropped, as the error is at the place it
began: label the try with what it looks for (try p <?> "a keyword").

```haskell
lookAhead :: Parser a -> Parser a
```

p's value, without consuming the input: what follows is parsed from the
same place. A p that fails after consuming still fails so.

```haskell
notFollowedBy :: Parser a -> Parser ()
```

Succeeds, consuming nothing, where p fails: keyword <* notFollowedBy
alphaNum takes "let" but not the start of "letter".

```haskell
choice :: [Parser a] -> Parser a
```

The first of the parsers that succeeds, tried as <|> does.

```haskell
skipSome :: Parser a -> Parser ()
```

One or more, without keeping what p returns.

```haskell
manyTill :: Parser a -> Parser e -> Parser [a]
```

p, zero or more times, until end succeeds, which consumes what it
matches: manyTill anyChar (string "-->") reads a comment and its end.

```haskell
sepEndBy :: Parser a -> Parser s -> Parser [a]
```

Separated by sep, and maybe ended by one too: 1,2,3 and 1,2,3, alike.

```haskell
sepEndBy1 :: Parser a -> Parser s -> Parser [a]
```

```haskell
endBy :: Parser a -> Parser s -> Parser [a]
```

Each ended by sep: statements and their semicolons.

```haskell
chainl1 :: Parser a -> Parser (a -> a -> a) -> Parser a
```

One or more p separated by op, whose functions combine them from the left:
chainl1 number ((-) <$ char '-') reads 10-2-3 as (10-2)-3. A loop, as many
is, rather than a parser made for each operator.

```haskell
chainr1 :: Parser a -> Parser (a -> a -> a) -> Parser a
```

The same, from the right: chainr1 number ((^) <$ char '^') reads 2^3^2 as
2^(3^2).
