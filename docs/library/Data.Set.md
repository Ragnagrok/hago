# Data.Set

Finite sets, kept as a balanced binary search tree: a Data.Map whose
values are (), which costs nothing in Go. Membership, inserting and
deleting take time logarithmic in the size. A set built by a fold
(fromList, foldl (\s x -> Set.insert x s) s0 xs) or by a loop that passes
it to itself is built in place, as a map is (see Data.Map). Many names
are the Prelude's, so this module is meant to be imported qualified:
import qualified Data.Set as Set.

The names and the types are those of containers, but for what may fail:
findMin, findMax, deleteFindMin and deleteFindMax, for lookupMin, lookupMax,
minView and maxView; elemAt, deleteAt and findIndex, for toAscList and
lookupIndex.

Its source is [`lib/Data/Set.hgo`](../../lib/Data/Set.hgo).

```haskell
empty :: Set a
singleton :: a -> Set a
fromList :: Ord a => [a] -> Set a
insert :: Ord a => a -> Set a -> Set a
delete :: Ord a => a -> Set a -> Set a
member :: Ord a => a -> Set a -> Bool
notMember :: Ord a => a -> Set a -> Bool
size :: Set a -> Int
null :: Set a -> Bool
```

```haskell
toList :: Set a -> [a]
```

The elements, in increasing order.

```haskell
toAscList :: Set a -> [a]
toDescList :: Set a -> [a]
elems :: Set a -> [a]
foldr :: (a -> b -> b) -> b -> Set a -> b
map :: Ord b => (a -> b) -> Set a -> Set b
filter :: (a -> Bool) -> Set a -> Set a
partition :: (a -> Bool) -> Set a -> (Set a, Set a)
union :: Ord a => Set a -> Set a -> Set a
unions :: Ord a => [Set a] -> Set a
intersection :: Ord a => Set a -> Set a -> Set a
difference :: Ord a => Set a -> Set a -> Set a
isSubsetOf :: Ord a => Set a -> Set a -> Bool
lookupMin :: Set a -> Maybe a
lookupMax :: Set a -> Maybe a
deleteMin :: Set a -> Set a
deleteMax :: Set a -> Set a
```

## What containers has too

```haskell
infixl 9 \\
(\\) :: Ord a => Set a -> Set a -> Set a
```

```haskell
alterF :: (Ord a, Functor f) => (Bool -> f Bool) -> a -> Set a -> f (Set a)
```

An action is given whether x is there, and says whether it is afterwards.

```haskell
foldl' :: (b -> a -> b) -> b -> Set a -> b
foldr' :: (a -> b -> b) -> b -> Set a -> b
disjoint :: Ord a => Set a -> Set a -> Bool
isProperSubsetOf :: Ord a => Set a -> Set a -> Bool
cartesianProduct :: Set a -> Set b -> Set (a, b)
```

```haskell
powerSet :: Set a -> Set (Set a)
```

Every set of some of the elements.

```haskell
mapMonotonic :: (a -> b) -> Set a -> Set b
```

With an f that keeps the order, which is not checked: in linear time.

```haskell
fromAscList :: Ord a => [a] -> Set a
fromDescList :: Ord a => [a] -> Set a
```

```haskell
fromDistinctAscList :: [a] -> Set a
```

From elements in order, and each once, which is not checked: in linear time.

```haskell
lookupLT :: Ord a => a -> Set a -> Maybe a
```

The largest smaller than x, the smallest larger, and the same or x itself.

```haskell
lookupGT :: Ord a => a -> Set a -> Maybe a
```

The largest smaller than x, the smallest larger, and the same or x itself.

```haskell
lookupLE :: Ord a => a -> Set a -> Maybe a
```

The largest smaller than x, the smallest larger, and the same or x itself.

```haskell
lookupGE :: Ord a => a -> Set a -> Maybe a
```

The largest smaller than x, the smallest larger, and the same or x itself.

```haskell
lookupIndex :: Ord a => a -> Set a -> Maybe Int
```

How many are smaller, if x is there.

```haskell
minView :: Set a -> Maybe (a, Set a)
```

The first, or the last, and the rest.

```haskell
maxView :: Set a -> Maybe (a, Set a)
```

The first, or the last, and the rest.

```haskell
split :: Ord a => a -> Set a -> (Set a, Set a)
```

Those smaller than x, and those larger; and whether x is there.

```haskell
splitMember :: Ord a => a -> Set a -> (Set a, Bool, Set a)
takeWhileAntitone :: (a -> Bool) -> Set a -> Set a
dropWhileAntitone :: (a -> Bool) -> Set a -> Set a
spanAntitone :: (a -> Bool) -> Set a -> (Set a, Set a)
valid :: Ord a => Set a -> Bool
```
