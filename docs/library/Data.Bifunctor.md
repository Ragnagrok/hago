# Data.Bifunctor

What has two types to map over, as Haskell's Data.Bifunctor.

Its source is [`lib/Data/Bifunctor.hgo`](../../lib/Data/Bifunctor.hgo).

```haskell
class Bifunctor p where
  bimap :: (a -> b) -> (c -> d) -> p a c -> p b d
  first :: (a -> b) -> p a c -> p b c
  second :: (b -> c) -> p a b -> p a c
```

Methods with a default definition: `first`, `second`.

## Instances for the types the language has

```haskell
instance Bifunctor (,)
```
