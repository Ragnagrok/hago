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
- **List comprehensions** have generators, guards and `let`, and they are lazy, like the lists
  they build. A generator is a `foldr` that puts each element before the rest or skips it, as
  GHC translates them, so a comprehension kept as a list is a loop that skips what the guards
  drop and makes a cell for each element when it is reached.
- **`deriving`** covers `Eq`, `Ord`, `Show`, `Read`, `Enum`, `Bounded`, `Functor`, `Foldable`
  and `Traversable`. `Enum` needs constructors without fields; `[minBound .. maxBound]` lists
  every value of such a type. The last three map over the last type parameter. `Show` prints
  records with their fields, as Haskell does.

## No Template Haskell

There is no Template Haskell, by choice. Code run while compiling would make the compiler much
larger and fit badly with specialising the whole program, and most of what it is used for Hago
has otherwise: `deriving` (`Eq`, `Ord`, `Show`, `Read`, ...) writes instances, and records are
read with a dot, without lenses. What is left is code written once (an instance, a list of
properties for `runTests`), which a person, a script or an LLM can write and check in as `.hgo`
files, as `go generate` does: plain code anyone can read. What that loses is staying in step by
itself: generated code does not change when the type does, so it is written again, and
`runTests` does not find a new property as `quickCheckAll` would.
