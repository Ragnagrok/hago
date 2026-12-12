# Data.Functor.Const

The functor that holds a value of another type and none of its own: fmap
leaves it as it is. Reading through a lens is mapping into one
(Control.Lens's view), and its Applicative, over a Monoid, collects what
a traversal reads.

Its source is [`lib/Data/Functor/Const.hgo`](../../lib/Data/Functor/Const.hgo).

```haskell
newtype Const r a = Const r

instance Monoid r => Applicative (Const r)
instance Eq r => Eq (Const r a)
instance Foldable (Const r)
instance Functor (Const r)
instance Ord r => Ord (Const r a)
instance Show r => Show (Const r a)
instance Traversable (Const r)
```

```haskell
getConst :: Const r a -> r
```
