# Type classes

```haskell
class Show a => Shape a where
  area :: a -> Double
  name :: a -> String
  name x = show x                      -- a default method

data Square = Square Double deriving (Show)
data Pair a = Pair a a deriving (Show)

instance Shape Square where
  area (Square s) = s * s

instance Shape a => Shape (Pair a) where
  area (Pair x y) = area x + area y

describe :: Shape a => a -> String
describe s = name s ++ " has area " ++ show (area s)
```

There are also classes over type constructors, such as `Functor`, `Applicative`, `Monad`,
`Foldable` and `Traversable`, and you can write your own instances:

```haskell
data State s a = State (s -> (a, s))

instance Monad (State s) where
  m >>= k = State (\s -> case runState m s of
                           (a, s') -> runState (k a) s')

-- get and put as in examples/monads.hgo
label :: Tree a -> State Int (Tree (Int, a))
label t = traverse step t
  where
    step x = do
      n <- get
      put (n + 1)
      pure (n, x)
```

- **An instance's type may be a constructor applied to any types** (`FlexibleInstances`):
  `instance Describe [Int]` and `instance Describe [Bool]`, or `instance Num (Length Meters)`
  for metres only. A constraint takes the instance that can be it, and when several can
  (`Describe (Maybe _)` for `Maybe Int` and `Maybe Bool`), what the rest of the program or
  defaulting says decides, or the compiler asks for an annotation. Two instances a constraint
  could both be (`C (T a)` and `C (T Int)`) are refused: Hago never chooses between instances,
  so the one taken does not depend on which was found first.
- **`do` works in any monad.** It compiles to straight-line Go in IO, and to `>>=` elsewhere.
  `p <- e` can bind a pattern.
- **Data types can take a type constructor,** so monad transformers can be written: `data StateT
  s m a = StateT (s -> m (a, s))`. Go has no such type parameters, so each use gets its own Go
  type: `StateT s IO a` becomes `StateT__IO[S, A]`, generated only for the combinations the
  program uses.
  [`examples/transformers.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/transformers.hgo)
  defines `StateT`, `ExceptT`, `MonadTrans`, `MonadIO`, `MonadState` and `MonadError`, and runs
  one stack machine on `StateT [Int] (ExceptT String IO)` and on `ExceptT String (StateT [Int]
  IO)`.
- **Classes can have several parameters, with a functional dependency** from one of them to
  the others, as in mtl: `class Monad m => MonadState s m | m -> s`. The monad chooses the
  instance and fixes the state's type, so with `MonadState Int m`, `n <- get` makes `n` an
  `Int`. Instances that pass the operations through other transformers
  (`MonadState s m => MonadState s (ExceptT e m)`) make `get`, `put` and `throwError` work
  anywhere in a stack without `lift`, and a function asks only for what it uses:
  `pop :: (MonadState [Int] m, MonadError String m) => m Int`. Each stack it is used with gets
  its own copy, so this costs nothing at run time. The dependency is needed, from one
  parameter to all the others, since it chooses the instance: `class Convert a b`, without
  one, is rejected. A variable of the others that the chosen type does not fix is fixed by
  each use: in lens's `instance Field1 (a, c) (b, c) a b`, what the lens puts in the pair says
  what `b` is.
- **A method can have type variables of its own,** with constraints, in a class over plain
  types too: `class ListFn t where apply :: t -> [a] -> [a]` takes, in a value of `t`, a
  function that works on every list, which is most of what Haskell does with
  [rank-2 types](04-existentials-gadts-and-rank-2-types.md#no-rank-2-types).
  `both :: ListFn t => t -> ([Int], String)` uses it at two types; behind an existential, it
  can be used at two types inside the match.
- **An instance defines every method that has no default,** and at least one of the methods
  whose defaults use each other (`==` and `/=`, `show` and `showsPrec`, `compare` and `<=`). A
  default that only calls itself, as one that recurses on a list, is fine.
  Haskell only warns, and the program fails, or never ends, when the method is called; here
  it does not compile. A definition at the left margin under an `instance ... where` is not in
  the instance, and the error says so when it is named like a missing method.
- **Instances can be partial applications,** as in `Functor (Either e)`, `Monad ((->) r)` (a
  reader) and `Monoid w => Monad ((,) w)` (a writer).
- **`deriving (Eq, Ord, Show)`** expands into ordinary instances before type checking. A
  `deriving instance Show a => Show (T a)` (`StandaloneDeriving`) makes the same instance with
  the context and the type written out, so it can be for one type only (`Show (T Int)`), and
  for a type of another module that exports its constructors.
- **A type that wraps another can take its instance** in any class: `newtype App a = App
  (StateT Int IO a) deriving newtype (Functor, Applicative, Monad, MonadState Int)`, or that of
  a third type, with `deriving ... via` ([Taking another type's
  instances](10-newtypes-synonyms-and-deriving.md#taking-another-types-instances)).
- **Integer literals** are overloaded through `fromInt`, which is `fromInteger` for an `Int`,
  and decimal literals through `Fractional`. Ambiguous types default to `Int`, or to `Double` with `Fractional` or `Floating`,
  as in Haskell. Unsigned bindings without parameters follow the monomorphism restriction. A
  literal in a pattern is compared with `==`, so `0.5` matches at any type with `Eq` and
  `Fractional`, as `3` does at any with `Eq` and `Num`.

## Type arguments

`read "42"` can give many types, and something has to say which. An annotation can,
`(read "42" :: Maybe Int)`, and so can a type argument, `read @Int "42"`, which is shorter where
the type is only a part of the whole one:

```haskell
read @Int "42"                        -- Just 42
maxBound @Int                         -- 9223372036854775807
fromIntegral @Int @Double n           -- from Int, to Double
traverse @[] @Maybe f xs              -- the variables may stand for type constructors
Nothing @Int                          -- a constructor takes them too
```

It also makes sense of a method whose type does not mention its class's variable, which
nothing else could choose the instance of:

```haskell
class Named a where
  name :: String

instance Named Int where
  name = "Int"

instance Named a => Named [a] where
  name = "[" ++ name @a ++ "]"

both :: (Named a, Named b) => String
both = name @a ++ " and " ++ name @b  -- both @Int @[Int] is "Int and [Int]"
```

- **They go in the order the variables have in the signature,** from left to right, its context
  first, as in GHC: `convert :: (Show b, Read a) => a -> b` takes `b` and then `a`. The signature
  `:type convert` and `hago doc` show has them in that order. The variable of a method's class
  comes before the method's own, so `traverse` takes `t`, `f`, `a` and `b`. In a constraint on
  fields, what the fields are comes before what has them, as it is written:
  `{ size :: s } r =>` is `s` and then `r`.
- **A constructor takes its type's parameters,** in the order of the declaration: for
  `data Swapped b a = Swapped a b`, `b` and then `a`. One declared by its signature, after
  `where`, takes them in the signature's order.
- **A synonym counts as what it stands for:** `second :: Lens' (a, Int) Int` is
  `Functor f => (Int -> f Int) -> (a, Int) -> f (a, Int)`, so `f` comes before `a`. GHC puts the
  variables of the synonym's `forall` last.
- **`_` leaves one to be inferred,** whole or inside a type (`@_`, `@(Maybe _)`), and those left
  out at the end are inferred too.
- **Only a name with a signature takes them,** a constructor or a method, since its signature is
  what gives the order; a definition without one, or a lambda's argument, does not. They go
  right after the name, before its other arguments.
- **A type argument can use the type variables of the signature around it,** without a
  `forall`, as any type inside a definition can.
- **A `forall` may start a signature,** as in code written for GHC, and then the arguments go in
  its order: `pair :: forall b a. a -> b -> (a, b)` takes `b` and then `a`. It names every type
  variable of the signature, but for those of what is around (the class's, the instance's, the
  function's a local signature is in), and one it names is new: without it, the `a` of a local
  signature may be the one around. It goes nowhere else: inside a type it would be a
  [rank-2 type](04-existentials-gadts-and-rank-2-types.md#no-rank-2-types).
- **The `@` has a space before it and none after,** which tells it from `x@(Just _)`. A pattern
  takes no type argument.

An argument too many, a type constructor where a type goes, and a type without the instance the
signature asks for are errors at the argument. When nothing fixes a type, the error says which
argument would: `convert @_ @T`.

## How they compile

Classes compile by **specialisation**, as in Rust and MLton:

- **Every function with a constraint, or polymorphic over a type constructor, is a template.**
  The compiler makes one copy per instance or constructor it is used at: `nfib :: (Ord a, Num a)
  => a -> a` used at `Int` becomes `nfib__Int`, and `traverse` used at `State Int` gets its own
  copy.
- **Every method call is a direct call to the instance's function,** which Go inlines when it
  is small: `n + 1` on `Int` ends up as a plain `+`.
- **No dictionary exists at run time.** Go generics range over types, not type constructors
  (there is no `F[_]`), so a `Functor f` dictionary could not exist anyway.
- **Type variables without constraints stay Go generics,** so `map` is still one function.
- **A polymorphic value is a template too,** so it is computed once per type. `table :: Num a
  => [a]` used at `Int` and at `Double` becomes two Go variables, each computed once, as a
  monomorphic value would be. Only a use inside a generic function, at that function's own type
  variable, still recomputes it, because Go has no generic variables.

There is no polymorphic recursion: a function that calls itself at a larger type, as
`size :: Perfect a -> Int` does on `data Perfect a = Zero a | Succ (Perfect (a, a))`, would
need a copy for each type, without end. It is an error that names the function, with a class
constraint or without one, and `deriving` on such a type is one too. The type itself is
allowed.
