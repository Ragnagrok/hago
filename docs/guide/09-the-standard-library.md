# The standard library

Some modules come with the compiler, and a program imports them like its own (a module of the
program with the same name comes first). [The library's reference](../library/README.md) has
every name each one exports, with its type and what it does, and `hago api Data.Map` says it in
the terminal, a line for each name (see [Using it](02-using-it.md)):

| Module | What it has |
| --- | --- |
| `Control.Monad` | `foldM`, `replicateM`, `filterM`, `zipWithM`, `>=>`, `liftM2`, `ap`, `void`, `MonadPlus` (`mzero`, `mplus`, `msum`), and the Prelude's `when`, `unless`, `forM_`... |
| `Control.Monad.State` | `StateT`, `State`, `MonadState` (`get`, `put`), `modify`, `gets`, `runState`, `evalState`, `execState` |
| `Control.Monad.Reader` | `ReaderT`, `Reader`, `MonadReader` (`ask`, `local`), `asks` |
| `Control.Monad.Except` | `ExceptT`, `Except`, `MonadError` (`throwError`, `catchError`), `liftEither` |
| `Control.Monad.Writer` | `WriterT`, `Writer`, `MonadWriter` (`tell`), `runWriter`, `execWriter` |
| `Control.Monad.Trans` | `MonadTrans` (`lift`), `MonadIO` (`liftIO`) |
| `Data.Functor.Identity` | `Identity`, trampolined |
| `Data.String` | `uncons` in constant time (a Go string is sliced, not copied), `length`, `elem`, `isPrefixOf`, `isSuffixOf`, `isInfixOf`, `stripPrefix`, `stripSuffix`, `strip`, `span`, `break`, `takeWhile`, `dropWhile`, `take` and `drop` (slices, in one pass) and those of the end (`dropWhileEnd`, `takeEnd`), `breakOn`, `justifyLeft`, `justifyRight`, `map`, `filter`, `any`, `all`, `toLower`, `toUpper`, `concat` in one pass, `intercalate`, `splitOn`, `replace`, `replicate`; import it qualified |
| `Data.List` | `sort` (a stable merge sort), `sortBy`, `sortOn`, `nub`, `group`, `partition`, `intercalate` (of any `Monoid`, so of `String`s too), `intersperse`, `transpose`, `isPrefixOf` and friends, `tails`, `inits`, `subsequences`, `permutations`, `delete`, `\\`, `union`, `intersect`, `elemIndex`, `findIndex`, `unfoldr`, `mapAccumL`, `mapAccumR`, `unionBy`, `intersectBy`, `maximumBy` and `minimumBy` (with `Maybe`), `foldl'` (which is `foldl`: Hago computes as it goes), and the Prelude's list functions, so `L.map` works |
| `Data.Char` | `toUpper`, `toLower`, Unicode's tests (`isPunctuation`, `isSymbol`, `isSeparator`...), `isAsciiUpper`, `isLatin1`, `GeneralCategory` and `generalCategory`, `digitToInt` and `intToDigit` (with `Maybe`) |
| `Control.Applicative` | `ZipList`, `liftA3`, `optional` (`Applicative` and `Alternative` are in the Prelude) |
| `Data.Monoid` | `First`, `Last`, `Min`, `Max`, and the Prelude's `Sum`, `Product`, `Any`, `All` |
| `Data.Ord` | `comparing`, `Down`, `clamp` |
| `Data.Map` | balanced search trees from keys to values, as in containers: `fromList`, `fromListWith`, `insert`, `insertWith`, `lookup`, `!?` (no `!`), `adjust`, `alter`, `delete`, `unionWith`, folds, `Functor` and `Foldable`; import it qualified |
| `Data.Set` | the same for sets: `member`, `union`, `intersection`, `difference`, `isSubsetOf`; import it qualified |
| `Data.IntMap` | `Data.Map` with `Int` keys, under containers' name (`IntMap v` is `Map Int v`); `Data.Map.Strict` and `Data.IntMap.Strict` are the same maps, since Hago's values are computed when they are put in |
| `Data.HashMap.Strict`, `Data.Hashable` | maps by the hash of the key, as in unordered-containers, with no order: `fromList`, `fromListWith`, `insert`, `insertWith`, `lookup`, `!?`, `alter`, `delete`, `unionWith`, `intersectionWith`, `filter`, `mapMaybe`, folds. A value as a `Data.Map` is, and looking up is two to five times as fast from a thousand keys on. A key has an instance of `Hashable` (`hashWithSalt`), as the types of the Prelude have; import it qualified |
| `Data.PQueue.Prio.Min` | priority queues, as in pqueue: `insert`, `union`, `getMin`, `minViewWithKey`, `deleteMin`, `toAscList`: a pairing heap, for Dijkstra's algorithm or a simulation; for the largest first the keys are `Down k`; import it qualified |
| `Data.Sequence` | sequences with `<\|`, `\|>`, `><`, `lookup` and `!?` (with `Maybe`), `update`, `insertAt`, `deleteAt`, `splitAt`, `take`, `drop`, `viewl`, `viewr`, all in logarithmic time: a balanced tree by position, not containers' finger tree, which Hago's specialisation cannot copy; import it qualified |
| `Data.Foldable` | `Foldable` and its functions, the Prelude's, under that name, with `asum` |
| `Data.Function`, `Data.Functor`, `Data.Tuple` | `on`, `fix`, `&`, `applyWhen`; `<&>`, `$>`, `void`; `swap`, and the Prelude's that Haskell has there |
| `Data.Bifunctor`, `Data.Traversable` | `bimap`, `first`, `second` for pairs and `Either`; `for`, `mapAccumL` and the Prelude's `traverse` |
| `Data.Maybe` | `isJust`, `isNothing`, `catMaybes`, `mapMaybe`, `listToMaybe`, `maybeToList`, `fromMaybe`, and `??`, whose other value is only computed if it is needed: `Map.lookup k m ?? 0` (no `fromJust`) |
| `Data.Either` | `lefts`, `rights`, `partitionEithers`, for the errors of a whole input and not only the first, and `note`, which says why a `Maybe` was needed: `note (Unknown k) (Map.lookup k m)` is an `Either` |
| `Data.Bits` | `.&.`, `.\|.`, `xor`, `complement`, `shiftL`, `shiftR`, `testBit`, `setBit`, `clearBit`, `popCount`, `bit`, `rotate`, `countLeadingZeros`, for `Int`, `Integer` and the integers below |
| `Data.Word`, `Data.Int` | `Word8` to `Word64` and `Word`, `Int8` to `Int64`: Go's integers of those sizes, which wrap around; `Num`, `Integral`, `Enum`, `Bounded`, `Bits` |
| `Data.Vector` | `Vector a`, a Go slice Hago never changes: `fromList`, `!?`, `generate`, `map`, `imap`, `filter`, `foldl`, `slice` (without copying), `sort`, `sortOn`, `zipWith`, `Foldable`; import it qualified |
| `Data.ByteString` | `ByteString`, a Go `[]byte` Hago never changes, with the functions of Haskell's strict one on `Word8`: `pack`, `unpack`, `take`, `drop`, `uncons`, `span`, `split` and `breakSubstring` (which share the bytes, without copying), `concat`, `!?`, `encodeUtf8` and `decodeUtf8` (a `Maybe`) for `String`s; files with `readFile` and `writeFile`, and handles with `hGet`, `hGetSome`, `hGetLine`, `hPut`; import it qualified |
| `Data.ByteString.Binary` | integers of 16, 32 and 64 bits as bytes, little and big endian: `getWord32le` gives the number at the front and the rest, with `Maybe`, and `putWord32be` the bytes |
| `Data.Iter` | `Iter a`, Go's `iter.Seq`: `from`, `range`, `iterate`, `lines`, `words`, `splitOn`, `map`, `filter`, `takeWhile`, `take`, `zipWith`, `foldl`, `sum`, `find`, `mapM_`, `singleton`; a `Monad` and a `Monoid`; import it qualified |
| `Data.Ix`, `Data.Array` | `Ix` (`range`, `index`, `inRange`, `rangeSize`) for `Int`, `Integer`, `Char`, tuples, and derived; `Array i e` over a vector, whose elements are computed when first read: `genArray` (for a table defined in terms of itself), `array`, `listArray`, `accumArray`, `!`, `!?`, `bounds`, `elems`, `assocs`, `//`, `accum`, `ixmap` |
| `Data.Complex` | `Complex a` (`x :+ y`): `Num`, `Fractional`, `Floating`, `realPart`, `magnitude`, `phase`, `polar`, `mkPolar`, `cis`, `conjugate` |
| `Data.Ratio` | `Rational` (Go's `*big.Rat`), exact: `%`, `numerator`, `denominator`, `Num`, `Fractional`, `fromRational`, `toRational` |
| `Data.String.Builder` | `Builder`, a `Monoid` of pieces joined in one pass by `toString`, for long texts built from many pieces |
| `Text.Parser` | parser combinators as Parsec's, whose errors say where and what was expected there: `satisfy`, `char`, `string`, `takeWhileP`, `many`, `sepBy`, `between`, `try`, `lookAhead`, `notFollowedBy`, `manyTill`, `chainl1`, `chainr1`, `<?>`, `parse`, `showError` |
| `Text.Read` | `readMaybe`, which is the Prelude's `read`, and `readEither` |
| `Text.Pretty` | Wadler's pretty printer: `text`, `line`, `nest`, `group`, `<+>`, `vsep`, `sep`, `punctuate`, `parens`; `render` puts on one line each group that fits in the width |
| `Text.Regex` | Go's `regexp` (RE2, linear time): `compile`, `matches`, `find`, `findAll`, `groups`, `replaceAll` (with `$1`), `replaceAllWith`, `split`; import it qualified |
| `Data.Time` | Go's `time.Time`: `getCurrentTime`, `diffSeconds`, `addSeconds`, `format` and `parse` with Go's layouts, `year`, `month`, `day`... |
| `Crypto.Hash`, `Data.Encoding` | `sha1`, `sha256`, `sha512` in hexadecimal, `hmacSha256` and `hmacSha512` with a key, and `sameHash` to compare them; `base64Encode`, `base64Decode`, `hexEncode`, `hexDecode`; all of a `String`, and with `Bytes` at the end of the name (`sha256Bytes`), of a `ByteString`; `percentEncode` and `percentDecode`, for the parts of an address; and `escapeHtml` |
| `Crypto.Ed25519` | signatures: `generateKey`, `publicKey`, `sign`, `verify`, and the keys to `ByteString` and back |
| `Data.UUID` | identifiers, Go's `uuid`: `nextRandom` (version 4), `nextV7`, which starts with the time and sorts by it, `fromString`, `toString`, and their 16 bytes; they are read and written as JSON, and can be the key of a map; import it qualified |
| `Data.Json` | JSON written from Hago's types and read into them, with `deriving (ToJson, FromJson)` or a decoder by hand, and errors that say where: see [JSON](#json) |
| `Data.Csv` | CSV over Go's `encoding/csv`: `decode`, `encode`, `named` (rows by the names of their columns), other separators, and `withFile` for a file too large for memory: see [CSV](#csv); import it qualified |
| `System.Process` | `readProcess`: runs a program with arguments and input, and gives its output; `readProcessWithExitCode`, how it ended and its errors too, for one that says something by how it ends |
| `Network.HTTP` | the client, over Go's `net/http`: `get` and `post`, giving a `Response` with its `status`, `headers` and `body`, and `send` for any other `Request` (`request`, `withHeader`, `withBody`); `sendOutside` for a url that somebody else wrote, which goes to the internet and not to one's own network; `postBytes` and `bodyBytes` for a body in bytes; import it qualified |
| `Network.HTTP.Server` | a server, with Go's routes: `serve`, `route`, `files`, `text`, `json`, `stream`, `answer` for tests...: see [HTTP servers](17-http-servers.md) |
| `Network.HTTP.Call` | calls with types between a server and its clients, a record of them that both import, with `deriving (Calls)`: see [Calls with types](17-http-servers.md#calls-with-types) |
| `System.Environment` | `getArgs`, `getProgName`, `lookupEnv` (with `Maybe`) |
| `System.IO` | `stdin`, `stdout`, `stderr`, and files through a `Handle`: `withFile` (which always closes the file, and gives the error of opening, reading or writing it as a value), `openFile`, `hGetLine`, `hGetContents`, `hPutStrLn`, `hIsEOF`, `hClose`... |
| `System.FilePath` | the names of files taken apart and put together, as Haskell's filepath: `</>`, `<.>`, `-<.>`, `takeFileName`, `takeDirectory`, `takeBaseName`, `takeExtension`, `splitExtension`, `splitPath`, `splitDirectories`, `normalise`, `makeRelative`, `isAbsolute`... The module says where Go's `path/filepath` does otherwise |
| `System.Directory` | files and directories, with the names of Haskell's directory: `listDirectory`, `listFilesRecursive`, `createDirectoryIfMissing`, `doesFileExist`, `doesDirectoryExist`, `removeFile`, `removeDirectoryRecursive`, `renameFile`, `copyFile`, `getFileSize`, `getModificationTime`, `getCurrentDirectory`, `getHomeDirectory`, `canonicalizePath`... and `withSystemTempFile` and `withSystemTempDirectory`, which remove what they make |
| `System.Exit` | `exitWith`, `exitSuccess`, `exitFailure`, actions of any type, which run the cleanups first |
| `Numeric` | `showHex`, `showOct`, `showBin`, `showIntAtBase`, `showSigned`, `showFFloat`, `showEFloat`, `showGFloat`, `showHFloat` (what GHC gives, digit for digit), and `readHex`, `readOct`, `readDec`, `readSigned`, `readFloat`, which give a `Maybe` where Haskell gives a list |
| `Control.Exception` | `try`, `evaluate`, `bracket`, `bracket_`, `finally`, `onException`: see [Failures and cleanup](13-failures-and-cleanup.md) |
| `System.Log` | the log of a server, over Go's `log/slog`: `logInfo "order placed" ["order" .= 17]`, `logDebug`, `logWarn`, `logError`, a line on standard error with its fields apart; `setLogging` says whether as text or JSON, and from which level |
| `Debug.Trace` | `trace`, `traceShow`, `traceId`, `traceShowId`, `traceM`, `traceShowM`: a message on standard error when a value is computed, in the order of the code (Hago is strict, and the message comes before what its value computes); and `todo`, which type checks as anything and, reached, fails with `TODO:` and its place, as Elm's `Debug.todo`. `hago build`, `run` and `check` warn of each one left in the program |
| `Debug.Profile` | `withCPUProfile`: an action, and a profile of where its time went, for `go tool pprof` and for `go build`: see [Performance](16-performance.md#profiles) |
| `Test.QuickCheck` | properties tested on random values, as Haskell's QuickCheck: `quickCheck`, `quickCheckWith` (`replay` repeats a run), `Arbitrary` (`arbitrary`, `shrink`) for numbers, `Char`, `String`, lists, `Maybe`, `Either`, tuples; `Gen` (`choose`, `elements`, `oneof`, `frequency`, `listOf`, `sized`, `suchThat`), `forAll`, `==>`, `===`, `.&&.`, `counterexample`, and `ioProperty` for a test that runs an action. A failing argument is shrunk to a smaller one that still fails, and a property that fails with an error does not hold; one without arguments is tested once. `hago test` finds a project's properties and runs them ([Tests](02-using-it.md#tests)); `runTests` checks a list of them by name, for a test suite that is a program ([`examples/properties.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/properties.hgo)) |
| `Test.Model` | models explored whole: `Model` (a state to `start` in, the `steps` from each, a rule that `holds`), `always`, a property for `hago test` that shows a shortest way to break the rule, and `explore`, which gives what it found as an `Outcome`: see [Models](02-using-it.md#models) |
| `Test.Bench` | how long a function takes and how much memory it asks for: `bench f x`, `benchIO action`, which `hago bench` measures, and `measure`, which gives the figures to a program: see [Performance](16-performance.md#measuring-a-function) |
| `System.Random` | `StdGen` (SplitMix64), `mkStdGen`, `randomR`, `random`, `randomRs`, `randoms`, `split`; in IO `newStdGen`, `randomRIO`, seeded by the clock or by `HAGO_RANDOM_SEED` |
| `Control.Concurrent` | `forkIO`, `threadDelay`, `yield`, `getNumCapabilities`; `MVar` with `takeMVar`, `putMVar`, `readMVar`, the `try` versions, `modifyMVar_`, `modifyMVar`, `withMVar` |
| `Control.Concurrent.MVar` | `MVar` and its functions, under Haskell's module, with `swapMVar` |
| `Control.Concurrent.Channel` | Go's channels: `newChannel` (with the size of its buffer), `send`, `receive` (`Nothing` once closed), `close`, `receiveAll`, and `select` over `onReceive`, `onSend` and `after` |
| `Control.Concurrent.Async` | `async`, `withAsync`, `wait`, `poll`, `cancel`, `concurrently`, `race`, `mapConcurrently`, `forConcurrently` and their `_` versions, and `Concurrently`, whose `<*>` runs both sides at once and `<\|>` races them |
| `Control.Parallel` | `parMap`: `map` with the elements computed on every processor |
| `Data.IORef` | `IORef`, a reference threads can share: `newIORef`, `readIORef`, `writeIORef`, `modifyIORef'` and `atomicModifyIORef'` (atomic) |
| `Control.Monad.ST`, `Data.STRef` | `ST s`, `runST` (pure), `STRef` with `newSTRef`, `readSTRef`, `writeSTRef`, `modifySTRef'`; `PrimMonad`, the class of IO, `ST s` and the transformers over them |
| `Data.Vector.Mutable` | `MVector s a` (`IOVector a`, `STVector s a`), a Go slice changed in place: `replicate`, `generate`, `read`, `readMaybe`, `write`, `modify`, `swap`, `set`, `length`, `freeze` and `thaw` (copying to and from a `Vector`); import it qualified |
| `Data.HashTable` | `HashTable s k v` (`IOHashTable k v`), a Go map: `new`, `fromList`, `insert`, `insertWith`, `alter`, `lookup` (with `Maybe`), `member`, `delete`, `size`, `toList`; keys are the types Go compares by value (`Key`), and types of one field over them; import it qualified |
| `Data.Symbol` | `Symbol`, a string compared and hashed by pointer (Go's `unique`): `intern`, `unintern`; its order is the string's; a key of `Data.HashTable` |
| `Data.Memo` | `memoWeak`, a function that remembers its results only while something holds them, on Go's weak pointers: see [Mutable state](15-mutable-state.md) |

**One function has one definition.** Where two modules give the same one, as `Data.Map`
and `Data.Map.Strict` do with `insert`, it is the same, so importing both is not ambiguous. A name that is
in several, as `filter` is in `Data.Map` and `Data.Set`, is for another type in each. What the
language or the Prelude already says has no second name, but for those that Haskell's programs
import: `&`, in `Data.Function`, is `|>`, and `readMaybe`, in `Text.Read`, is `read`.

The Prelude reads and writes files and standard input: `getContents` and `interact` (which
read the whole input first), and `readFile`, `writeFile` and `appendFile`, which return an
`Either IOError` since they can fail. `getLine` gives `""` at the end of the input, which
`System.IO.isEOF` tells apart from an empty line. An `IOError` has a `kind` (`NotFound`,
`PermissionDenied`, `AlreadyExists`, `IsADirectory`, `OtherError`), the `path` of the file and
Go's `message`, so a program tells a file that is not there from one it cannot read without
reading the message, as Go does with `errors.Is` and Rust with `io::ErrorKind`:

```haskell
config <- readFile "config.json"
case config of
  Left e | e.kind == NotFound -> pure defaults
  Left e -> error e.message
  Right s -> parse s
```

`System.Directory` gives its errors the same way, and so does `Data.ByteString` for a file that is
not text. A `String` is bytes in UTF-8 that nobody checks when they are read, so
`decodeUtf8` is for telling whether they are:

```haskell
bytes <- Bytes.readFile (dir </> "logo.png")
case bytes of
  Left e -> error e.message
  Right b | Bytes.isPrefixOf signature b -> putStrLn (hexEncodeBytes (sha256Bytes b))
  Right _ -> putStrLn "not a PNG"
```

[`examples/bytes.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/bytes.hgo) reads and
writes a binary format, and
[`examples/directories.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/directories.hgo)
goes through what `System.Directory` has.

Each class (`MonadState`, `MonadReader`, `MonadWriter`, `MonadError`) passes through the other
transformers, as in mtl, so a function can ask for `(MonadReader Config m, MonadState Int m,
MonadError String m)` and run on any stack that has them; and each transformer is `MonadRec`
over a monad that is, so a long loop runs in constant stack in any of them.
[`examples/mtl.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/mtl.hgo) uses all of
them.

## JSON

`Data.Json` writes a value as JSON and reads it back, as Haskell's aeson does, with instances
that `deriving` writes:

```haskell
import Data.Json

data Person = Person {name :: String, age :: Int, email :: Maybe String}
  deriving (Show, ToJson, FromJson)

main :: IO ()
main = do
  putStrLn (encode (Person "Ana" 36 Nothing))   -- {"name":"Ana","age":36,"email":null}
  case decode "{\"name\": \"Bo\", \"age\": \"4\"}" of
    Left err -> putStrLn err                    -- .age: expected a number, not a string
    Right p -> putStrLn p.name
```

An error in the text says its line and its column; one in the shape, the path to the value as
[jq](https://jqlang.org) writes it, `.users[3].age`. `encodePretty` writes each element on a line
of its own, `decodeMany` reads documents that come one after another (JSON lines), and
`encodeBytes` and `decodeBytes` work on a `ByteString`.

There is one way of writing each shape of type, and no options:

| Type | JSON |
| --- | --- |
| a record, `Person {name :: String, age :: Int}` | `{"name":"Ana","age":36}` |
| constructors without fields, `Red \| Green` | `"Red"` |
| one constructor with one field without a name, `newtype UserId = UserId Int` or `data` | what it wraps: `7` |
| one constructor with several, `Point Double Double`, and a tuple | `[1,2.5]` |
| several constructors, `Circle {radius :: Double} \| Square Double \| Empty` | `{"type":"Circle","radius":1.5}`, `{"type":"Square","value":2}`, `{"type":"Empty"}` |
| `Maybe a` | `null`, or the value |
| a list, `Vector`, `Seq`, `Set` | an array |
| `Map String v` | an object |
| `Time` | `"2026-12-16T09:30:00Z"` |

The `"type"` is the tagged union that TypeScript and most web APIs use, and Hago's records cannot
have a field with that name, since it is a keyword. When JSON has one (`"type"`, `"data"`,
`"class"`), the field is written with a `'` after it: `data'` is `"data"`. A field that is
missing is an error unless its type is a `Maybe`, and one the type does not have is ignored.

For a format that someone else chose, the instances are written by hand. A `Decoder a` is put
together as a parser is, with `<$>`, `<*>`, `<|>` and `do`:

```haskell
data Server = Server {host :: String, port :: Int, limit :: Limit}
data Limit = Seconds Double | Never

instance FromJson Server where
  decoder = Server <$> field "host-name" <*> fieldOr "port" 8080 <*> fieldOr "limit" Never

-- a number, or the word never
instance FromJson Limit where
  decoder = Seconds <$> decoder <|> (decoder >>= word)
    where
      word "never" = pure Never
      word other = fail ("expected seconds or never, not " ++ other)

instance ToJson Server where
  toJson s = object ["host-name" .= s.host, "port" .= s.port]
```

`decodeWith (fieldWith "user" (field "name")) text` takes one thing out of a document without a
type for it, and a `Json` is any document, as a data type to match on (`JObject`, `JArray`,
`JString`, `JNumber`, `JBool`, `JNull`).

Numbers are read from their text at the type asked for, never through a `Double`: an `Int` keeps
its 64 bits and an `Integer` all its digits, and one that does not fit is an error. JSON has no
`NaN` and no infinities, so they are written as `null`. What RFC 8259 leaves open, as a key that
is there twice (the last one is read) or how deep arrays may go (10,000), is in
[the module's page](../library/Data.Json.md).
[`examples/json-values.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/json-values.hgo)
goes through all of it, and
[`examples/json-errors.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/json-errors.hgo)
through the errors.

## CSV

`Data.Csv` reads a table as a list of rows, each a list of `String`s, and `named` takes the first
row as the columns' names:

```haskell
import qualified Data.Csv as Csv
import qualified Data.Iter as Iter
import qualified Data.Map as Map

main :: IO ()
main = do
  case Csv.decode "name,age\nAna,36\n\"Li, Bo\",41\n" >>= Csv.named of
    Left err -> putStrLn err
    Right people -> mapM_ (\p -> print (Map.lookup "name" p)) people   -- Just "Ana", Just "Li, Bo"
  putStr (Csv.encode [["say \"hi\"", "1,5"]])                           -- "say ""hi""","1,5"
  rows <- Csv.withFile "big.csv" Csv.Semicolon (\r -> pure (Iter.length r))
  print rows                                                            -- Right 2000000
```

An error gives the line and the column. Rows may have different lengths, as the files people
have do; `named` refuses them, since a field would be under the wrong name. `withFile` gives the
rows as an [`Iter`](11-lists-iterators-and-vectors.md), read as they are asked for, so a file of
any size is gone through in constant memory
([`examples/csv.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/csv.hgo)).
