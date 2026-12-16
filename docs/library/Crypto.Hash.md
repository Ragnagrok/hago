# Crypto.Hash

Hashes of a String's bytes, in hexadecimal: SHA-1 (only for checking data
against what other programs give; it is broken for security), SHA-256
and SHA-512. Those that end in Bytes take a ByteString, and give the hash
in bytes, as a protocol wants it; Data.Encoding's hexEncodeBytes writes
it as the others do.

Its source is [`lib/Crypto/Hash.hgo`](../../lib/Crypto/Hash.hgo).

```haskell
sha1 :: String -> String
sha256 :: String -> String
sha512 :: String -> String
sha1Bytes :: ByteString -> ByteString
sha256Bytes :: ByteString -> ByteString
sha512Bytes :: ByteString -> ByteString
```
