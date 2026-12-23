# Data.HashMap.Strict

Maps from keys to values by the hash of the key, as in Haskell's
unordered-containers: a value, as a Data.Map is, that is never changed,
with no order in its keys. Looking up is two to five times as fast as in a
Data.Map from a thousand keys on, the more so the longer it takes to
compare two keys, and so is a loop that builds one. A key needs Eq and
Hashable (see Data.Hashable). Import it qualified:
import qualified Data.HashMap.Strict as HashMap.

The names and the types are those of Haskell's. What it gives in some
order (toList, keys, foldr, show) is in that of the hashes: the same in
every run, for the same keys, and of no use. What needs an order, the
least key or a range of them, is in Data.Map, and a table that only one
place changes, in IO or ST, is a Data.HashTable, which is faster. A set
is a HashMap k ().

A map built by fromList, or by a fold or a loop that passes it to itself,
is changed in place, since nothing else can see it, as a Data.Map is;
elsewhere insert and delete copy the few nodes over the key, and take what
a Data.Map's do.

Its source is [`lib/Data/HashMap/Strict.hgo`](../../lib/Data/HashMap/Strict.hgo).

```haskell
foreign import go type "*rt_HashMap" HashMap k v

instance (Hashable k, Eq k, Eq v) => Eq (HashMap k v)
instance Foldable (HashMap k)
instance Functor (HashMap k)
instance (Hashable k, Eq k) => Monoid (HashMap k v)
instance (Hashable k, Eq k) => Semigroup (HashMap k v)
instance (Show k, Show v) => Show (HashMap k v)
```

```haskell
empty :: HashMap k v
singleton :: (Eq k, Hashable k) => k -> v -> HashMap k v
```

```haskell
fromList :: (Eq k, Hashable k) => [(k, v)] -> HashMap k v
```

From pairs; of two pairs with the same key, the last one wins.

```haskell
fromListWith :: (Eq k, Hashable k) => (v -> v -> v) -> [(k, v)] -> HashMap k v
```

From pairs, combining the values of a key with f: f new old.

```haskell
null :: HashMap k v -> Bool
size :: HashMap k v -> Int
member :: (Eq k, Hashable k) => k -> HashMap k v -> Bool
lookup :: (Eq k, Hashable k) => k -> HashMap k v -> Maybe v
```

```haskell
infixl 9 !?
(!?) :: (Eq k, Hashable k) => HashMap k v -> k -> Maybe v
```

lookup, with the map first: m !? k.

```haskell
findWithDefault :: (Eq k, Hashable k) => v -> k -> HashMap k v -> v
insert :: (Eq k, Hashable k) => k -> v -> HashMap k v -> HashMap k v
```

```haskell
insertWith :: (Eq k, Hashable k) => (v -> v -> v) -> k -> v -> HashMap k v -> HashMap k v
```

If the key is there, its value becomes f new old.

```haskell
delete :: (Eq k, Hashable k) => k -> HashMap k v -> HashMap k v
```

```haskell
adjust :: (Eq k, Hashable k) => (v -> v) -> k -> HashMap k v -> HashMap k v
```

The value at the key changed with f, if the key is there.

```haskell
update :: (Eq k, Hashable k) => (v -> Maybe v) -> k -> HashMap k v -> HashMap k v
```

The same, and Nothing deletes it.

```haskell
alter :: (Eq k, Hashable k) => (Maybe v -> Maybe v) -> k -> HashMap k v -> HashMap k v
```

f is given the value at the key, if there is one, and says what the key
has afterwards: Nothing deletes it.

```haskell
union :: (Eq k, Hashable k) => HashMap k v -> HashMap k v -> HashMap k v
```

The keys of both; where both have one, the value of the first.

```haskell
unionWith :: (Eq k, Hashable k) => (v -> v -> v) -> HashMap k v -> HashMap k v -> HashMap k v
unions :: (Eq k, Hashable k) => [HashMap k v] -> HashMap k v
```

```haskell
intersection :: (Eq k, Hashable k) => HashMap k a -> HashMap k b -> HashMap k a
```

The keys that are in both, with the values of the first.

```haskell
intersectionWith :: (Eq k, Hashable k) => (a -> b -> c) -> HashMap k a -> HashMap k b -> HashMap k c
```

```haskell
difference :: (Eq k, Hashable k) => HashMap k a -> HashMap k b -> HashMap k a
```

The keys of the first that are not in the second.

```haskell
map :: (a -> b) -> HashMap k a -> HashMap k b
mapWithKey :: (k -> a -> b) -> HashMap k a -> HashMap k b
filter :: (v -> Bool) -> HashMap k v -> HashMap k v
filterWithKey :: (k -> v -> Bool) -> HashMap k v -> HashMap k v
mapMaybe :: (a -> Maybe b) -> HashMap k a -> HashMap k b
mapMaybeWithKey :: (k -> a -> Maybe b) -> HashMap k a -> HashMap k b
foldrWithKey :: (k -> v -> b -> b) -> b -> HashMap k v -> b
foldlWithKey' :: (b -> k -> v -> b) -> b -> HashMap k v -> b
toList :: HashMap k v -> [(k, v)]
keys :: HashMap k v -> [k]
elems :: HashMap k v -> [v]
```
