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
isMark :: Char -> Bool
isNumber :: Char -> Bool
```

```haskell
data GeneralCategory
  = UppercaseLetter
  | LowercaseLetter
  | TitlecaseLetter
  | ModifierLetter
  | OtherLetter
  | NonSpacingMark
  | SpacingCombiningMark
  | EnclosingMark
  | DecimalNumber
  | LetterNumber
  | OtherNumber
  | ConnectorPunctuation
  | DashPunctuation
  | OpenPunctuation
  | ClosePunctuation
  | InitialQuote
  | FinalQuote
  | OtherPunctuation
  | MathSymbol
  | CurrencySymbol
  | ModifierSymbol
  | OtherSymbol
  | Space
  | LineSeparator
  | ParagraphSeparator
  | Control
  | Format
  | Surrogate
  | PrivateUse
  | NotAssigned

instance Bounded GeneralCategory
instance Enum GeneralCategory
instance Eq GeneralCategory
instance Ord GeneralCategory
instance Read GeneralCategory
instance Show GeneralCategory
```

Unicode's general category of a character, as Haskell's, in its order:
generalCategory 'a' is LowercaseLetter, generalCategory '€' is
CurrencySymbol.

```haskell
generalCategory :: Char -> GeneralCategory
```

```haskell
isSeparator :: Char -> Bool
```

A space, a line separator or a paragraph separator, as Unicode's Z.

```haskell
isPrint :: Char -> Bool
```

What is seen, and the spaces of any width, as '\160'.

```haskell
isLatin1 :: Char -> Bool
```

The first 256 characters, those of Latin-1.

```haskell
isAsciiUpper :: Char -> Bool
isAsciiLower :: Char -> Bool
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
