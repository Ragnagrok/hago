# Data.Char

Characters: what kind each is, and changing case. A Char is a Unicode
code point (Go's rune), and the tests are Unicode's.

Its source is [`lib/Data/Char.hgo`](../../lib/Data/Char.hgo).

```haskell
toUpper :: Char -> Char
toLower :: Char -> Char
toTitle :: Char -> Char
isPunctuation :: Char -> Bool
isSymbol :: Char -> Bool
isControl :: Char -> Bool
isPrint :: Char -> Bool
isMark :: Char -> Bool
isNumber :: Char -> Bool
isLetter :: Char -> Bool
isAscii :: Char -> Bool
isOctDigit :: Char -> Bool
isHexDigit :: Char -> Bool
```

```haskell
digitToInt :: Char -> Maybe Int
```

The value of a decimal or hexadecimal digit, if the character is one.

```haskell
intToDigit :: Int -> Maybe Char
```

The digit for a value from 0 to 15.

## Re-exported

- From [Prelude](Prelude.md): `chr`, `isAlpha`, `isAlphaNum`, `isDigit`, `isLower`, `isSpace`, `isUpper`, `ord`.
