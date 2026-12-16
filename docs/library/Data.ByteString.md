# Data.ByteString

Bytes: the files that are not text, and what goes over a network, through
a compressor or into a hash. A ByteString is a Go []byte that Hago code
never changes, so a Go function that takes or gives a []byte takes or
gives a ByteString, and one that writes on the bytes it is given must be
given a copy. The functions are those of Haskell's strict Data.ByteString,
on Word8. Import it qualified:
import qualified Data.ByteString as Bytes.

take, drop, uncons, span, split and the others that give a part of a
ByteString share its bytes instead of copying them, so they take constant
time, or the time of finding where to cut. Adding a byte or joining two
copies, so many pieces are joined with concat, not one by one.

No function fails: where Haskell's would, on an empty ByteString or an
index that is not there (head, tail, maximum, !?), these give a Maybe.

A String is text in UTF-8, and encodeUtf8 gives its bytes. The other way
can find bytes that are not UTF-8: decodeUtf8 gives Nothing, and
decodeUtf8Lenient puts U+FFFD in their place. None of them copies, but
for decodeUtf8Lenient when there is something to replace. A String that
came from a file, from another program or from a server has its bytes as
they came, even if they are not UTF-8, so encodeUtf8 gives those back.

show writes what GHC does: a String literal with a character for each
byte, "caf\195\169", and read reads it. There is no Data.ByteString.Char8:
encodeUtf8 "GET " is how a literal is written, and text is decoded and
read as a String.

A ByteString cannot be the key of a Data.HashTable, since Go does not
compare slices; it can be one of a Data.Map.

Its source is [`lib/Data/ByteString.hgo`](../../lib/Data/ByteString.hgo).

```haskell
foreign import go type "[]byte" ByteString

instance Eq ByteString
instance Monoid ByteString
instance Ord ByteString
instance Read ByteString
instance Semigroup ByteString
instance Show ByteString
```

## Making one

```haskell
empty :: ByteString
singleton :: Word8 -> ByteString
pack :: [Word8] -> ByteString
```

```haskell
unpack :: ByteString -> [Word8]
```

The bytes as a list, made as it is read.

```haskell
replicate :: Int -> Word8 -> ByteString
```

```haskell
unfoldr :: (a -> Maybe (Word8, a)) -> a -> ByteString
```

The bytes a function gives from a seed, with the next seed, until it gives
Nothing.

```haskell
encodeUtf8 :: String -> ByteString
```

The bytes of a String, its text in UTF-8.

```haskell
decodeUtf8 :: ByteString -> Maybe String
```

The text the bytes are in UTF-8, or Nothing if they are not.

```haskell
decodeUtf8Lenient :: ByteString -> String
```

The text the bytes are in UTF-8, with U+FFFD, the replacement character,
in the place of each byte that is not part of one.

```haskell
isValidUtf8 :: ByteString -> Bool
```

## Its ends, and joining

```haskell
length :: ByteString -> Int
null :: ByteString -> Bool
head :: ByteString -> Maybe Word8
last :: ByteString -> Maybe Word8
```

```haskell
tail :: ByteString -> Maybe ByteString
```

All but the first byte; Nothing if there is none.

```haskell
init :: ByteString -> Maybe ByteString
```

All but the last byte; Nothing if there is none.

```haskell
uncons :: ByteString -> Maybe (Word8, ByteString)
```

The first byte and the rest, in constant time.

```haskell
unsnoc :: ByteString -> Maybe (ByteString, Word8)
```

The last byte, after the ones before it.

```haskell
cons :: Word8 -> ByteString -> ByteString
snoc :: ByteString -> Word8 -> ByteString
append :: ByteString -> ByteString -> ByteString
```

```haskell
concat :: [ByteString] -> ByteString
```

Joins them all in one pass.

```haskell
intercalate :: ByteString -> [ByteString] -> ByteString
```

concat, with the first argument between each two.

```haskell
concatMap :: (Word8 -> ByteString) -> ByteString -> ByteString
```

## Each byte

```haskell
map :: (Word8 -> Word8) -> ByteString -> ByteString
reverse :: ByteString -> ByteString
sort :: ByteString -> ByteString
filter :: (Word8 -> Bool) -> ByteString -> ByteString
```

```haskell
partition :: (Word8 -> Bool) -> ByteString -> (ByteString, ByteString)
```

The bytes that satisfy p, and those that do not.

```haskell
foldl :: (b -> Word8 -> b) -> b -> ByteString -> b
```

```haskell
foldl' :: (b -> Word8 -> b) -> b -> ByteString -> b
```

foldl, which computes as it goes.

```haskell
foldr :: (Word8 -> Lazy b -> b) -> b -> ByteString -> b
any :: (Word8 -> Bool) -> ByteString -> Bool
all :: (Word8 -> Bool) -> ByteString -> Bool
maximum :: ByteString -> Maybe Word8
minimum :: ByteString -> Maybe Word8
zip :: ByteString -> ByteString -> [(Word8, Word8)]
zipWith :: (Word8 -> Word8 -> a) -> ByteString -> ByteString -> [a]
```

```haskell
packZipWith :: (Word8 -> Word8 -> Word8) -> ByteString -> ByteString -> ByteString
```

zipWith, for a function that gives bytes.

## Parts

```haskell
splitAt :: Int -> ByteString -> (ByteString, ByteString)
```

The bytes before a position and from it on; one outside is the nearest
end, as for a list.

```haskell
take :: Int -> ByteString -> ByteString
drop :: Int -> ByteString -> ByteString
```

```haskell
takeEnd :: Int -> ByteString -> ByteString
```

The last n bytes.

```haskell
dropEnd :: Int -> ByteString -> ByteString
```

All but the last n.

```haskell
span :: (Word8 -> Bool) -> ByteString -> (ByteString, ByteString)
```

The longest run at the front whose bytes satisfy p, and the rest.

```haskell
break :: (Word8 -> Bool) -> ByteString -> (ByteString, ByteString)
```

What comes before the first byte that satisfies p, and from it on.

```haskell
spanEnd :: (Word8 -> Bool) -> ByteString -> (ByteString, ByteString)
```

The longest run at the end whose bytes satisfy p, after what is before it.

```haskell
breakEnd :: (Word8 -> Bool) -> ByteString -> (ByteString, ByteString)
```

Up to the last byte that satisfies p, and what comes after it.

```haskell
takeWhile :: (Word8 -> Bool) -> ByteString -> ByteString
dropWhile :: (Word8 -> Bool) -> ByteString -> ByteString
takeWhileEnd :: (Word8 -> Bool) -> ByteString -> ByteString
dropWhileEnd :: (Word8 -> Bool) -> ByteString -> ByteString
```

```haskell
split :: Word8 -> ByteString -> [ByteString]
```

The parts between the bytes equal to the one given, which are left out;
none in an empty ByteString.

  split 10 (encodeUtf8 "one\ntwo\n")   -- ["one", "two", ""]

```haskell
splitWith :: (Word8 -> Bool) -> ByteString -> [ByteString]
```

split, at the bytes that satisfy p.

```haskell
group :: ByteString -> [ByteString]
```

The runs of equal bytes.

```haskell
groupBy :: (Word8 -> Word8 -> Bool) -> ByteString -> [ByteString]
```

The runs of bytes that eq holds for with the first of the run.

```haskell
inits :: ByteString -> [ByteString]
```

All it starts with, from the empty one to the whole.

```haskell
tails :: ByteString -> [ByteString]
```

All it ends with, from the whole to the empty one.

```haskell
stripPrefix :: ByteString -> ByteString -> Maybe ByteString
```

What comes after the first argument, if it starts with it.

```haskell
stripSuffix :: ByteString -> ByteString -> Maybe ByteString
```

What comes before the first argument, if it ends with it.

```haskell
breakSubstring :: ByteString -> ByteString -> (ByteString, ByteString)
```

What comes before the first place another is in, and from it on; all and
nothing if it is not in it.

  breakSubstring (encodeUtf8 "\r\n\r\n") message   -- headers, and body

```haskell
copy :: ByteString -> ByteString
```

The same bytes on their own: a small part keeps all of the ByteString it
comes from in memory, and a copy of it does not.

## Searching

```haskell
isPrefixOf :: ByteString -> ByteString -> Bool
isSuffixOf :: ByteString -> ByteString -> Bool
isInfixOf :: ByteString -> ByteString -> Bool
elem :: Word8 -> ByteString -> Bool
notElem :: Word8 -> ByteString -> Bool
```

```haskell
find :: (Word8 -> Bool) -> ByteString -> Maybe Word8
```

The first byte that satisfies p.

```haskell
indexMaybe :: ByteString -> Int -> Maybe Word8
```

The byte at a position, counting from 0, if there is one.

```haskell
infixl 9 !?
(!?) :: ByteString -> Int -> Maybe Word8
```

The byte at a position, counting from 0, if there is one.

```haskell
elemIndex :: Word8 -> ByteString -> Maybe Int
```

Where a byte is first.

```haskell
elemIndexEnd :: Word8 -> ByteString -> Maybe Int
```

Where a byte is last.

```haskell
elemIndices :: Word8 -> ByteString -> [Int]
```

```haskell
findIndex :: (Word8 -> Bool) -> ByteString -> Maybe Int
```

Where the first byte that satisfies p is.

```haskell
findIndexEnd :: (Word8 -> Bool) -> ByteString -> Maybe Int
```

Where the last byte that satisfies p is.

```haskell
findIndices :: (Word8 -> Bool) -> ByteString -> [Int]
```

```haskell
count :: Word8 -> ByteString -> Int
```

How many times a byte is in it.

## Files, handles and the standard input and output

```haskell
readFile :: String -> IO (Either IOError ByteString)
```

A whole file, and the error of reading or writing it, as the Prelude's
functions of these names.

```haskell
writeFile :: String -> ByteString -> IO (Either IOError ())
appendFile :: String -> ByteString -> IO (Either IOError ())
```

```haskell
hGet :: Handle -> Int -> IO ByteString
```

The next n bytes of a handle, waiting for them; fewer only at the end.
A handle of System.IO reads and writes bytes as they are: there is no
binary mode to open a file in.

```haskell
hGetSome :: Handle -> Int -> IO ByteString
```

What there is to read, n bytes at most, waiting only while there is
nothing; empty at the end, or when asked for none.

```haskell
hGetLine :: Handle -> IO ByteString
```

A line, without its "\n", but with the "\r" before it if it has one;
empty at the end, which hIsEOF tells apart.

```haskell
hGetContents :: Handle -> IO ByteString
```

What is left to read.

```haskell
hPut :: Handle -> ByteString -> IO ()
```

```haskell
hPutStr :: Handle -> ByteString -> IO ()
```

hPut, under its other name.

```haskell
getLine :: IO ByteString
getContents :: IO ByteString
putStr :: ByteString -> IO ()
```

```haskell
interact :: (ByteString -> ByteString) -> IO ()
```

The whole of standard input, given to f, and what f gives written out.
