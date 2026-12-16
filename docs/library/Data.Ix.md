# Data.Ix

The types whose values can index an array, as Haskell's Data.Ix: a range
(l, h) of them is laid out on 0, 1, ... in the order range gives. Int,
Integer, Char, Bool, Ordering, (), and tuples of them up to five are,
and a type of one's own can derive Ix: one whose constructors have no
fields (in their order), or one of a single constructor whose fields are
(as the tuple of its fields). An index out of its range ends the program,
as one into a vector does; inRange is for an index that comes from outside.

Its source is [`lib/Data/Ix.hgo`](../../lib/Data/Ix.hgo).

```haskell
class Ord a => Ix a where
  -- the values from l to h, in order
  range :: (a, a) -> [a]
  -- the place of i in the range, from 0
  index :: (a, a) -> a -> Int
  inRange :: (a, a) -> a -> Bool
  -- how many values the range has: 0 when h comes before l
  rangeSize :: (a, a) -> Int
```

Methods with a default definition: `rangeSize`.

## Instances for the types the language has

```haskell
instance Ix ()
instance (Ix a, Ix b) => Ix (a, b)
instance (Ix a, Ix b, Ix c) => Ix (a, b, c)
instance (Ix a, Ix b, Ix c, Ix d) => Ix (a, b, c, d)
instance (Ix a, Ix b, Ix c, Ix d, Ix e) => Ix (a, b, c, d, e)
instance Ix Bool
instance Ix Char
instance Ix Int
instance Ix Integer
```
