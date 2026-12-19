# Data.Map

Finite maps from keys to values, kept as a balanced binary search tree,
as in Haskell's containers: a tree whose subtrees' sizes never differ by
more than a factor of three (Adams, "Efficient sets: a balancing act",
1993). Looking up, inserting and deleting take time logarithmic in the
size. Keys need an order, and values are computed when they are put in,
as everything in Hago is. Many names are the Prelude's, so this module is
meant to be imported qualified: import qualified Data.Map as Map.

The names and the types are those of containers. What it leaves out may
fail, and there is another that gives a Maybe: (!), for (!?); findMin,
findMax, deleteFindMin and deleteFindMax, for lookupMin, lookupMax,
minViewWithKey and maxViewWithKey; elemAt, deleteAt and findIndex, for
toAscList and lookupIndex.

A map built by a fold (foldl (\m x -> Map.insert ...) m0 xs, fromList,
fromListWith) or by a loop that passes it to itself (go (Map.insert k v
m) rest) is built in place: the nodes the fold or the loop made are
changed instead of copied, since nothing else can see them. The map it
starts from, and every map made before, stay as they were.

Its source is [`lib/Data/Map.hgo`](../../lib/Data/Map.hgo).

```haskell
data Map k v

instance Ord k => At (Map k v) k v  -- in Control.Lens
instance Each (Map k a) (Map k b) a b  -- in Control.Lens
instance Ord k => Ixed (Map k v) k v  -- in Control.Lens
instance TraversableWithIndex k (Map k)  -- in Control.Lens
instance FromJson v => FromJson (Map String v)  -- in Data.Json
instance ToJson v => ToJson (Map String v)  -- in Data.Json
instance (Eq k, Eq v) => Eq (Map k v)
instance Foldable (Map k)
instance Functor (Map k)
instance Ord k => Monoid (Map k v)
instance (Ord k, Ord v) => Ord (Map k v)
instance (Ord k, Read k, Read v) => Read (Map k v)
instance Ord k => Semigroup (Map k v)
instance (Show k, Show v) => Show (Map k v)
instance Traversable (Map k)
```

```haskell
newtype Set a = Set (Map a ())

instance (Ord a, FromJson a) => FromJson (Set a)  -- in Data.Json
instance ToJson a => ToJson (Set a)  -- in Data.Json
instance Eq a => Eq (Set a)  -- in Data.Set
instance Foldable Set  -- in Data.Set
instance Ord a => Monoid (Set a)  -- in Data.Set
instance Ord a => Ord (Set a)  -- in Data.Set
instance (Ord a, Read a) => Read (Set a)  -- in Data.Set
instance Ord a => Semigroup (Set a)  -- in Data.Set
instance Show a => Show (Set a)  -- in Data.Set
```

Data.Set's, which is here for keysSet and restrictKeys.

## Building

```haskell
empty :: Map k v
singleton :: k -> v -> Map k v
```

```haskell
fromList :: Ord k => [(k, v)] -> Map k v
```

From pairs; of two pairs with the same key, the last one wins.

```haskell
fromListWith :: Ord k => (v -> v -> v) -> [(k, v)] -> Map k v
```

From pairs, combining the values of a key with f: f new old.

## Inserting and deleting

```haskell
insert :: Ord k => k -> v -> Map k v -> Map k v
```

```haskell
insertWith :: Ord k => (v -> v -> v) -> k -> v -> Map k v -> Map k v
```

If the key is there, its value becomes f new old.

```haskell
delete :: Ord k => k -> Map k v -> Map k v
```

```haskell
adjust :: Ord k => (v -> v) -> k -> Map k v -> Map k v
```

The value at the key changed with f, if the key is there.

```haskell
alter :: Ord k => (Maybe v -> Maybe v) -> k -> Map k v -> Map k v
```

f is given the value at the key, if there is one, and says what the key
has afterwards: Nothing deletes it.

## Looking up

```haskell
lookup :: Ord k => k -> Map k v -> Maybe v
```

```haskell
infixl 9 !?
(!?) :: Ord k => Map k v -> k -> Maybe v
```

lookup, with the map first: m !? k. There is no (!), which would fail
on a missing key.

```haskell
findWithDefault :: Ord k => v -> k -> Map k v -> v
member :: Ord k => k -> Map k v -> Bool
notMember :: Ord k => k -> Map k v -> Bool
size :: Map k v -> Int
null :: Map k v -> Bool
lookupMin :: Map k v -> Maybe (k, v)
lookupMax :: Map k v -> Maybe (k, v)
deleteMin :: Map k v -> Map k v
deleteMax :: Map k v -> Map k v
```

## Lists

```haskell
toList :: Map k v -> [(k, v)]
```

The pairs, by increasing key.

```haskell
toAscList :: Map k v -> [(k, v)]
toDescList :: Map k v -> [(k, v)]
assocs :: Map k v -> [(k, v)]
keys :: Map k v -> [k]
elems :: Map k v -> [v]
```

## Changing and combining

```haskell
map :: (a -> b) -> Map k a -> Map k b
mapWithKey :: (k -> a -> b) -> Map k a -> Map k b
```

```haskell
traverseWithKey :: Applicative f => (k -> a -> f b) -> Map k a -> f (Map k b)
```

An action on each value, in the order of the keys, and the map of what
they give.

```haskell
filter :: (v -> Bool) -> Map k v -> Map k v
filterWithKey :: (k -> v -> Bool) -> Map k v -> Map k v
partition :: (v -> Bool) -> Map k v -> (Map k v, Map k v)
```

```haskell
split :: Ord k => k -> Map k v -> (Map k v, Map k v)
```

The keys smaller than k, and those larger.

```haskell
foldr :: (a -> b -> b) -> b -> Map k a -> b
foldrWithKey :: (k -> v -> b -> b) -> b -> Map k v -> b
foldlWithKey :: (b -> k -> v -> b) -> b -> Map k v -> b
```

```haskell
union :: Ord k => Map k v -> Map k v -> Map k v
```

Of a key in both, the value of the first map.

```haskell
unionWith :: Ord k => (v -> v -> v) -> Map k v -> Map k v -> Map k v
unions :: Ord k => [Map k v] -> Map k v
unionsWith :: Ord k => (v -> v -> v) -> [Map k v] -> Map k v
```

```haskell
intersectionWith :: Ord k => (a -> b -> c) -> Map k a -> Map k b -> Map k c
```

The keys in both, with their values combined.

```haskell
difference :: Ord k => Map k a -> Map k b -> Map k a
```

The first map without the keys of the second.

```haskell
fromDistinctAscList :: [(k, v)] -> Map k v
```

From pairs whose keys are in order, and each once, which is not checked:
in linear time.

## What containers has too

```haskell
insertWithKey :: Ord k => (k -> v -> v -> v) -> k -> v -> Map k v -> Map k v
```

```haskell
insertLookupWithKey :: Ord k => (k -> v -> v -> v) -> k -> v -> Map k v -> (Maybe v, Map k v)
```

The value that was there, and the map.

```haskell
adjustWithKey :: Ord k => (k -> v -> v) -> k -> Map k v -> Map k v
```

```haskell
update :: Ord k => (v -> Maybe v) -> k -> Map k v -> Map k v
```

The value at the key changed with f, which deletes it with Nothing.

```haskell
updateWithKey :: Ord k => (k -> v -> Maybe v) -> k -> Map k v -> Map k v
```

```haskell
alterF :: (Ord k, Functor f) => (Maybe v -> f (Maybe v)) -> k -> Map k v -> f (Map k v)
```

alter, with an action that says what the key has afterwards.

```haskell
lookupLT :: Ord k => k -> Map k v -> Maybe (k, v)
```

The pair with the largest key smaller than k, the smallest larger, and the
same or k itself.

```haskell
lookupGT :: Ord k => k -> Map k v -> Maybe (k, v)
```

The pair with the largest key smaller than k, the smallest larger, and the
same or k itself.

```haskell
lookupLE :: Ord k => k -> Map k v -> Maybe (k, v)
```

The pair with the largest key smaller than k, the smallest larger, and the
same or k itself.

```haskell
lookupGE :: Ord k => k -> Map k v -> Maybe (k, v)
```

The pair with the largest key smaller than k, the smallest larger, and the
same or k itself.

```haskell
lookupIndex :: Ord k => k -> Map k v -> Maybe Int
```

How many keys are smaller, if the key is there.

```haskell
fromListWithKey :: Ord k => (k -> v -> v -> v) -> [(k, v)] -> Map k v
```

```haskell
fromAscList :: Ord k => [(k, v)] -> Map k v
```

As fromList, fromListWith: a key out of its place is put in it.

```haskell
fromDescList :: Ord k => [(k, v)] -> Map k v
```

As fromList, fromListWith: a key out of its place is put in it.

```haskell
fromAscListWith :: Ord k => (v -> v -> v) -> [(k, v)] -> Map k v
```

```haskell
fromSet :: (k -> v) -> Set k -> Map k v
```

A map whose keys are a set's, and the keys of a map.

```haskell
keysSet :: Map k v -> Set k
foldl :: (b -> a -> b) -> b -> Map k a -> b
foldl' :: (b -> a -> b) -> b -> Map k a -> b
foldr' :: (a -> b -> b) -> b -> Map k a -> b
foldlWithKey' :: (b -> k -> v -> b) -> b -> Map k v -> b
foldrWithKey' :: (k -> v -> b -> b) -> b -> Map k v -> b
foldMapWithKey :: Monoid m => (k -> v -> m) -> Map k v -> m
```

```haskell
mapAccum :: (a -> b -> (a, c)) -> a -> Map k b -> (a, Map k c)
```

The values changed in the order of the keys, with something that goes
from each to the next.

```haskell
mapAccumWithKey :: (a -> k -> b -> (a, c)) -> a -> Map k b -> (a, Map k c)
```

```haskell
mapKeys :: Ord j => (k -> j) -> Map k v -> Map j v
```

The keys changed; of two that become the same, the value of the largest.

```haskell
mapKeysWith :: Ord j => (v -> v -> v) -> (k -> j) -> Map k v -> Map j v
```

```haskell
mapKeysMonotonic :: (k -> j) -> Map k v -> Map j v
```

With an f that keeps their order, which is not checked: in linear time.

```haskell
mapMaybe :: (a -> Maybe b) -> Map k a -> Map k b
mapMaybeWithKey :: (k -> a -> Maybe b) -> Map k a -> Map k b
mapEither :: (a -> Either b c) -> Map k a -> (Map k b, Map k c)
mapEitherWithKey :: (k -> a -> Either b c) -> Map k a -> (Map k b, Map k c)
partitionWithKey :: (k -> v -> Bool) -> Map k v -> (Map k v, Map k v)
unionWithKey :: Ord k => (k -> v -> v -> v) -> Map k v -> Map k v -> Map k v
```

```haskell
intersection :: Ord k => Map k a -> Map k b -> Map k a
```

The first map with only the keys of the second.

```haskell
intersectionWithKey :: Ord k => (k -> a -> b -> c) -> Map k a -> Map k b -> Map k c
infixl 9 \\
(\\) :: Ord k => Map k a -> Map k b -> Map k a
```

```haskell
differenceWith :: Ord k => (a -> b -> Maybe a) -> Map k a -> Map k b -> Map k a
```

The first, where f says what is left of a key that is in both.

```haskell
restrictKeys :: Ord k => Map k v -> Set k -> Map k v
```

With only the keys of a set, and without them.

```haskell
withoutKeys :: Ord k => Map k v -> Set k -> Map k v
```

With only the keys of a set, and without them.

```haskell
disjoint :: Ord k => Map k a -> Map k b -> Bool
```

```haskell
isSubmapOf :: (Ord k, Eq v) => Map k v -> Map k v -> Bool
```

Whether the second has all the keys of the first, with the same values.

```haskell
isSubmapOfBy :: Ord k => (a -> b -> Bool) -> Map k a -> Map k b -> Bool
```

```haskell
minView :: Map k v -> Maybe (v, Map k v)
```

The first value, or the last, and the rest of the map.

```haskell
maxView :: Map k v -> Maybe (v, Map k v)
```

The first value, or the last, and the rest of the map.

```haskell
minViewWithKey :: Map k v -> Maybe ((k, v), Map k v)
maxViewWithKey :: Map k v -> Maybe ((k, v), Map k v)
splitLookup :: Ord k => k -> Map k v -> (Map k v, Maybe v, Map k v)
```

```haskell
takeWhileAntitone :: (k -> Bool) -> Map k v -> Map k v
```

The keys for which p holds, when it holds for all those before one for
which it does, and the rest.

```haskell
dropWhileAntitone :: (k -> Bool) -> Map k v -> Map k v
```

The keys for which p holds, when it holds for all those before one for
which it does, and the rest.

```haskell
spanAntitone :: (k -> Bool) -> Map k v -> (Map k v, Map k v)
```

## Balancing

```haskell
valid :: Ord k => Map k v -> Bool
```

Whether the tree is as it should be: its keys in order, the size kept in
each node right, and every node balanced, as containers' valid checks.
