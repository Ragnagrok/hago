# Status

What Hago has, what is next, and what it leaves out on purpose, as of 2026-12-30. This page is
updated in the same commit as the work it describes; [progress.md](../progress.md) is the log of
how each piece was done.

Hago is a prototype. The pipeline (layout rule, parser, Hindley-Milner inference that
elaborates into a typed core, Go generation) works from end to end. Of Haskell 2010 it has what
the audit of the Report (2026-12-05) did not leave out on purpose, listed below, and of what GHC
added since, what fits a strict language compiled by specialisation.

## What there is

- `data` with lazy fields (`Lazy`) and `deriving`, records, `newtype`, `type` synonyms, list
  comprehensions, type signatures with contexts, multi-clause functions, guards (with patterns
  and `let`), `where`, `let`, `case`, `if`, lambdas, `do` in any monad, as-patterns, pattern
  bindings (`let (q, r) = ...`), `e :: t` annotations, literals with exponents. See
  [Laziness, loops and the stack](guide/06-laziness-loops-and-the-stack.md) and
  [Newtypes, synonyms, comprehensions and deriving](guide/10-newtypes-synonyms-and-deriving.md).
- `class` with superclasses, default methods and constrained methods, `instance` with contexts,
  classes over types and over type constructors, classes with several parameters and a
  functional dependency, methods with type variables of their own, `FlexibleInstances` without
  overlap, `StandaloneDeriving`, `deriving newtype` and `deriving via` for any
  class, all compiled by specialisation, with no dictionaries at run
  time ([Type classes](guide/03-type-classes.md)). `Int`, `Integer` (any size, Go's
  `*big.Int`), `Double`, `Float` (Go's `float32`, what graphics libraries take), `Char`,
  `String`, `Bool`, and `Int8` to `Word64`.
- A Prelude with Haskell's classes in the order GHC came to (`Functor => Applicative =>
  Monad`, `Semigroup => Monoid`, `Foldable`, `Traversable`, `MonadFail`), no partial
  functions, and every pattern match checked to cover every value
  ([A hierarchy without Haskell's mistakes](guide/05-the-class-hierarchy.md)).
- Haskell 2010's literals, with GHC2021's: numbers in hexadecimal (`0xFF`), octal (`0o17`),
  binary (`0b1010`) and with underscores (`1_000_000`), floating-point ones in hexadecimal
  (`0x1.8p3`); every escape (`'\SOH'`, `'\^A'`,
  `'\o101'`, `\&`), gaps in strings, and strings over several lines in `"""`, as GHC 9.12's
  `MultilineStrings`. Types with no constructors (`data Void`), a `case` with no alternatives
  over one, and `deriving` for them. Bang patterns, which change nothing. GHC2021's `\case`,
  `\cases`, several patterns for a branch (`Sat; Sun -> True`), a pattern that says its type,
  tuple sections (`(,True)`, `(x,)`), a multiway `if | c -> e | ...` (whose guards must cover
  every case, as any guards must), a `do`, a lambda, a `case`, an `if` or a `let` as the last
  argument (`when c do ...`, `forM_ xs \x -> ...`), and `import M qualified as N`. A
  `{-# LANGUAGE #-}` pragma may name the extensions Hago has anyway (`BangPatterns`,
  `LambdaCase`, `OrPatterns`, `TupleSections`, `MultiWayIf`, `BlockArguments`, `FlexibleInstances`,
  `StandaloneDeriving`, `DerivingStrategies`, `GeneralizedNewtypeDeriving`, `DerivingVia`,
  `EmptyCase`, `NumericUnderscores`, `MultilineStrings`, `OverloadedRecordDot`,
  `TypeApplications`, `ScopedTypeVariables`, `ExplicitForAll`, `HexFloatLiterals`, `StrictData`
  and others); any other is refused.
- `show` of a `Char` or a `String` writes Haskell's escapes (`'\SOH'`, `"\SO\&H"`), and `read`
  reads them, but a character that can be printed stays as it is: `show "ñandú"` is
  `"ñandú"`, where GHC gives `"\241and\250"`. `deriving` asks nothing of a parameter no field
  has, as the `u` of `newtype Length u = Length Double`.
- Operators with `infixl`/`infixr`/`infix` declarations, sections, backquotes, tuples of up to
  fifteen elements (as Haskell 98 asks; past that, a record), list literals, and ranges
  (`[a ..]`, `[a, b ..]`, `[a .. c]`, `[a, b .. c]`) over any `Enum`.
- Let-polymorphism, with dependency analysis of unsigned bindings, for local functions too: a
  local helper can be used at several types and have constraints. Go function literals cannot
  be generic, so such a function moves to the top level, taking the local variables it uses as
  extra parameters.
- A local signature, or a type annotation, is as general as it says, as in Haskell 2010; and a
  type variable in it may also be the one of that name in the signature around it, as with
  GHC's `ScopedTypeVariables`, without a `forall`: `go :: [a] -> [a]` can use an `x :: a` of
  the function it is in. A `forall` at the start of a signature is accepted, and gives the order
  of the type arguments. An instance may give its methods' signatures (`InstanceSigs`).
- Type arguments (`read @Int`, `maxBound @Int`, `traverse @[] @Maybe`), in GHC's order, for
  every name with a signature and for constructors
  ([Type arguments](guide/03-type-classes.md#type-arguments)).
- Records read with a dot, whose fields are not functions, and functions over every record
  with a field; `Control.Lens` with every optic of the lens library by name, and `#name` for
  the lens of a field ([Records and lenses](guide/07-records-and-lenses.md)).
- Existential types, declared as GADTs are (`data Shape where Shape :: HasArea a => a ->
  Shape`), and compiled without dictionaries
  ([Existentials, GADTs and rank-2 types](guide/04-existentials-gadts-and-rank-2-types.md)).
- Modules with export and import lists, compiled separately with a cache, and packages that are
  Go modules, with `hago diff` to say what a new version changed
  ([Modules and packages](guide/08-modules-and-packages.md)).
- `foreign import go`, and `foreign import go type` ([Calling Go](guide/12-calling-go.md)); and
  `foreign import go embed`, which puts files in the program, as Go's `//go:embed`
  ([Files inside the program](guide/12-calling-go.md#files-inside-the-program)).
- `foreign export go`, which makes a Go package of a module, or a WebAssembly module
  ([A Go package written in Hago](guide/12-calling-go.md#a-go-package-written-in-hago)).
- Threads, MVars, Go's channels and `select`, `async`, and `parMap`; and cancellation through
  Go's `context`: what loses a `race` or takes longer than its `timeout` stops where it waits
  ([Concurrency](guide/14-concurrency.md)).
- Cleanups that run when an action fails or the program exits (`bracket`, `finally`), and
  `try` to stop a failure ([Failures and cleanup](guide/13-failures-and-cleanup.md)).
- Vectors (Go slices) and iterators (Go's `iter.Seq`)
  ([Lists, iterators and vectors](guide/11-lists-iterators-and-vectors.md)).
- Mutable references, vectors and hash tables, in IO and in ST, with a pure `runST`
  ([Mutable state](guide/15-mutable-state.md)).
- Files and directories (`System.Directory`, `System.FilePath`), and bytes (`Data.ByteString`,
  over Go's `[]byte`), for files, handles, hashes and HTTP bodies that are not text
  ([The standard library](guide/09-the-standard-library.md)).
- JSON (`Data.Json`), with `deriving (ToJson, FromJson)`, decoders by hand and errors that say
  where in the document ([JSON](guide/09-the-standard-library.md#json)), and CSV (`Data.Csv`),
  a row at a time for large files ([CSV](guide/09-the-standard-library.md#csv)).
- HTTP: a client (`Network.HTTP`), and a server over Go's `net/http` (`Network.HTTP.Server`),
  with the routes of Go 1.22, files, streams, compression, limits by default, handlers that are functions and
  stop when who asked goes away, and tests without a network
  ([HTTP servers](guide/17-http-servers.md)); and calls with types between a server and its
  clients, a record of them that both import, with who may make each
  ([Calls with types](guide/17-http-servers.md#calls-with-types)), and `hago diff --calls` to say
  which stop working for a page left open.
- From Go's runtime: symbols compared by pointer (`Data.Symbol`), functions that remember their
  results only while they are in use (`Data.Memo`), and profiles of the processor's time, which
  `hago run` also builds for ([Profiles](guide/16-performance.md#profiles)).
- A standard library of about sixty modules: mtl's monads, containers' maps, sets and
  sequences, parser combinators, a pretty printer, regular expressions, time, hashes, HTTP,
  QuickCheck, random numbers and more ([The standard library](guide/09-the-standard-library.md),
  and [the reference](library/README.md)).
- An installer for Linux, macOS and Windows, which needs neither GHC nor Go
  ([Using it](guide/02-using-it.md)).
- Tools: `hago build`, `run`, `check`, `test`, `repl`, `fmt`, `doc` and `diff`, and `lsp`, for
  editors, with a VS Code extension ([Using it](guide/02-using-it.md#editors)). `hago test` finds a project's QuickCheck
  properties by their type and runs them, and `Test.Model` goes through every state of a model
  ([Models](guide/02-using-it.md#models)). `hago bench` says the time and the memory of a function
  ([Measuring a function](guide/16-performance.md#measuring-a-function)). Errors quote the line, mark the place and say what to
  do; a hole says what fits there; a warning says where an orphan instance is. Every line of the
  Go says which line of the source it comes
  from, so failures, traces and profiles point at the `.hgo` files.
- Strict code at concrete types runs as the Go one would write by hand, and most of the
  programs measured against GHC with `-O2` take the same time or less
  ([Performance](guide/16-performance.md)).

## What is next

Nothing is decided. [The comparison](compare.md) says what is missing beside Haskell and Go, and
what each would take.

## Limits of what there is

- **Recursion that is not a tail call uses Go's stack,** which ends at 1 GB, and so does a
  monad written as a function, a frame per `>>=`
  ([Loops and the stack](guide/06-laziness-loops-and-the-stack.md#loops-and-the-stack)).
- **A class with several parameters needs one functional dependency,** from one of them to all
  the others, which chooses the instance ([Type classes](guide/03-type-classes.md)).
- **Some local definitions stay monomorphic:** values (as with Haskell's monomorphism
  restriction, so they are computed once; `f = \case ...` is a function, unless it has
  constraints), and functions without a signature that have
  constraints on the types of the function around them: with a signature they are as general as
  it says, unless one constraint is on a type of each (`MonadState a m`, with the `a` around).
  And a local function calls itself at one type, even with a signature: one that takes a `b` and
  calls itself with a `Char` is refused, which at the top level it is not.
- **A polymorphic value used inside a generic function is recomputed there,** at that
  function's type variable. At concrete types it is computed once.
- **`Lazy` is a real type,** and laziness only reaches where the types carry it:
  `foldr const 0 [1 ..]` never ends
  ([`Lazy` is a real type](guide/06-laziness-loops-and-the-stack.md#lazy-is-a-real-type)).
- **The Go output is one file:** a package is compiled from its source with each program that
  uses it, since specialisation needs the whole program, so only the type checking of each
  module is kept between compilations.

## Left out on purpose

- **Running existing Haskell code unchanged.** Hago is strict; laziness is opt-in (`Lazy`
  fields and parameters). Porting is meant to be mechanical instead: a change in one place,
  which the compiler leads you to ([Design principles](guide/01-the-idea.md#design-principles)).
- **`String` as `[Char]`.** `String` is Go's `string`; `pack` and `unpack` convert.
- **Polymorphic recursion.** It cannot be specialised, and is rejected with a constraint or
  without one; allowing it would bring back run-time dictionaries.
- **GADTs that refine types** (decided 2026-12-08). They change type inference for everyone
  and bring Haskell's hardest errors, for what is mostly typed interpreters; tagless final
  gives the same guarantee
  ([Typed languages](guide/04-existentials-gadts-and-rank-2-types.md#typed-languages-without-gadts-that-refine-types)).
- **Rank-2 types** (decided 2026-12-10). Either way of compiling them costs every generic
  function or boxes values; methods with type variables of their own, and the result as a
  parameter, do what they are mostly for
  ([No rank-2 types](guide/04-existentials-gadts-and-rank-2-types.md#no-rank-2-types)).
- **Template Haskell and quasi-quotes** (decided 2026-12-08). `deriving`, and code written once
  and checked in ([No Template Haskell](guide/10-newtypes-synonyms-and-deriving.md#no-template-haskell)).
- **Record fields as functions.** `p.name` and `(.name)` instead
  ([Records and lenses](guide/07-records-and-lenses.md)); and so no `{..}`, whose fields would
  be variables.
- **Partial Prelude functions** (`head`, `tail`, `fromJust`, ...), **Haskell's old class
  hierarchy**, and **`Enum Double`**, since floating-point ranges cannot be exact: map over a
  range of `Int` ([A hierarchy without Haskell's mistakes](guide/05-the-class-hierarchy.md)).
- **Exceptions with types, and from other threads.** A failure is a bug and has a message; an
  error with a type is a value. Go cannot stop a goroutine from outside, so there is no
  `killThread`, and no `mask`: a thread is told to stop, and does where it waits
  ([Cancellation](guide/14-concurrency.md#cancellation)).
- **Anonymous records** (decided 2026-12-16). They need types compared by their shape, which
  touches inference, errors, classes and the Go; functions over every record with a field are
  there ([Records and lenses](guide/07-records-and-lenses.md)).
- **Type families** (decided 2026-12-16). Functional dependencies say what they are mostly used
  for, and two ways of saying it, with errors among Haskell's hardest, are too many.
- **Literate Haskell** (decided 2026-12-16). A Markdown file whose code is checked, as the
  book's chapters are, is already a program inside its explanation.
- **A `hago build --target`** (decided 2026-12-16). `GOOS` and `GOARCH` do it, given
  to `hago build` as to `go build`.
- **What of Haskell 2010 Hago leaves out** (decided 2026-12-05, after the audit): irrefutable
  patterns `~p` (laziness is `Lazy`); `default (...)` declarations (the defaults are `Int` and
  `Double`); datatype contexts (deprecated in Haskell too); modules that import each other (Go
  refuses cycles of packages too); a backquoted constructor in a `data` declaration;
  `RealFloat`'s decomposition (`decodeFloat`, `significand`, `scaleFloat` ...); `ReadS`,
  `reads`, `lex` and `readParen` (`Read` gives a `Maybe`); `liftM3`–`liftM5`,
  `mapAndUnzipM`; the `generic*` list functions, `zip5`–`zip7` and `unzip4`–`unzip7`;
  `showLitChar` and its kin; `Enum Rational`, `approxRational` and a `Ratio a` of any `a`
  (`Rational` is Go's `*big.Rat`); `floatToDigits`, `lexDigits`, `fromRat`; a `getEnv` that
  fails (`lookupEnv` instead); `fromInteger` at `Integer` (it takes an `Int`).
- **`Integer` as a hash table's key** (decided 2026-12-05). A `*big.Int` is compared by
  identity, so the table would key it by its bytes, allocating at each operation and
  rebuilding each number in `toList`. An `Int` key, or a `Data.Map Integer`, which compares
  without allocating.
- **From PureScript and Elm, not taken:** a finer class hierarchy (`Apply`, `Bind`), instance
  chains (they bring back an order between instances), `ado` (`Concurrently` covers what
  matters), an asynchronous effect monad (goroutines make blocking code ordinary code), and
  dropping type classes ([Elm and PureScript](compare.md#elm-and-purescript-what-to-take)).
