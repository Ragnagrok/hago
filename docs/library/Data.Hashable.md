# Data.Hashable

What can be the key of a Data.HashMap.Strict: a number made of a value,
the same for values that are equal, as Haskell's hashable. For a type of
one's own, the hashes of its fields, one after the other:

  data Place = Place {row :: Int, column :: Int} deriving Eq
  instance Hashable Place where
    hashWithSalt salt p = salt `hashWithSalt` p.row `hashWithSalt` p.column

and for a newtype, deriving newtype (Eq, Hashable).

A hash is the same in every run and on every machine of 64 bits, so who
chooses the keys can choose many with the same one, which makes a map as
slow as a list: for keys that come from strangers, Data.Map.

Its source is [`lib/Data/Hashable.hgo`](../../lib/Data/Hashable.hgo).

```haskell
class Hashable a where
  -- the hash of a value that follows another, whose hash is the first
  -- argument
  hashWithSalt :: Int -> a -> Int
  hash :: a -> Int
```

Methods with a default definition: `hash`.

## Instances for the types the language has

```haskell
instance Hashable ()
instance (Hashable a, Hashable b) => Hashable (a, b)
instance (Hashable a, Hashable b, Hashable c) => Hashable (a, b, c)
instance (Hashable a, Hashable b, Hashable c, Hashable d) => Hashable (a, b, c, d)
instance Hashable Bool
instance Hashable Char
instance Hashable Int
instance Hashable Integer
instance Hashable String
instance Hashable a => Hashable [a]
```
