# Data.Memo

A function that remembers its results only while they are in use, on Go's
weak pointers: asked again for a key whose result something still holds,
it gives that same result; when nothing holds it any more, the garbage
collector frees it, and it is computed again if it is asked for again. For
big things that many parts of a program ask for by name and should share
(a parsed file, an image, a font), without deciding when to forget them:

  main = do
    load <- memoWeak (\path -> parseDocument path)
    doc <- load "report.txt"      -- parsed here
    again <- load "report.txt"    -- the same document
    print (pageCount (getShared doc))

What holds a result is its Shared, so keep that, not what getShared takes
out of it. A result needs one because a Hago value need not have an
identity: an Int or a small record is copied wherever it goes, and
nothing could tell whether a copy is left.

This is not a table to make a recursive function fast, whose results
nothing holds between calls: they would be lost at any collection. Keep
those in a Data.HashTable, a Data.Map or a lazy Data.Array.

Its source is [`lib/Data/Memo.hgo`](../../lib/Data/Memo.hgo).

```haskell
foreign import go type "*rt_Shared" Shared a
```

A result that memoWeak's function gives, the same one to all who ask
while one of them holds it.

```haskell
getShared :: Shared a -> a
```

The result itself.

```haskell
memoWeak :: Key k => (k -> IO v) -> IO (k -> IO (Shared v))
```

The action, remembering its results while they are in use; for a pure
function f, memoWeak (pure . f). Each memoWeak has a table of its own, so
make it once and pass around the function it gives. Threads can share it:
two that ask at once for a key that is not there may both run the action,
and both get the same result. An action that fails leaves nothing behind.
