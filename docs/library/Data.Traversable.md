# Data.Traversable

Traversable and its functions, as Haskell's Data.Traversable.

Its source is [`lib/Data/Traversable.hgo`](../../lib/Data/Traversable.hgo).

```haskell
for :: (Traversable t, Applicative f) => t a -> (a -> f b) -> f (t b)
```

traverse with the function at the end.

## Re-exported

- From [Data.List](Data.List.md): `mapAccumL`, `mapAccumR`.
- From [Prelude](Prelude.md): `forM`, `mapM`, `Traversable`.
