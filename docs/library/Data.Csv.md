# Data.Csv

CSV (RFC 4180), the tables that spreadsheets and databases export, over
Go's encoding/csv. A table is a list of rows, and a row the list of its
fields. Import it qualified: import qualified Data.Csv as Csv.

  Csv.decode "name,age\nAna,36\n"   -- Right [["name","age"],["Ana","36"]]
  Csv.encode [["say \"hi\"", "1"]]  -- "\"say \"\"hi\"\"\",1\n"

named reads the first row as the names of the columns, and gives the
others by them:

  case Csv.decode text >>= Csv.named of
    Left err -> putStrLn err
    Right people -> mapM_ (\p -> print (Map.lookup "name" p)) people

Every field is a String, as CSV has no types: read gives a number, with a
Maybe. Rows may have different lengths, and are given as they are; named
needs them all to be as long as the first. An empty line is not a row, a
line can end in "\r\n", which inside a field is read as "\n", and a byte
order mark at the front is skipped. An error says its line and its column,
counted in bytes as Go does.

Its source is [`lib/Data/Csv.hgo`](../../lib/Data/Csv.hgo).

```haskell
data Separator = Comma | Semicolon | Tab | Pipe

instance Bounded Separator
instance Enum Separator
instance Eq Separator
instance Show Separator
```

What goes between two fields: in many countries a spreadsheet writes ;,
since the comma is in the numbers. A Tab makes it TSV.

```haskell
decode :: String -> Either String [[String]]
```

The rows of a text, separated by commas.

```haskell
encode :: [[String]] -> String
```

The text of some rows, each on a line that ends in "\n", with quotes
around the fields that need them.

```haskell
decodeWith :: Separator -> String -> Either String [[String]]
encodeWith :: Separator -> [[String]] -> String
```

```haskell
named :: [[String]] -> Either String [Map String String]
```

The rows after the first, each as a Map from the names the first has to
its own fields. It is an error if one has more fields or fewer, or if the
first has a name twice.

## Files

```haskell
readFile :: String -> IO (Either String [[String]])
```

All the rows of a file, separated by commas; or the error of reading it,
which names the file. To write one, writeFile path (encode rows).

```haskell
withFile :: String -> Separator -> (Iter [String] -> IO a) -> IO (Either String a)
```

The rows of a file as an Iter, to go through a large one without having
it in memory:

  Csv.withFile "big.csv" Csv.Comma (\rows -> pure (Iter.length rows))

The Iter reads the file from its start each time it is gone through, and
only until withFile ends. The rows end at the first error, and then what
the action gives is lost, and the error given instead.
