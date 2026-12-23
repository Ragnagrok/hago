# Crypto.Hash

Hashes of a String's bytes, in hexadecimal: SHA-1 (only for checking data
against what other programs give; it is broken for security), SHA-256
and SHA-512. Those that end in Bytes take a ByteString, and give the hash
in bytes, as a protocol wants it; Data.Encoding's hexEncodeBytes writes
it as the others do.

And their HMAC, a hash that only who has a key can make: what a webhook's
signature or a signed cookie is. A signature that comes from outside is
compared with sameHash, and not with ==, whose time says how much of it
was right.

Its source is [`lib/Crypto/Hash.hgo`](../../lib/Crypto/Hash.hgo).

```haskell
sha1 :: String -> String
sha256 :: String -> String
sha512 :: String -> String
sha1Bytes :: ByteString -> ByteString
sha256Bytes :: ByteString -> ByteString
sha512Bytes :: ByteString -> ByteString
```

```haskell
hmacSha256 :: String -> String -> String
```

The HMAC of a message, which comes after the key, in hexadecimal.

```haskell
hmacSha512 :: String -> String -> String
hmacSha256Bytes :: ByteString -> ByteString -> ByteString
hmacSha512Bytes :: ByteString -> ByteString -> ByteString
```

```haskell
sameHash :: String -> String -> Bool
```

Whether two hashes are the same text, in a time that does not depend on
where they differ.
