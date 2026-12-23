# Crypto.Ed25519

Signatures with a pair of keys, Ed25519 (RFC 8032), over Go's
crypto/ed25519: who has the private key signs a message, and anyone with
the public one can tell that it was signed with it, and has not changed.

  do key <- generateKey
     let signature = sign key (encodeUtf8 "pay 10 to Ana")
     print (verify (publicKey key) (encodeUtf8 "pay 10 to Ana") signature)   -- True

A key is kept or sent as its 32 bytes, which Data.Encoding writes as text:
those of a private key are the seed that it is made from. A PrivateKey has
no Show, so that none is written in a log.

Its source is [`lib/Crypto/Ed25519.hgo`](../../lib/Crypto/Ed25519.hgo).

```haskell
newtype PrivateKey
```

```haskell
newtype PublicKey

instance Eq PublicKey
instance Ord PublicKey
instance Show PublicKey
```

```haskell
generateKey :: IO PrivateKey
```

A new key, from the system's source of random bytes.

```haskell
publicKey :: PrivateKey -> PublicKey
```

The key that goes with a private one, to be given to who has to verify.

```haskell
sign :: PrivateKey -> ByteString -> ByteString
```

The 64 bytes of a message's signature: always the same for a key and a
message.

```haskell
verify :: PublicKey -> ByteString -> ByteString -> Bool
```

Whether a message, the second argument, was signed with the private key
that goes with this one.

```haskell
privateKeyBytes :: PrivateKey -> ByteString
publicKeyBytes :: PublicKey -> ByteString
```

```haskell
privateKeyFromBytes :: ByteString -> Maybe PrivateKey
```

A key from its bytes, or Nothing if they are not 32.

```haskell
publicKeyFromBytes :: ByteString -> Maybe PublicKey
```
