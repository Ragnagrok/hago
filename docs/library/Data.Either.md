# Data.Either

Functions on lists of Eithers, as Haskell's Data.Either. either is in the
Prelude, and so is rightToMaybe.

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

```haskell
isLeft :: Either a b -> Bool
isRight :: Either a b -> Bool
```

```haskell
fromLeft :: a -> Either a b -> a
```

What is there, or the first argument if it is the other.

```haskell
fromRight :: b -> Either a b -> b
```

```haskell
note :: e -> Maybe a -> Either e a
```

What is there, or else why it was needed: in a do of Either,
price <- note (Unknown k) (Map.lookup k prices).

## Re-exported

- From [Prelude](Prelude.md): `either`.
