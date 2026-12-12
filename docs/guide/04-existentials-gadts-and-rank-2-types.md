# Existentials, GADTs and rank-2 types

## Existential types

A constructor can hide the type of a field, with what a class says of it. It is declared
with the syntax of Haskell's GADTs, a constructor a line with its signature:

```haskell
data Shape where
  Shape :: HasArea a => a -> Shape

describe :: Shape -> String
describe (Shape x) = name x ++ " of area " ++ show (area x)

shapes = [Shape (Circle 1), Shape (Square 2)]   -- circles and squares in one list
```

A match on `Shape` can use what it holds as the context says, and nothing more: its type cannot
leave the match, and only a `case`, a function's clause or `p <- e` in a `do` opens it, not a
lambda or a pattern binding (`let Shape x = s`). The context speaks of the hidden types only,
and the result is the type with its parameters as they are (`Box a`, never `Box Int`): Hago's
GADTs hide types but do not refine them (see [the next
section](#typed-languages-without-gadts-that-refine-types) for why, and what to write instead).
A type with a constructor that hides one is not derived; its instances are written, from what
the context gives.

**They compile without dictionaries, too.** Hago sees the whole program, so it knows every type
each constructor is given: `Shape` becomes one Go type for each (a `Circle` in a `Shape`, a
`Square` in a `Shape`), and a match on it a copy of the alternative for each, with `area` called
directly. The price is that a value must be made where its type is known, at a concrete type or
in a function with a constraint on it (which has a copy for each type), and that a match on one
cannot make a larger type from the one it opens (`Shape [x]` from `Shape x`), which would make
types without end.
[`examples/existentials.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/existentials.hgo)
shows them.

## Typed languages, without GADTs that refine types

In Haskell, a GADT's constructor can give its type a particular parameter, and a match on it
tells the type checker what the parameter is in that branch:

```haskell
data Expr a where              -- Haskell, not Hago
  IntE :: Int -> Expr Int
  Leq  :: Expr Int -> Expr Int -> Expr Bool
  If   :: Expr Bool -> Expr a -> Expr a -> Expr a

eval :: Expr a -> a
eval (IntE n) = n               -- here a is Int
eval (Leq x y) = eval x <= eval y   -- here a is Bool
```

This is what makes a typed syntax tree: a term that is not well typed cannot be built, and
`eval` needs no check at run time. Hago does not have it, by choice:

- **It changes type inference for everyone.** Inside a branch the checker has to assume
  `a ~ Int`, and in the next `a ~ Bool`: equalities that hold in one place only. Inference
  stops being Hindley-Milner, a function that matches on such a type needs its signature,
  and GHC needed an algorithm of its own (OutsideIn(X)) to keep it decidable.
- **Its errors are among Haskell's hardest** ("could not deduce `a ~ Int` from the context",
  "`a` is a rigid type variable"), for a programmer who is learning, which is who Hago is for.
- **What it is for is narrow:** typed interpreters and typed DSLs. Mixing types behind a class,
  the other common use of GADTs, Hago has already, with [existential types](#existential-types).
- **It would not make the interpreter faster.** GHC's GADT interpreter takes the time of
  one over a tree with a `Value` type and checks at run time (below).

What Hago has gives the same guarantee another way: **tagless final** (Carette, Kiselyov and
Shan, 2009). Each construct of the language is a method of a class over `r`, the
interpretation; `r a` is a term of type `a`; and each interpretation is an instance:

```haskell
class Lang r where
  int :: Int -> r Int
  leq :: r Int -> r Int -> r Bool
  if_ :: r Bool -> Lazy (r a) -> Lazy (r a) -> r a
  lam :: (r a -> r b) -> r (a -> b)
  app :: r (a -> b) -> r a -> r b

newtype Eval a = Eval a                     -- computes the value

eval :: Eval a -> a
eval (Eval x) = x

instance Lang Eval where
  int n = Eval n
  leq (Eval x) (Eval y) = Eval (x <= y)
  if_ (Eval c) t e = if c then t else e
  lam f = Eval (\x -> eval (f (Eval x)))
  app (Eval f) (Eval x) = Eval (f x)

newtype Pretty a = Pretty (Int -> String)   -- prints the term; and so on

term :: Lang r => r Int                     -- written once, for every r
term = if_ (leq (int 3) (int 10)) (int 1) (int 2)
```

`if_ (int 0) (int 1) (int 2)` is a type error, as it would be with the GADT: the condition is an
`r Int`, not an `r Bool`. And since Hago specialises the whole program, a term at `Eval` has no
tree and no dictionary left: its Go is the Go of what it computes.
[`examples/tagless.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/tagless.hgo) has
the whole language, with `Eval`, `Pretty` and a count of the nodes.

| A typed interpreter, a function of the language applied five million times | Hago | GHC |
|---|---|---|
| tagless final ([`bench/interp-tagless.hgo`](https://github.com/Ragnagrok/hago/blob/main/bench/interp-tagless.hgo)) | <0.01 s | <0.01 s |
| a tree and a `Value` type, checked at run time ([`bench/interp-value.hgo`](https://github.com/Ragnagrok/hago/blob/main/bench/interp-value.hgo)) | 0.33 s | 0.20 s |
| a GADT, as above, with typed variables ([`bench/ghc/interp-gadt.hs`](https://github.com/Ragnagrok/hago/blob/main/bench/ghc/interp-gadt.hs)) | — | 0.19 s |

When a program needs **a tree**, to transform or optimise terms before running them, it can
keep the tree without types inside a module and give out only functions that build well
typed ones. A type parameter that no field uses (a phantom type) carries the term's type,
and the module's export list keeps the constructor hidden:

```haskell
module Typed (Typed, intE, leqE, ifE, run) where   -- Typed is abstract

newtype Typed a = Typed Term                 -- a Term of type a

intE :: Int -> Typed Int
intE n = Typed (Lit n)

leqE :: Typed Int -> Typed Int -> Typed Bool
leqE (Typed x) (Typed y) = Typed (Leq x y)

ifE :: Typed Bool -> Typed a -> Typed a -> Typed a
ifE (Typed c) (Typed t) (Typed e) = Typed (If c t e)
```

Outside the module, no ill-typed tree can be made. Inside it, the evaluator still checks
the tags of its `Value`s, but those checks cannot fail. A `Lang` instance that builds such a
tree gives both: terms written once, and a tree when one is wanted.

## No rank-2 types

There are no rank-2 types, by choice: no `forall` inside a type, as in `newtype Church a =
Church (forall r. (a -> r -> r) -> r -> r)`. What they are mostly for is here otherwise. A
function that works at every type, given as a value, is a method with a type variable of its own
(`class ListFn t where apply :: t -> [a] -> [a]`, in [Type classes](03-type-classes.md)). An
encoding such as Church's takes the result as a parameter, `newtype Church r a = Church ((a -> r
-> r) -> r -> r)`, and a value defined at the top is copied for each result it is folded to
([`examples/church.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/church.hgo)). What
is lost is folding one value given as an argument to two results in one function. Either way of
compiling them was decided against: a copy for each result spreads to every generic function on
the way, and Go's `any` in place of `r` boxes values and works only where `r` is not inside
another type.

`runST`, whose type in Haskell is rank 2, has a rule of its own (see
[Mutable state](15-mutable-state.md)), and lenses are of rank 1, as van Laarhoven's are (see
[Lenses](07-records-and-lenses.md#lenses)).
