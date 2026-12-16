# Data.ByteString.Binary

Integers as the bytes of a file's header or a network's message has them:
the lowest byte first (le, little endian) or the highest (be, big endian,
the order of most network protocols).

The names are those of Haskell's binary package. A get gives the number
at the front and the rest, or Nothing if there are not enough bytes, so
it is also a function for StateT, and several are read one after another
with a do:

  size :: StateT ByteString Maybe (Word32, Word32)
  size = do
    width <- StateT getWord32be
    height <- StateT getWord32be
    pure (width, height)

A put gives the bytes, to be joined with Data.ByteString's concat.

A number with a sign is one without with the same bits: fromIntegral
turns a Word32 into an Int32, and back. A single byte is Data.ByteString's
uncons and singleton.

Its source is [`lib/Data/ByteString/Binary.hgo`](../../lib/Data/ByteString/Binary.hgo).

```haskell
getWord16le :: ByteString -> Maybe (Word16, ByteString)
getWord32le :: ByteString -> Maybe (Word32, ByteString)
getWord64le :: ByteString -> Maybe (Word64, ByteString)
getWord16be :: ByteString -> Maybe (Word16, ByteString)
getWord32be :: ByteString -> Maybe (Word32, ByteString)
getWord64be :: ByteString -> Maybe (Word64, ByteString)
putWord16le :: Word16 -> ByteString
putWord32le :: Word32 -> ByteString
putWord64le :: Word64 -> ByteString
putWord16be :: Word16 -> ByteString
putWord32be :: Word32 -> ByteString
putWord64be :: Word64 -> ByteString
```
