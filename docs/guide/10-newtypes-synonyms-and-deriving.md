# Newtypes, synonyms, comprehensions and deriving

## Newtypes are free, and so is data with one field

In a strict language, `newtype` means the same as `data` with one constructor and one strict
field: Haskell needs the keyword because there a `data` adds a value of its own, the box not
computed yet, and here nothing is computed later. So in Hago the two are the same, and both are
free. After specialisation, when every instance has already been chosen by type, each is
replaced by the type it wraps. Wrapping, unwrapping and the Go type disappear: `newtype Meters
= Meters Double` and `data Meters = Meters Double` are both a `float64` in the Go output, a
`[Meters]` is a list of `float64`, and each keeps its own instances. A `StateT` compiles to
plain closures. Both may wrap a function that values defined in terms of each other share
([`examples/wrappers.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/wrappers.hgo)).

`newtype` stays, so that Haskell code compiles, and still says that the type has one
constructor with one field. A `data` whose field is lazy (`Lazy`) is not replaced, since its field
is a thunk, and neither is either kind if it contains itself (`newtype Fix f = Fix (f (Fix f))`)
or is passed without all its arguments to a data type that takes a type constructor.

## Synonyms, comprehensions, deriving

```haskell
type Pair a = (a, a)

[(a, b) | a <- [1 .. 4], b <- ['x', 'y'], odd a]
[n * n | Just n <- maybes]                  -- elements that don't match are skipped
take 5 [n | n <- [1 ..], let sq = n * n, sq `mod` 3 == 1]

data Tree a = Leaf | Node (Tree a) a (Tree a)
  deriving (Show, Functor, Foldable, Traversable)
```

- **`type` synonyms** take parameters and can be exported. They must be given all their
  arguments, and a synonym that refers to itself is an error. One can be a type with a `forall`
  and a context (`type Lens s a = forall f. Functor f => (a -> f a) -> s -> f s`): it can only
  be a signature's whole type, or what its arrows give in the end, and its variable and context
  become the signature's (see [Lenses](07-records-and-lenses.md#lenses)); anywhere else it would
  be a rank-2 type, and the error says so.
- **Guards** have several qualifiers, as in Haskell 2010: conditions, patterns (`| Just v <-
  Map.lookup k m, v > 10 = ...`) and `let`s; when one fails, the next guard is tried, then the
  next clause
  ([`examples/pattern-guards.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/pattern-guards.hgo)).
  The expression a pattern is matched against is computed once.
- **Several patterns for one branch** are separated by `;`, or each has a line of its own, as
  with GHC's `OrPatterns`: `Sat; Sun -> True`, and inside another pattern, or as an argument, in
  parentheses: `f (Just (1; 2)) = ...`. They bind no variables. Every one counts for whether the
  branches cover every value, so unlike `_` they still say which are missing when the type gets
  one more constructor.
- **`\cases`** is a function of several arguments by clauses, without a name, as `\case` is of
  one: `zipWith (\cases 0 _ -> 0; x y -> x * y) xs ys`.
- **A pattern may say its type,** in parentheses or before a `<-`: `\(n :: Int) -> n + 1`,
  `size :: Int <- readLn`. A type variable that nothing around has is the type it turns out to
  be, for the signatures inside too
  ([`examples/or-patterns.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/or-patterns.hgo)
  has the three).
- **List comprehensions** have generators, guards and `let`, and they are lazy, like the lists
  they build. A generator is a `foldr` that puts each element before the rest or skips it, as
  GHC translates them, so a comprehension kept as a list is a loop that skips what the guards
  drop and makes a cell for each element when it is reached.
- **`deriving`** covers `Eq`, `Ord`, `Show`, `Read`, `Enum`, `Bounded`, `Functor`, `Foldable`
  and `Traversable`. `Enum` needs constructors without fields; `[minBound .. maxBound]` lists
  every value of such a type. The last three map over the last type parameter. `Show` prints
  records with their fields, as Haskell does. With `Data.Json` imported, it also covers
  `ToJson` and `FromJson` ([JSON](09-the-standard-library.md#json)), and with `Data.Ix`, `Ix`.

## Taking another type's instances

`deriving` writes an instance from the constructors. A type that wraps another can also take
the instance of what it wraps, with `deriving newtype`, or of a third type that wraps the same,
with `deriving ... via`, in any class:

```haskell
newtype Score = Score Int
  deriving (Eq, Ord, Show)                   -- or deriving stock: Score 3
  deriving newtype (Num)                     -- Score 1 + 2, with Int's +
  deriving (Semigroup, Monoid) via (Sum Int) -- Sum's <>

newtype App a = App (ReaderT Config (StateT Int IO) a)
  deriving newtype (Functor, Applicative, Monad, MonadReader Config, MonadState Int, MonadIO)

data Colour = Red | Green | Blue
  deriving (Describe) via (Quoted Colour)    -- Quoted a wraps an a, and has an instance
```

- **It costs nothing.** The compiler makes the instance you would write by hand, where each
  method is the other type's with what it takes unwrapped and what it gives wrapped, and once
  the types are erased that is the other type's method: the `App` above compiles to the Go of
  the stack it wraps. There is no `coerce` and there are no roles.
- **A `data` with one constructor and one strict field** can have them too, as it is the same
  as a `newtype`. With `via`, any type can, if the two wrap the same.
- **The class can be one of the program's,** with superclasses, defaults, methods with
  constraints of their own, or several parameters and a dependency: its last type is the new
  one, and the others are written (`MonadState Int`). A default is the wrapped type's too:
  one that uses `show` shows what is inside.
- **The context is worked out:** `newtype Wrap a = Wrap [a] deriving newtype (Eq)` is
  `instance Eq a => Eq (Wrap a)`. Alone, as `deriving newtype instance Eq a => Eq (Wrap a)` or
  `deriving via (Sum Int) instance Semigroup Score`, it is the one written.
- **What cannot be wrapped is an error** that names the method. Values are wrapped inside
  functions, tuples, any `Functor` (lists, `Maybe`, `IO`) and the types whose constructors are
  visible; not inside a type constructor the method leaves open, as the `f` of `traverse ::
  Applicative f => (a -> f b) -> t a -> f (t b)`, nor a `Set`. `Traversable` is derived with
  plain `deriving`.

Plain `deriving (Num)` is an error that says to write `deriving newtype`, where GHC takes it
when the extension is on: which instance it is should be seen. The pragmas
`DerivingStrategies`, `GeneralizedNewtypeDeriving` and `DerivingVia` are accepted, and change
nothing ([`examples/deriving-newtype.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/deriving-newtype.hgo)).

## No Template Haskell

There is no Template Haskell, by choice. Code run while compiling would make the compiler much
larger and fit badly with specialising the whole program, and most of what it is used for Hago
has otherwise: `deriving` (`Eq`, `Ord`, `Show`, `Read`, ...) writes instances, and records are
read with a dot, without lenses, and `hago test` finds a module's properties by their type, as
`quickCheckAll` does. What is left is code written once (an instance), which a person, a script
or an LLM can write and check in as `.hgo` files, as `go generate` does: plain code anyone can
read. What that loses is staying in step by itself: generated code does not change when the
type does, so it is written again.
