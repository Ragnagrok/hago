# Data.Function

Functions on functions, as Haskell's Data.Function.

Its source is [`lib/Data/Function.hgo`](../../lib/Data/Function.hgo).

```haskell
infixl 1 &
(&) :: a -> (a -> b) -> b
```

x & f is f x: the Prelude's |>, under Haskell's name.

```haskell
infixl 0 on
on :: (b -> b -> c) -> (a -> b) -> a -> a -> c
```

(==) `on` fst compares two pairs by their first element.

```haskell
fix :: ((a -> b) -> a -> b) -> a -> b
```

A function that gets itself, to call it again. Only of functions, since an
argument is computed before the call.

```haskell
applyWhen :: Bool -> (a -> a) -> a -> a
```

f x if the condition holds, and x as it is if not.

## Re-exported

- From [Prelude](Prelude.md): `($)`, `(.)`, `const`, `flip`, `id`.
