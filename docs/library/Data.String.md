# Data.String

Functions on String, which is Go's string: taking the first character off
slices it without copying, so a String can be read from the front as a
list would, without making one. Most names are also the Prelude's names
for lists, so this module is meant to be imported qualified.

Its source is [`lib/Data/String.hgo`](../../lib/Data/String.hgo).

```haskell
length :: String -> Int
```

The number of characters, not of bytes.

```haskell
concat :: [String] -> String
```

Joins the strings in one pass.

```haskell
uncons :: String -> Maybe (Char, String)
```

The first character and the rest, in constant time.

```haskell
null :: String -> Bool
elem :: Char -> String -> Bool
isPrefixOf :: String -> String -> Bool
isSuffixOf :: String -> String -> Bool
```

```haskell
isInfixOf :: String -> String -> Bool
```

Whether the first is somewhere in the second.

```haskell
stripPrefix :: String -> String -> Maybe String
```

```haskell
stripSuffix :: String -> String -> Maybe String
```

s without the suffix, if it ends with it. When the suffix is what is
left of s after reading some of it, this takes constant time: comparing
a String with itself is immediate.

```haskell
strip :: String -> String
```

Without the white space at both ends.

```haskell
stripStart :: String -> String
```

Without the white space at the start, and at the end.

```haskell
stripEnd :: String -> String
```

Without the white space at the start, and at the end.

```haskell
toLower :: String -> String
```

In small letters, and in capitals: of any alphabet, as Unicode says.

```haskell
toUpper :: String -> String
```

```haskell
take :: Int -> String -> String
```

The first n characters, and the rest without them.

```haskell
drop :: Int -> String -> String
```

The first n characters, and the rest without them.

```haskell
map :: (Char -> Char) -> String -> String
filter :: (Char -> Bool) -> String -> String
any :: (Char -> Bool) -> String -> Bool
all :: (Char -> Bool) -> String -> Bool
intercalate :: String -> [String] -> String
replicate :: Int -> String -> String
```

```haskell
replace :: String -> String -> String -> String
```

replace old new s: s with every old in it made new, from left to right.

```haskell
splitOn :: String -> String -> [String]
```

The pieces between each separator, which intercalate puts together again:
splitOn ", " "a, b, c" is ["a", "b", "c"]. For a separator that is a
pattern, see Text.Regex.

```haskell
span :: (Char -> Bool) -> String -> (String, String)
```

The longest run of characters at the front that satisfy f, and the rest,
in one pass and without copying: both share the text.

```haskell
break :: (Char -> Bool) -> String -> (String, String)
takeWhile :: (Char -> Bool) -> String -> String
dropWhile :: (Char -> Bool) -> String -> String
```

```haskell
takeWhileEnd :: (Char -> Bool) -> String -> String
```

The longest run of characters at the end that satisfy f, and what is
before it: dropWhileEnd (== '0') "1.500" is "1.5".

```haskell
dropWhileEnd :: (Char -> Bool) -> String -> String
```

The longest run of characters at the end that satisfy f, and what is
before it: dropWhileEnd (== '0') "1.500" is "1.5".

```haskell
takeEnd :: Int -> String -> String
```

The last n characters, and all but them.

```haskell
dropEnd :: Int -> String -> String
```

The last n characters, and all but them.

```haskell
justifyLeft :: Int -> Char -> String -> String
```

With this character after it, or before it, until it has n: a column of a
table. One that has more stays as it is.

```haskell
justifyRight :: Int -> Char -> String -> String
```

With this character after it, or before it, until it has n: a column of a
table. One that has more stays as it is.

```haskell
breakOn :: String -> String -> (String, String)
```

What is before the first time part is in s, and the rest, from it on:
breakOn ": " "a: b" is ("a", ": b").

```haskell
count :: String -> String -> Int
```

How many times part is in s, without overlapping.

```haskell
reverse :: String -> String
```

## Re-exported

- From [Prelude](Prelude.md): `pack`, `unpack`.
