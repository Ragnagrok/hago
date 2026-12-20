# A hierarchy without Haskell's mistakes

The Prelude keeps Haskell's classes, but not the decisions that Haskell itself had to undo or
still lives with:

- **`Functor => Applicative => Monad` from the start.** `return` is not a method, just `pure`.
- **`Semigroup => Monoid`.** `<>` is the only way to combine, and there is no `mappend`.
- **`fail` lives in `MonadFail`,** not in `Monad`.
- **Folding and traversing go through `Foldable` and `Traversable`.** `sum`, `elem`, `length`,
  `mapM_` and friends work on any `Foldable`. `traverse_` only asks for `Applicative`, and
  `mapM` is just `traverse`. `mapM_` and `forM_` use `>>=`, as in base, which keeps the rest of
  a loop suspended until it runs.
- **`Num` is a ring:** `+`, `-`, `*`, `negate` and `fromInteger`. `abs` and `signum` only make
  sense with an order, so they are functions on `(Ord a, Num a)`, as in PureScript: a vector
  needs no `signum`, and a number with an order gets both for free. A type without an order,
  such as an expression tree, defines functions of its own, and an instance that defines `abs`
  is told so. `Num` does not require `Eq` or `Show`. A literal is made with another
  method, `fromInt`, from an `Int`: an instance with only `fromInteger`, as Haskell's, gets it
  from there, and one that defines it does not make a big number for every literal. A literal
  too big for an `Int` is made with `fromInteger`, from its digits. `Integral`
  requires `Ord` (not `Real` and `Enum`), and `quotRem` and `divMod` are functions over its
  `quot`, `rem`, `div` and `mod`. `Floating` has `sqrt`, `pi` and the rest, and an instance
  of one's own gets `tan`, the hyperbolic functions and the inverses from `asin` or `atan`.
- **No partial functions in the Prelude.** `head`, `tail`, `!!`, `maximum` and `minimum` return
  `Maybe`, and so does `read`: `read "4x" :: Maybe Int` is `Nothing`, not a crash. Dividing
  by zero still fails, and `divMaybe` and its kind are for a divisor from outside (see
  [Failures and cleanup](13-failures-and-cleanup.md) for where the line is).
- **Pattern matches cover every value,** or the program is rejected: the clauses of a function,
  a `case`, a lambda's patterns, `let Just x = ...` and `Just x <- ...` in `do`. The error shows
  a value nothing matches (`nothing matches Nothing`, `nothing matches 0`). Guards count when one
  is `otherwise` (or `True`), or when they complement each other: a condition and its `not`,
  `even` and `odd` of the same number, or comparisons of the same two values that between them
  cover less, equal and greater (`n > 0`, `n < 0`, `n == 0`) at `Int`, `Integer`, `Char`,
  `String` or `Bool`. Not at `Double`, where `n < 0` and `n >= 0` are both false for NaN, nor
  at a type whose `Ord` someone wrote, which need not be lawful.
- **No `Foldable` instance for tuples,** so `length (1, 2)` is a type error, not `1`.
- **`Enum` is total.** `toEnum`, `succ` and `pred` return `Maybe`, so `succ maxBound` is
  `Nothing` instead of a crash, and `[x ..]` on a bounded type stops at its last value.
- **No `Enum Double`** (nor `Enum Float`). `[0.1, 0.2 .. 1.0]` goes past `1.0` in Haskell,
  because a range of floating-point numbers cannot be exact. Hago refuses it and suggests
  mapping over a range of `Int`.
- **`Real` has `toDouble` where Haskell has `toRational`,** as `Fractional` has `fromDouble`
  where Haskell has `fromRational`: a literal with a point is a `Double` first, at any type, so
  at `Rational` `0.1` is the fraction the nearest `Double` is, and `0x0.1`, which a `Double`
  holds exactly, is `1 % 16`; and `realToFrac` (a `Float`
  as a `Double`, an `Int` as a `Float`) goes through one, without making a fraction of big
  numbers. `RealFrac` is what `truncate`, `round`, `floor` and `ceiling` take, with Haskell's
  types (`(RealFrac a, Integral b) => a -> b`), and `RealFloat` has `isNaN`, `isInfinite`,
  `isNegativeZero` and `floatDigits`. `ShowS`, `shows`, `showString`, `showChar` and
  `showParen` are there for code that builds text from the right, though `showsPrec` gives a
  `String`.
- **`foldl` is strict,** because the language is, and `foldl'` is the same.
- **`String` is not `[Char]`,** though a text between quotes is either
  ([The idea](01-the-idea.md#where-the-syntax-parts-from-the-haskell-2010-report)).
- **`|>` is in the Prelude:** `x |> f` is `f x`, Haskell's `&` from `Data.Function` under the
  name Elm, F# and OCaml give it, so a pipeline reads from top to bottom
  (`[1 .. n] |> filter even |> sum`). It compiles as the nested calls, fused the same.
  `Data.Sequence`'s `|>` is still add-at-the-end, and is the one meant where it is imported.
