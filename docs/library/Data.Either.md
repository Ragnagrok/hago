# Data.Either

Functions on lists of Eithers, as Haskell's Data.Either. either is in the
Prelude, and so is rightToMaybe; case says the rest.

Its source is [`lib/Data/Either.hgo`](../../lib/Data/Either.hgo).

```haskell
lefts :: [Either a b] -> [a]
rights :: [Either a b] -> [b]
```

```haskell
partitionEithers :: [Either a b] -> ([a], [b])
```

What is Left and what is Right, each in order: the errors of a whole
input at once, and not only the first, as traverse gives.

## Re-exported

- From [Prelude](Prelude.md): `either`.
