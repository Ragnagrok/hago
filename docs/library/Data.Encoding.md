# Data.Encoding

Writing any bytes with a few safe characters, and back: base64 (RFC 4648,
with padding) and hexadecimal; any text in the address of a page, and in a
page of HTML. The bytes are a ByteString in the functions that end in Bytes,
and a String's in the others, whose decoded String need not be UTF-8.

Its source is [`lib/Data/Encoding.hgo`](../../lib/Data/Encoding.hgo).

```haskell
base64Encode :: String -> String
base64Decode :: String -> Either String String
hexEncode :: String -> String
hexDecode :: String -> Either String String
base64EncodeBytes :: ByteString -> String
base64DecodeBytes :: String -> Either String ByteString
hexEncodeBytes :: ByteString -> String
hexDecodeBytes :: String -> Either String ByteString
```

```haskell
percentEncode :: String -> String
```

The text as it is written in a part of an address, between its slashes or in
a parameter: "a b/c" is "a%20b%2Fc". A + is a +, also decoded, which in what
a form sends is a space.

  get ("https://example.com/search?q=" ++ percentEncode words)

```haskell
percentDecode :: String -> Either String String
```

```haskell
escapeHtml :: String -> String
```

The text as it is written in a page of HTML, or in the quotes of an
attribute, where <, >, &, " and ' would be read as HTML.
