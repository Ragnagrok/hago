# Data.UUID

Identifiers that nobody has to hand out: 128 bits, different from every
other wherever they are made (RFC 9562), over Go's uuid. To be imported
qualified:

  do order <- UUID.nextRandom
     print order   -- 3d813cbb-47fb-42ba-91df-831e1593ac29

Its text is what show writes, what Data.Json reads and writes, and what
they are ordered by, which is also the order of their bytes.

Its source is [`lib/Data/UUID.hgo`](../../lib/Data/UUID.hgo).

```haskell
newtype UUID

instance Hashable UUID
instance FromJson UUID
instance ToJson UUID
instance Eq UUID
instance Ord UUID
instance Show UUID
```

One of them, kept as its text in small letters.

```haskell
nextRandom :: IO UUID
```

A new one, all of it random (version 4), from the system's source of
random bytes, so that nobody can guess it.

```haskell
nextV7 :: IO UUID
```

A new one that starts with the time (version 7) and comes after those that
this program made before, unless the clock is set back: what the key of a
table is better as, since the new rows go at the end. Who has it knows
when it was made.

```haskell
nil :: UUID
```

00000000-0000-0000-0000-000000000000, which no other is.

```haskell
toString :: UUID -> String
```

```haskell
fromString :: String -> Maybe UUID
```

The one a text says, in small letters or capitals, also without the
dashes, between braces or after urn:uuid:, or Nothing.

```haskell
toByteString :: UUID -> ByteString
```

Its 16 bytes.

```haskell
fromByteString :: ByteString -> Maybe UUID
```

The one that 16 bytes are, or Nothing if they are not 16.
