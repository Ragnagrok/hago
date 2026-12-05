# Data.Array

Immutable arrays indexed by any Ix, as Haskell's Data.Array, over a
vector. Each element is computed the first time it is read, so an array
can be defined in terms of itself, the way dynamic programming does in
Haskell; in Hago that array is made with genArray, which takes the
function of each index:

  fib n = memo ! n
    where memo = genArray (0, n) (\i -> if i < 2 then i else memo ! (i - 1) + memo ! (i - 2))

array, listArray and accumArray take their elements from a list, which
Hago computes as it is made, as every list: an array whose list refers
to the array itself is refused. An index out of the bounds ends the
program, as one into a vector does; (!?) gives a Maybe.

Its source is [`lib/Data/Array.hgo`](../../lib/Data/Array.hgo).

```haskell
data Array i e

instance (Ix i, Eq e) => Eq (Array i e)
instance Foldable (Array i)
instance Functor (Array i)
instance (Ix i, Ord e) => Ord (Array i e)
instance (Ix i, Show i, Show e) => Show (Array i e)
```

```haskell
genArray :: Ix i => (i, i) -> Lazy (i -> e) -> Array i e
```

The array of f at each index of the bounds, each computed when it is
first read. f is lazy too, so that it can be a function that reads the
array being made: table = genArray bounds cell, with cell reading table.

```haskell
array :: Ix i => (i, i) -> [(i, e)] -> Array i e
```

The elements given by index, in any order; a later one for the same
index wins, and one not given ends the program when it is read.

```haskell
listArray :: Ix i => (i, i) -> [e] -> Array i e
```

The elements in index order; those the list does not reach are missing.

```haskell
accumArray :: Ix i => (e -> a -> e) -> e -> (i, i) -> [(i, a)] -> Array i e
```

Each element starts as z, and f combines into it each value given for
its index, in order: accumArray (+) 0 (0, 3) [(1, 10), (1, 5)] has 15 at 1.

```haskell
infixl 9 !
(!) :: Ix i => Array i e -> i -> e
infixl 9 !?
(!?) :: Ix i => Array i e -> i -> Maybe e
bounds :: Array i e -> (i, i)
numElements :: Array i e -> Int
indices :: Ix i => Array i e -> [i]
elems :: Array i e -> [e]
assocs :: Ix i => Array i e -> [(i, e)]
```

```haskell
infixl 9 //
(//) :: Ix i => Array i e -> [(i, e)] -> Array i e
```

The array with the elements given replaced.

```haskell
accum :: Ix i => (e -> a -> e) -> Array i e -> [(i, a)] -> Array i e
```

accumArray's combining, on an array that has its elements already.

```haskell
ixmap :: (Ix i, Ix j) => (i, i) -> (i -> j) -> Array j e -> Array i e
```

The array of the bounds b whose element at i is a's at f i.

## Re-exported

- From [Data.Ix](Data.Ix.md): `Ix`.
