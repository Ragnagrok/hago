# Data.PQueue.Prio.Min

Priority queues: values with a key each, of which the least is taken
first, as in Haskell's pqueue. What is next for an algorithm that goes by
distance or by time (Dijkstra's, a simulation of events), where a
Data.Map would keep in order what only has to give its least. Import it
qualified: import qualified Data.PQueue.Prio.Min as Queue.

There may be several values with the same key, and which of them comes
first is not said. For the largest key first, the keys are Down k (in
Data.Ord).

A queue is a pairing heap (Fredman, Sedgewick, Sleator and Tarjan, 1986),
a tree whose root is the least: insert, union and getMin take constant
time, and deleteMin a time logarithmic in the size, on average over a
series of them each on the queue that the one before left.

Its source is [`lib/Data/PQueue/Prio/Min.hgo`](../../lib/Data/PQueue/Prio/Min.hgo).

```haskell
data MinPQueue k a

instance (Ord k, Eq a) => Eq (MinPQueue k a)
instance Functor (MinPQueue k)
instance Ord k => Monoid (MinPQueue k a)
instance Ord k => Semigroup (MinPQueue k a)
instance (Ord k, Show k, Show a) => Show (MinPQueue k a)
```

How many it has, and the tree.

```haskell
empty :: MinPQueue k a
singleton :: k -> a -> MinPQueue k a
fromList :: Ord k => [(k, a)] -> MinPQueue k a
insert :: Ord k => k -> a -> MinPQueue k a -> MinPQueue k a
union :: Ord k => MinPQueue k a -> MinPQueue k a -> MinPQueue k a
unions :: Ord k => [MinPQueue k a] -> MinPQueue k a
null :: MinPQueue k a -> Bool
size :: MinPQueue k a -> Int
```

```haskell
getMin :: MinPQueue k a -> Maybe (k, a)
```

The least key and its value, which stay in the queue.

```haskell
deleteMin :: Ord k => MinPQueue k a -> MinPQueue k a
```

Without the least; an empty one stays empty.

```haskell
minView :: Ord k => MinPQueue k a -> Maybe (a, MinPQueue k a)
```

The value of the least key, and the queue without it.

```haskell
minViewWithKey :: Ord k => MinPQueue k a -> Maybe ((k, a), MinPQueue k a)
```

The least key and its value, and the queue without them.

```haskell
toAscList :: Ord k => MinPQueue k a -> [(k, a)]
```

By increasing key: each is taken when the list is asked for it, so the
first n cost no more than n deleteMin.

```haskell
toList :: MinPQueue k a -> [(k, a)]
```

In no order, in a time linear in the size.

```haskell
keys :: MinPQueue k a -> [k]
elems :: MinPQueue k a -> [a]
map :: (a -> b) -> MinPQueue k a -> MinPQueue k b
mapWithKey :: (k -> a -> b) -> MinPQueue k a -> MinPQueue k b
filter :: Ord k => (a -> Bool) -> MinPQueue k a -> MinPQueue k a
filterWithKey :: Ord k => (k -> a -> Bool) -> MinPQueue k a -> MinPQueue k a
```
