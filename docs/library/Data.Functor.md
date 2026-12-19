# Data.Functor

Functor and its functions, as Haskell's Data.Functor.

Its source is [`lib/Data/Functor.hgo`](../../lib/Data/Functor.hgo).

```haskell
infixl 1 <&>
(<&>) :: Functor f => f a -> (a -> b) -> f b
```

fmap with the function at the end: lookup k m <&> \v -> v + 1.

```haskell
infixl 4 $>
($>) :: Functor f => f a -> b -> f b
```

The same, with another value in the place of each.

## Re-exported

- From [Control.Monad](Control.Monad.md): `void`.
- From [Prelude](Prelude.md): `(<$>)`, `Functor`.
