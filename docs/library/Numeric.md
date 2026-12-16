# Numeric

Numbers as text in other bases and with a given number of decimals, and
text read back as numbers: Haskell's Numeric.

  showHex 255 ""                -- "ff"
  showFFloat (Just 2) 3.14159 "" -- "3.14"
  readHex "ff rest"             -- Just (255, " rest")

The show functions give a ShowS, as Haskell's do, so they chain with (.)
and end with "". The read functions give Maybe a number and the rest of
the text, where Haskell gives a list of them: there is never more than one
way to read a number.

A negative number in another base fails, as in Haskell: the program
should have seen to its sign (showSigned does).

Its source is [`lib/Numeric.hgo`](../../lib/Numeric.hgo).

## Whole numbers

```haskell
showSigned :: Real a => (a -> String -> String) -> Int -> a -> String -> String
```

A number with its sign: in parentheses when it is negative and the
precedence around it is above 6, as show does.

  showSigned showInt 7 (-3) ""   -- "(-3)"

```haskell
showInt :: Integral a => a -> String -> String
showHex :: Integral a => a -> String -> String
showOct :: Integral a => a -> String -> String
showBin :: Integral a => a -> String -> String
```

```haskell
showIntAtBase :: Integral a => a -> (Int -> Char) -> a -> String -> String
```

A number in a base, each digit made by the function given.

  showIntAtBase 2 (\d -> if d == 0 then 'o' else 'x') 5 ""   -- "xox"

## Decimals

```haskell
showEFloat :: RealFloat a => Maybe Int -> a -> String -> String
```

With an exponent: showEFloat (Just 2) 1234.5 "" is "1.23e3", and with
Nothing, as many digits as the number needs.

```haskell
showFFloat :: RealFloat a => Maybe Int -> a -> String -> String
```

Without one: showFFloat (Just 2) 3.14159 "" is "3.14", and
showFFloat Nothing 1.0e-2 "" is "0.01".

```haskell
showGFloat :: RealFloat a => Maybe Int -> a -> String -> String
```

Without an exponent between 0.1 and 10^7, with one elsewhere, as show.

```haskell
showFFloatAlt :: RealFloat a => Maybe Int -> a -> String -> String
```

The same, with the point even when there are no decimals after it:
showFFloatAlt (Just 0) 2.5 "" is "2.", where showFFloat gives "2".

```haskell
showGFloatAlt :: RealFloat a => Maybe Int -> a -> String -> String
```

The same, with the point even when there are no decimals after it:
showFFloatAlt (Just 0) 2.5 "" is "2.", where showFFloat gives "2".

```haskell
showFloat :: RealFloat a => a -> String -> String
```

As show, without the parentheses of a negative number.

```haskell
showHFloat :: RealFloat a => a -> String -> String
```

In hexadecimal with an exponent of 2, exactly: showHFloat 12.5 "" is
"0x1.9p3". Written in a program, it is the same number again.

## Reading

```haskell
readSigned :: Real a => (String -> Maybe (a, String)) -> String -> Maybe (a, String)
```

A number with an optional minus before it, after spaces, read by the
function given: readSigned readDec "-12 rest" is Just (-12, " rest").

```haskell
readInt :: Num a => a -> (Char -> Bool) -> (Char -> Int) -> String -> Maybe (a, String)
```

Digits in a base, at least one: the base, which characters are digits,
and the value of each.

```haskell
readDec :: (Eq a, Num a) => String -> Maybe (a, String)
readOct :: (Eq a, Num a) => String -> Maybe (a, String)
readHex :: (Eq a, Num a) => String -> Maybe (a, String)
readBin :: (Eq a, Num a) => String -> Maybe (a, String)
```

```haskell
readFloat :: RealFrac a => String -> Maybe (a, String)
```

A decimal number without a sign, as Haskell writes one: 12, 1.5, 2.5e-3.
