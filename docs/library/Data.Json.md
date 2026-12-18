# Data.Json

JSON (RFC 8259): Hago values written as JSON, and read from it.

  data Person = Person {name :: String, age :: Int}
    deriving (Show, ToJson, FromJson)

  encode (Person "Ana" 36)     -- {"name":"Ana","age":36}
  decode text                  -- Right (Person {name = "Ana", age = 36})
                               -- or Left ".age: expected a number, not a string"

An error says where: the line and the column of what is not JSON, and the
path to what is JSON of another shape, written as jq reads it
(.users[3].age), so jq shows what is there.

What deriving writes, and reads back:

  * A record is an object, with its fields' names. A field that is missing
    is an error, unless its type is a Maybe, which is Nothing; one that
    the type does not have is ignored. The field data' is "data", and so
    for each keyword, which cannot be a field's name.
  * A type whose constructors have no fields is a string, the
    constructor's name: data Color = Red | Green is "Red" or "Green".
  * A type of one constructor with one field without a name is what it
    wraps, newtype or data: newtype UserId = UserId Int is a number. With
    more than one, it is an array of them, as a tuple.
  * Any other type of several constructors is an object whose "type" is
    the constructor's name: {"type": "Circle", "radius": 1.5} for Circle
    {radius :: Double}, with the fields next to it if they have names. If
    not, "value" has them, as above: {"type": "Circle", "value": 1.5}.

For anything else (other names, a default) an instance is written by hand:
toJson with object and .=, and decoder with field, fieldOr and <|>.

The other types: a Maybe is null or the value; a list, a Vector, a Seq, a
Set and a tuple are arrays; a Map with String keys is an object; a Time is
a string in RFC 3339's form; an Either is as deriving would write it.

No number is changed on the way to the type it is read at: an Int has its
64 bits, an Integer every digit, and one that does not fit is an error. A
whole number is read however it is written (3, 3.0 or 3e0), and a Double
is written with the fewest digits that read back the same. NaN and the
infinities, which JSON does not have, are written as null, as JavaScript
does.

The text must be UTF-8 (a byte order mark at the front is skipped), and
what it has that RFC 8259 does not is an error: comments, a comma at the
end, half of a surrogate pair, anything after the document. So is an array
or object more than 10,000 deep. When an object has a key twice, the last
one is read, as JavaScript and Go do. A String without escapes is a part
of the text it was read from, which stays in memory while it does.

Its source is [`lib/Data/Json.hgo`](../../lib/Data/Json.hgo).

## Writing

```haskell
class ToJson a where
  toJson :: a -> Json
```

The types that can be written as JSON. An instance by hand gives toJson:

  instance ToJson Shape where
    toJson (Circle r) = object ["kind" .= "circle", "radius" .= r]

```haskell
encode :: ToJson a => a -> String
```

The text of a value, with no spaces.

```haskell
encodePretty :: ToJson a => a -> String
```

The text of a value to be read by people: each element and each member on
a line of its own, two spaces further in than what it is in.

```haskell
encodeBytes :: ToJson a => a -> ByteString
```

encode, for a file or a connection that takes bytes.

## Reading

```haskell
class FromJson a where
  decoder :: Decoder a
```

The types that can be read from JSON. An instance by hand gives the
decoder:

  instance FromJson Server where
    decoder = Server <$> field "host" <*> fieldOr "port" 8080

```haskell
newtype Decoder a

instance Alternative Decoder
instance Applicative Decoder
instance Functor Decoder
instance Monad Decoder
instance MonadFail Decoder
```

A way of reading an a from a value of a document. They are put together as
parsers are: f <$> a <*> b reads two from the same value, as the fields of
an object; do reads one and then chooses how to go on; and a <|> b is b
where a fails. fail gives an error with a message of one's own, at the
place of the value.

  instance FromJson Shape where
    decoder = do
      kind <- field "kind"
      case kind of
        "circle" -> Circle <$> field "radius"
        "square" -> Square <$> field "side"
        _ -> fail ("no shape is a " ++ kind)

```haskell
decode :: FromJson a => String -> Either String a
```

Reads a document, of which there must be one and nothing after it.

```haskell
decodeBytes :: FromJson a => ByteString -> Either String a
```

decode, from a file or a connection that gives bytes.

```haskell
decodeMany :: FromJson a => String -> Either String [a]
```

Reads all the documents there are, one after another, on lines of their
own or not; in an error, .[3] is the fourth. When one that is wrong must
not lose the others, and each is on a line, map decode (lines s) reads
them one by one.

```haskell
decodeWith :: Decoder a -> String -> Either String a
```

decode with a decoder given, to take something out of a document without a
type for it: decodeWith (fieldWith "user" (field "name")) s.

```haskell
fromJson :: FromJson a => Json -> Either String a
```

Reads a document that is a Json already, or a part of one.

```haskell
field :: FromJson a => String -> Decoder a
```

The value of a field of an object. One that is missing is an error, unless
its type is a Maybe: field "nickname" :: Decoder (Maybe String) is Nothing
when it is missing or null.

```haskell
fieldOr :: FromJson a => String -> a -> Decoder a
```

A field that can be missing or null, and what it is then.

```haskell
fieldWith :: String -> Lazy (Decoder a) -> Decoder a
```

field, with how to read it: fieldWith "users" (arrayOf (field "name")).

```haskell
arrayOf :: Lazy (Decoder a) -> Decoder [a]
```

An array, with how to read each element.

## Any document

```haskell
data Json
  = JNull
  | JBool Bool
  | JNumber Number
  | JString String
  | JArray [Json]
  | JObject [(String, Json)]

instance FromJson Json
instance ToJson Json
instance Eq Json
instance Show Json
```

Any document, to look into one whose shape is not known, or to build one.
An object keeps its members in the order they were written, and all of
them if a key is there twice.

```haskell
newtype Number

instance FromJson Number
instance ToJson Number
instance Eq Number
instance Show Number
```

A number as its text, so that one of any size and with any number of
digits is written as it was read. toJson makes one from an Int, a Double
or any other, and fromJson reads it at the type wanted. Two are equal when
they are the same number: 1, 1.0 and 10e-1.

```haskell
object :: [(String, Json)] -> Json
```

An object, from its members: object ["name" .= "Ana", "age" .= 36].

```haskell
infixr 8 .=
(.=) :: ToJson a => String -> a -> (String, Json)
```

## Instances for the types the language has

```haskell
instance FromJson ()
instance (FromJson a, FromJson b) => FromJson (a, b)
instance (FromJson a, FromJson b, FromJson c) => FromJson (a, b, c)
instance (FromJson a, FromJson b, FromJson c, FromJson d) => FromJson (a, b, c, d)
instance (FromJson a, FromJson b, FromJson c, FromJson d, FromJson e) => FromJson (a, b, c, d, e)
instance FromJson Bool
instance FromJson Char
instance FromJson Double
instance FromJson Float
instance FromJson Int
instance FromJson Integer
instance FromJson String
instance FromJson a => FromJson [a]
instance ToJson ()
instance (ToJson a, ToJson b) => ToJson (a, b)
instance (ToJson a, ToJson b, ToJson c) => ToJson (a, b, c)
instance (ToJson a, ToJson b, ToJson c, ToJson d) => ToJson (a, b, c, d)
instance (ToJson a, ToJson b, ToJson c, ToJson d, ToJson e) => ToJson (a, b, c, d, e)
instance ToJson Bool
instance ToJson Char
instance ToJson Double
instance ToJson Float
instance ToJson Int
instance ToJson Integer
instance ToJson String
instance ToJson a => ToJson [a]
```
