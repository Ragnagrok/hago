# Hago, Haskell and Go

What each of four has: Haskell 98, Haskell 2010, Hago and Go. Why Haskell 2010 changed what it
changed, what each thing means in a strict language compiled to Go, which parts of Go can help
Hago, and what to take from Elm and PureScript, Hago's closest relatives.

Hago as of 2026-12-27; Go 1.27.4; GHC 9.12, the one Hago is tested against. The Hago columns
were checked by compiling test programs. What Hago has, what is next and what it leaves out on
purpose is on the [status](status.md) page.

## Summary

- **Hago is Haskell in its syntax, not its semantics.** It began with Haskell 98 and went on to
  all that came after it, asking of each thing whether it belongs in a strict language compiled
  to Go: what was taken, changed or left out, and why, is on this page. It follows the 2010
  Report's grammar and layout algorithm, but evaluates like Go: everything is strict except `Lazy a`
  fields and parameters. That makes parts of the Report irrelevant (`seq`, `$!`, `!` fields)
  and changes the meaning of others, such as `newtype`.
- **Of the ten changes of 2010 it has nine.** Hierarchical modules, pattern guards, no n+k,
  `if`/`then`/`else` in `do`, fixity resolved after parsing, `-->` as an operator, relaxed
  dependency analysis, empty `data` declarations, and the `LANGUAGE` pragma, which refuses
  what Hago does not have. The tenth, the FFI, is its own: Go, not C.
- **It goes beyond 2010 where GHC already has.** Functor ⇒ Applicative ⇒ Monad, Semigroup ⇒
  Monoid, Foldable and Traversable, MonadFail, multi-parameter classes with a functional
  dependency, records read with a dot, `deriving Functor`, concurrency, ST, IORef. Almost none
  of that is in a Report.
- **The small things of Haskell 98 are there:** every literal and escape, `Float`, `Real`,
  `RealFrac` and `RealFloat`, `Numeric`, `ShowS`, Go-style exceptions and a typed `IOError`,
  `Data.Array`, `Data.Ix`, `Data.Complex` and files through a `Handle`. What is still out,
  such as `~p` or `default`, is out on purpose.
- **Every lens, without rank 2.** `Control.Lens` has every optic of `lens` by name, without
  its operators: lenses, traversals, prisms, isos, folds, indexed optics, `zoom` and `magnify`.
  `#name` is the lens of a field. They are of rank 1, as van Laarhoven's are, and cost what
  writing the update by hand does.
- **Go 1.27 does not give Hago classes.** It has generic methods now, but an interface cannot
  have them, so `Functor` or `Monad` still cannot be written in Go. Hago's specialisation is
  still the way. Nor does Go have tail calls (checked on 1.27.4).
- **What Go does give is a runtime.** The Green Tea collector (the default since 1.26) and
  cheaper small allocations (1.27) aim right at Hago's weak spot. There are also `weak`,
  `unique`, `AddCleanup`, `json/v2`, `embed`, WebAssembly and `//line`.

## The four, side by side

One row per feature. H98 and H2010 are the Reports, not GHC. Go is the language and its
standard library in 1.27. The last column says what the difference means for Hago. **yes**: it
has it; **partly**: in part, or differently; **no**: it does not; **n/a**: it does not apply.

| Feature | Haskell 98 | Haskell 2010 | Hago | Go 1.27 | For Hago |
| --- | --- | --- | --- | --- | --- |
| **Evaluation and memory** | | | | | |
| Evaluation | Lazy (non-strict) | The same | **partly**: strict; lazy only in `Lazy a` fields and parameters, with thunks the compiler inserts | Strict | The central decision. It makes memory easy to reason about, and calling Go easy. |
| Forcing evaluation | `seq`, `$!`, `!t` fields | The same | **n/a**: not needed, but `seq` and `$!` are accepted; the opposite is `Lazy` | **n/a** | `f !x = x` is accepted as a bang pattern, with GHC 9's rule, and changes nothing. |
| Tail calls | Implicit in the semantics | The same | **partly**: self tail calls become `for`, also on the right of `&&` and `\|\|` or at the end of a `do` in `Maybe`; functions that call each other; IO and `Identity` trampolined; `tailRecM` | **no**: none (checked: it dies at 1 GB of stack) | A monad of one's own written as a function still uses a Go frame per `>>=`. |
| Garbage collection | Not specified | The same | Go's | Concurrent, not generational, not moving; Green Tea since 1.26 | GHC wins at allocating much and briefly (bump pointer and generations). See [Go for Hago](#go-for-hago). |
| **Types** | | | | | |
| Inference | Hindley–Milner by dependency groups | The same, with relaxed dependency analysis | **yes**: HM, elaborated into a typed core; dependency analysis of unsigned bindings | **partly**: inference of generic arguments, not of function types | |
| Monomorphism restriction | Yes, with `default` | The same | **yes**: without a `default` declaration; the default is `Int`, or `Double` | **n/a** | H98 defaults to `Integer`; Hago to `Int`, as Go does. |
| Higher-kinded types (`f a`) | Yes, with inferred kinds | The same | **yes**: specialised, a copy per constructor used | **no**: there is no `F[_]` | The reason Hago specialises instead of passing dictionaries. |
| Unconstrained generics | Parametric polymorphism | The same | **yes**: they become Go generics | **yes**: since 1.18; generic methods in 1.27, but not in interfaces | |
| Local signatures | As general as they say; an inner `a` is never the outer one | The same | **more**: as in 2010, and a variable may also be the one of that name in the signature around, without `forall`; a signature that starts with `forall` makes new ones | **n/a** | |
| Rank-N, existentials, GADTs | No | No | **partly**: existentials, with GADT syntax and without dictionaries; GADTs that refine types and rank-N, no, by decision. `runST` has a rule of its own | **no**: interfaces and `any` approximate existentials | Instead of GADTs, tagless final; instead of rank-N, methods with type variables of their own and the result as a parameter. See [What was left out](#what-was-left-out-of-2010-and-is-in-ghc2021-or-ghc2024). |
| Type synonyms | `type` without `forall` | The same | **more**: also with `forall` and a context (`type Lens s t a b = forall f. Functor f => …`), only as a signature's whole type or what its arrows give | Aliases, `type A = B` | For lenses. The variable and the context go to the signature, so it is still rank 1. |
| Sum types and pattern matching | Yes | Yes | **yes**: every match must cover every value | **no**: sealed interfaces and `switch` | Hago chooses the representation by shape: a struct by value, a struct with a tag, a pointer or an interface. |
| Tuples | Up to 15 required | The same | **yes**: up to 15 | **no**: only multiple results | |
| Integers | `Int` of at least 30 bits, overflow undefined; `Integer` | The same | **yes**: a 64-bit `Int` that wraps around; `Integer` is `*big.Int`; `Int8` … `Word64` | `int` wraps around; `math/big` | |
| Floating point | `Float` and `Double` | The same | **yes**: `Double` and `Float` (`float32`), with GHC's `show` | `float32`, `float64`, `complex128` | Hög stays with `Double`: Ebitengine uses `float64` almost everywhere. |
| Text | `String = [Char]` | The same | **differs**: `String` is Go's `string`; `pack` and `unpack` | Immutable UTF-8 `string`, sliced in O(1) | It is `Data.Text`, not `[Char]`. On purpose. |
| **Classes** | | | | | |
| Classes | One parameter, superclasses, default methods | The same | **yes**: compiled by specialisation, with no dictionaries at run time | **partly**: interfaces; F-bounded constraints since 1.26 | |
| Several parameters | No | No | **partly**: with exactly one functional dependency (as in mtl); a variable the chosen type does not fix is fixed by each use | **n/a** | More than 2010, less than GHC. `instance Field1 (a, c) (b, c) a b` is accepted: it is what lets `_1` change the type, as `lens`'s `s b -> t` does. |
| Methods with type variables of their own | Yes | The same | **yes**: in any class, with constraints; such a method is used at several types, as a value and behind an existential | **no**: interfaces have no generic methods | |
| Instance heads | `T a b` with distinct variables | The same | **yes**: H98's rule; also partial applications such as `Either e`; and `FlexibleInstances` (`instance C (T Int)`), without overlap | **n/a** | |
| The Prelude's hierarchy | `Monad` without `Applicative`; `Num` requires `Eq` and `Show` | The same (the Prelude did not change) | **yes**: Functor ⇒ Applicative ⇒ Monad, Semigroup ⇒ Monoid, Foldable, Traversable, MonadFail, Alternative, MonadRec | **n/a** | What GHC changed in `base` between 2015 and 2018, never in a Report. |
| Numeric tower | Num, Real, Integral, Fractional, Floating, RealFrac, RealFloat | The same | **yes**: `Num` is a ring; `Real` has `toDouble` instead of `toRational`; `RealFrac` and `RealFloat`; `floor` and the rest with Haskell's types | **n/a** | `abs` and `signum` out of `Num`, on purpose. |
| `deriving` | Eq, Ord, Enum, Bounded, Show, Read (and Ix) | The same | **yes**: all of those, and Functor, Foldable, Traversable, ToJson and FromJson; `StandaloneDeriving`; `deriving newtype` and `via` for any other class | **no**: only `go generate` | |
| Show and Read | `showsPrec` with `ShowS`; a partial `read` | The same | **differs**: `showsPrec` gives a `String` (there are `ShowS` and `shows`); `read` gives a `Maybe`; Haskell's escapes, but what can be printed stays as it is (`"ñandú"`) | `fmt`, `strconv` | |
| **Syntax and declarations** | | | | | |
| Layout | Algorithm L with `parse-error(t)` | The same | **partly**: `parse-error(t)` approximated by the tokens that cannot continue a block | Automatic braces and `;` | |
| Literals | Decimal, `0x`, `0o`; ASCII escapes; string gaps | The same | **more**: all of 2010's, and GHC 9.12's `0b`, `_`, hexadecimal floats (`0x1.8p3`) and `"""` strings | `0x`, `0o`, `0b`, `_`, hexadecimal floats | |
| Negation | Precedence 6; `a * -b` is an error | The same | **more**: `a * - b` is `a * (-b)` | An ordinary unary operator | What Haskell' proposals #135 and #138 asked for, never adopted. |
| Patterns | Constructor, literal, `@`, `~p`, n+k, records | Without n+k | **partly**: no irrefutable `~p` and no n+k; matches must cover every value | **no** | In a strict language `~p` would mean suspending the match. |
| Guards | One boolean expression | Pattern guards, with `<-` and `let` | **yes**: as in 2010 | **n/a** | |
| Empty `data` | No | Yes | **yes**: with `case v of {}` and `deriving` | `struct{}` | |
| Contexts on `data` | Yes | Yes | **no** | **n/a** | Rightly: GHC deprecated them and GHC2021 left them out. |
| `newtype` | Yes: an isomorphism at no cost, an irrefutable match | The same | **yes**: erased to the type it wraps after specialisation, and so is a `data` of one strict field | Defined types (`type M float64`) | See [Does Hago need newtype?](#does-hago-need-newtype) |
| Records | Fields are global functions; updates; partial fields | The same | **more**: `p.name`, `(.name)`, nested updates, puns, repeated names, total fields, and functions over every record with a field: `{ name :: String } r =>` | Structs with `.` | `OverloadedRecordDot`, `NoFieldSelectors` and `DuplicateRecordFields` together. |
| Comprehensions and ranges | Yes | Yes | **yes**: fused into loops when folded where they are made; no `Enum Double` | `range` over integers and iterators | |
| `LANGUAGE` pragma | Does not exist | Must fail on extensions it does not know | **yes**: accepts those Hago has and refuses the rest with a message | `//go:build`, directives | As §12.3 asks. |
| **Modules and compilation** | | | | | |
| Module names | One identifier | Hierarchical, `A.B`; no mapping to files | **yes**: `A/B.hgo`, next to the main file, `-i`, `HAGO_PATH`, the library, and the packages the `go.mod` requires | Packages by directory, modules with `go.mod` | |
| Mutually recursive modules | Allowed in principle | The same | **no**: "import cycle" | **no**: forbidden | GHC allows them only with `.hs-boot` files. |
| Separate compilation | Up to the implementation | The same | **partly**: type checking cached per module; Go for the whole program | Per package, with a cache | The limit that matters for large programs. |
| Literate Haskell | `.lhs` | The same | **no, decided** (2026-12-16) | **n/a** | A Markdown file whose code is checked, as the book's chapters are, is already a program inside its explanation. |
| **Effects, errors and concurrency** | | | | | |
| IO | An abstract monad; a lazy `getContents` | The same | **yes**: trampolined; `readFile` gives an `Either IOError`, with the error's kind; `getContents` reads everything | Direct | |
| Exceptions | `catch` and `ioError` over `IOError` | The same, and `System.IO.Error` | **Go's way**: expected errors are values; a bug is a panic with a message that says where it happened; `bracket`, `finally`, `try`; `exitWith` cleans up | `panic`/`recover`, `error` values, `errors.AsType` (1.26) | No hierarchy of exceptions and no asynchronous exceptions, on purpose: a thread that is cancelled stops where it waits. |
| Concurrency | No | No ("implementation-defined") | **more**: `forkIO`, MVars, Go's channels and `select`, `async`, `Concurrently`, `parMap`; `race`, `withAsync`, `cancel` and `timeout` cancel through `context` | Goroutines, channels, `select`, `sync`, `context` | No `killThread`: Go does not stop goroutines from outside. A thread is told, and stops where it waits. |
| Mutable state | No (only an immutable `Array`) | No | **more**: `IORef`, `ST` with a pure `runST`, mutable vectors and hash tables | Everything is mutable | |
| FFI | No (a 2003 addendum) | `foreign import ccall`, `Foreign.*` | **its own**: `foreign import go`, `go type`, `sequential`, `embed`; `Either IOError` for a Go `error`; a failure in a callback reaches the Hago outside; `foreign export go`, which makes a Go package of a module, or a WebAssembly module | cgo | Simpler than C's: types cross without marshalling. |

## What Haskell 2010 brought, why, and what it means in Hago

The preface of the 2010 Report names only four changes (the FFI, hierarchical modules, pattern
guards and removing n+k). The full list has ten, from Simon Marlow's announcement of 24
November 2009. The committee chose small changes, already implemented in every compiler: "to
evolve the language in small, incremental steps, each revision integrating only a few
well-understood extensions", with one revision a year. That plan did not go on: there was no
Haskell 2011, and Haskell 2020 was dissolved without publishing anything.

The reasons quoted come from the pages of the Haskell' wiki (now on GitLab), where each
proposal has its pros and cons. The final deliberations were on a private list, so for some
decisions there is no public reason.

### Foreign Function Interface

ForeignFunctionInterface, #35.

**What and why.** `foreign import ccall "entity" f :: type` and `foreign export`, and the
`Foreign.*` modules (pointers, `Storable`, marshalling). `Data.Bits`, `Data.Int` and
`Data.Word` entered the standard this way.

> "Widely accepted and used addendum. Provides an essential facility." The 2003 addendum was
> already written in the Report's style.

Against: used inappropriately, it can break every semantic guarantee. Concurrency was left
"implementation-defined".

**In Hago: its own.** `foreign import go "strings.ToUpper"` does the same for Go, and better:
`Int`, `String` and `Bool` are Go's types, so there is no marshalling and no `Ptr`. `Foreign.*`
makes no sense. `foreign export go "Total" total :: Int -> String -> Double` gives a function to
Go, and makes of the module a package that a Go program imports, or a WebAssembly module
([A Go package written in Hago](guide/12-calling-go.md#a-go-package-written-in-hago)).

### Hierarchical module names

HierarchicalModules, #24.

**What and why.** Names can have dots: `Data.Bool`. Every compiler did it already, without a
flag. The Report does not say how a name maps to a file.

**In Hago: yes.** And it defines the mapping: `A.B` lives in `A/B.hgo`, looked for next to the
main file, in each `-i`, in `HAGO_PATH`, in the library and in the packages.

### Pattern guards

PatternGuards, #56.

**What and why.** Guards with several conditions: `| Just v <- lookup k m, v > 10 = …`, with
`let` too.

> "avoids awkward case constructs", "a relatively small and orthogonal extension".

Against: reusing `<-` (monadic notation) for a pure match is confusing, but `=` could not be
parsed (`f p | x = y = z`).

**In Hago: yes.** All of it. The expression a pattern is matched against is computed once, and
what only a later guard uses is computed after the guards before it fail.

### No n+k patterns

NoNPlusKPatterns, #130.

**What and why.**

> "A non-orthogonal feature. No other pattern has special notation like this." The `+` is not
> the Prelude's `+`, and it works on every `Integral` though it only makes sense for naturals.

It had stayed in 98 because books used it. The first reply to the announcement complained
that Hutton's book was no longer Haskell 2010.

**In Hago: yes,** it does not have them. There is no reason to bring them.

### Relaxed dependency analysis

RelaxedDependencyAnalysis, the `RelaxedPolyRec` pragma, #65.

**What and why.** A reference to a function with a type signature no longer creates a
dependency for inference. The groups are smaller and more programs type check (for example,
polymorphic recursion between two functions of which only one has a signature).

> "most Haskell implementations use a more liberal rule (proposed by Mark Jones)."

**In Hago: yes.** Inference groups only the bindings without a signature, local ones too.
Polymorphic recursion that keeps growing is rejected, with a constraint or without one,
because it cannot be specialised (Go does not accept it either).

### The LANGUAGE pragma

LanguagePragma, #128.

**What and why.** `{-# LANGUAGE X, Y #-}` at the start of the file. If the implementation does
not support something asked for, **compilation must fail**. It must accept `Haskell2010`.

> To document the extensions a file needs and turn them on locally, portably. GHC and Cabal
> already used it.

**In Hago: yes.** It accepts the extensions Hago has anyway (`BangPatterns`, `LambdaCase`,
`FlexibleInstances`, `OverloadedRecordDot`…) and refuses the others: "Hago does not have the
extension GADTs". When porting code from GHC, the error comes at the first line.

### Empty data declarations

EmptyDataDecls, #25.

**What and why.** `data Void`, without constructors. Its only value is ⊥. It serves phantom
types and external types. In the syntax, "basically just a matter of making the `= constrs`
part optional".

**In Hago: yes,** with `case v of {}` and `deriving`. It makes sense: for phantom type tags
(`data Meters; data Feet` in `Quantity u`) and for `Void` (`Either Void a` is an `a` that
cannot fail). In a strict language a value of `Void` cannot exist, which makes it more
useful, not less: `absurd :: Void -> a` is total. Go's opaque types are covered already by
`foreign import go type`.

### Fixity resolution outside the grammar

FixityResolution, #30.

**What and why.** The grammar of 98 encoded the ten precedences as families of nonterminals.
2010 uses a flat grammar and a separate algorithm (§10.6).

> "No known Haskell compiler actually parses this correctly." It forced the parser to know the
> fixities while parsing, "an unreasonable restriction".

**In Hago: yes.** It resolves after parsing, and gives an error when two operators of the same
precedence cannot be grouped, in GHC's words.

### if/then/else in do

DoAndIfThenElse, #23.

**What and why.** An optional `;` is allowed before `then` and `else`, so that they can line up
with the `if` inside a `do`.

> "I have lost count of how many times people (including very experienced programmers) have
> approached me wondering why … code like this fails to parse."

**In Hago: yes.** Tested.

### Line comments

LineCommentSyntax, #42.

**What and why.** `:` became a symbol, so `--:` is an operator and not a comment, as `-->`
already was. With 98's rule it was a comment, "which appears to be unintentional".

**In Hago: yes.** `-->` is defined and used as an operator (tested).

### The libraries

Every module got a hierarchical name (`List` → `Data.List`). `Directory`, `System`, `Time`,
`Locale`, `CPUTime` and `Random` were removed "as obsolete or superseded": there were hundreds
of better libraries on Hackage and the Report could not keep up with them. Marlow: "The
libraries section of the report was a good idea when there were no libraries at all, nowadays
it makes a lot less sense." `Data.List` gained `intercalate`, `subsequences`, `permutations`,
`foldl'`, `stripPrefix`; `Control.Monad` gained `forM`, `forever`, `replicateM`, `>=>`. The
Prelude did not change: it still has no `Applicative`.

Hago has nearly everything that stayed in 2010 (`Control.Monad`, `Data.List`, `Data.Char`,
`Data.Maybe`, `Data.Ratio`, `Data.Bits`, `Data.Int`, `Data.Word`, `System.Environment`,
`System.Exit`, `System.IO`), and `Data.Array`, `Data.Ix`, `Data.Complex` and `Numeric`. There
is no `System.IO.Error`, because IO errors are `IOError` values, and the `Foreign.*` modules
make no sense. And it has what 2010 removed, made again over Go: `Data.Time` (over `time`) and
`System.Random` (SplitMix, which splits), and `System.Directory` (over `os`).

A fact often remembered wrong: contexts on `data` (`data Eq a => Set a`) *are still* in 2010,
and `Data.Complex` uses them. Removing them was a later proposal ("NoDatatypeContexts") that
was never standardised; GHC deprecated them on its own.

## What was left out of 2010, and is in GHC2021 or GHC2024

Only complete and small proposals were eligible for 2010. The large ones were not rejected:
they were never written out. Multi-parameter classes got stuck on the dilemma "functional
dependencies or type families". Rank-N, existentials, GADTs and scoped type variables never had
a complete text. Removing the monomorphism restriction was not accepted. Afterwards, GHC
became the de facto standard: GHC2021 (GHC 9.2) and GHC2024 (GHC 9.10) are editions voted by
its committee. Simon Peyton Jones, in 2018: GHC "is a de facto standard, which reduces the
incentives to spend time on standardisation".

| Extension | In Haskell' | GHC20xx | Hago | Does it make sense in Hago? |
| --- | --- | --- | --- | --- |
| **The type system** | | | | |
| MultiParamTypeClasses and FunctionalDependencies | "The MPTC dilemma": FDs were "very, very tricky" | MPTC in 2021; FD not | **partly**: with one FD that chooses the instance | Solved for mtl. A class without an FD (`Convert a b`) would need to choose the instance by both types; with specialisation it costs nothing at run time. |
| TypeFamilies | "Promising but unproven" | Rejected in 2021 and in 2024 | **no, decided** (2026-12-16) | They could be specialised (they are resolved while compiling), but functional dependencies cover mtl, and two ways of saying the same, with errors among Haskell's hardest, are too many. |
| RankNTypes | "Too complicated for Joe Programmer" | 2021 | **no, decided** (2026-12-10): `runST` has a rule of its own | Compiling a polymorphic field, even without a constraint, would take a copy for each type it is used at, which spreads to every generic function on the way, or Go's `any`, which boxes the values. What is done with rank-N is nearly always done with methods with type variables of their own, or with the result as a parameter (`newtype Church r a`). Lenses do not need it: they are of rank 1, and each function takes them at the functor it uses (`Getting`, `ASetter`, `ALens`), as `lens` does. |
| ExistentialQuantification | "Tricky … without a common runtime representation" | 2021 | **yes**: `data Shape where Shape :: HasArea a => a -> Shape` | Done, and without the exception that was feared: the compiler sees the whole program, gathers the types each constructor is given, and makes a copy of the match for each. No dictionaries at run time. |
| GADTs | "Relatively new … complex interactions with type classes" | 2024 | **no, decided** (2026-12-08): the syntax is there, not the refinement | Refining types would bring Haskell's hardest errors (`could not deduce a ~ Int`) to whoever is starting, and it is mostly for typed interpreters. Tagless final instead: under 0.01 s, against 0.19 s for the GADT interpreter in GHC. |
| FlexibleInstances and FlexibleContexts | Termination of checking, context reduction | 2021 | **partly**: instances | Done for instances: `instance C (T Int)` is one more head to choose, and two that overlap are refused. `FlexibleContexts` (a constraint on `[a]`) is not. |
| ScopedTypeVariables, KindSignatures, TypeApplications | "Many different forms … hard to reason about" | 2021 | **partly**: scoped variables, with a `forall` or without, and type arguments | In a local signature, `a` can be the one of the signature around if the definition asks for it, and a new one if a `forall` at its start names it. `read @Int` takes the variables in GHC's order, for names with a signature and constructors, not in patterns; a name without a signature takes none, in GHC too. A pattern may have a signature, `\(n :: Int) -> n`. Kind signatures are not there. |
| TemplateHaskell, QuasiQuotes | — | Neither | **no, decided** (2026-12-08) | Running code while compiling would make the compiler much larger. `deriving` and records read with a dot cover what is used most; the rest is written once, as with `go generate`. |
| ConstraintKinds, PolyKinds, DataKinds | — | 2021 / 2024 | **no** | Programming at the type level. Far from Hago's focus. |
| **Deriving and newtypes** | | | | |
| DeriveFunctor, DeriveFoldable, DeriveTraversable | — | 2021 | **yes** | There. |
| StandaloneDeriving | — | 2021 | **yes** | Also for a type of another module that exports its constructors, and for one type only (`Show (Pair Int)`). |
| GeneralizedNewtypeDeriving, DerivingVia | "Needs a specification that does not reference the same representation" | GND in 2021; strategies in 2024 | **yes**: `deriving newtype`, `deriving ... via`, `deriving stock`, and their standalone forms | It does not depend on the representation: the compiler makes the instance that wraps and unwraps, and it is erased. For a `data` of one field too. Plain `deriving (Num)` is an error that suggests it. Not inside a type constructor a method leaves open (`traverse`), as in GHC. See [newtype](#does-hago-need-newtype). |
| **Syntax** | | | | |
| BangPatterns | "Probably in" in 2007; never completed | 2021 | **accepted** | Hago is strict, so `f !x` changes nothing, but it is accepted so that GHC's code compiles. The opposite, a lazy pattern `~p`, is not there. |
| LambdaCase (with `\cases`), MultiWayIf, TupleSections, EmptyCase | Asked for, never completed | TupleSections and EmptyCase in 2021, LambdaCase in 2024 | **yes** | With `BlockArguments` and `import M qualified as N`. A multiway `if` must cover every case, as any guards must. |
| OrPatterns | — | Neither: new in GHC 9.12 | **yes** | `Sat; Sun -> True`, as in GHC: they bind no variables. What a branch matches is said, instead of left to a `_` that would also take a constructor added later. |
| NamedFieldPuns, RecordWildCards | Record reforms never closed | Puns in 2021 | **partly**: puns, not `{..}` | `{..}` clashes with fields that are not functions; puns are enough. |
| BinaryLiterals, NumericUnderscores, HexFloatLiterals | — | 2021 | **yes** | With H98's `0x` and `0o`. A literal goes through a `Double`, so a hexadecimal one is exact at `Rational` up to its 53 bits. |
| OverloadedStrings | — | Rejected in 2021 | **n/a** | `String` is efficient text already. It would also save an `encodeUtf8` before each literal of a `ByteString`. |
| NondecreasingIndentation, QualifiedOperators | On the list of July 2009; removed without a public reason | NDI only in the Haskell98 edition | — | Not worth it. |
| **Libraries (changes to `base`, never to a Report)** | | | | |
| Applicative ⇒ Monad, MonadFail, Semigroup ⇒ Monoid, Foldable and Traversable in the Prelude | Proposals #146–#154, of the Core Libraries Committee | In `base` from 2015 to 2018 | **yes**: from the start | Without the inheritance of `return`, `mappend` and `fail` in `Monad`. |

## Does Hago need newtype?

In a strict language, `newtype` adds almost nothing that a compiler cannot get by looking at a
`data`. Haskell has it for three reasons:

| The reason in Haskell | Why it matters there | In Hago |
| --- | --- | --- |
| 1. Semantics | With lazy evaluation, `data T = T a` adds one more ⊥: `T ⊥` is not `⊥`, and matching on `T x` forces the value. A `newtype` is an exact isomorphism and its match is irrefutable (§4.2.3). | **Gone**: a field that is not `Lazy` is always evaluated, so building `T ⊥` already diverges. No program tells `data T = T a` from `newtype T = T a`. |
| 2. Guaranteed zero cost | GHC cannot erase the constructor of a `data` without changing the semantics, so the promise has to come from the programmer. | **Yes, for both**: after specialisation both are replaced by the type they wrap. `newtype Meters = Meters Double` and `data Meters = Meters Double` are both a `float64` in the Go, and take the same time (0.02 s for fifty million additions). |
| 3. The same representation | `coerce` (with roles), `GeneralizedNewtypeDeriving` and `DerivingVia` depend on the representation being identical. | **Not needed**: `deriving newtype` and `via` make the instance that wraps and unwraps, which is erased, for `data` too. Hago has no `coerce` and no roles. |

So Hago erases every `data` of one constructor with one strict field that does not contain
itself, as it does a `newtype`: a `[Meters]` is a list of `float64` either way, and both may
wrap a function that values defined in terms of each other share. `newtype` stays as a synonym
of a `data` of that shape: it costs nothing, and code ported from Haskell needs no change.
`deriving newtype` and `via` are defined on that shape, not on the keyword.
Removing the keyword would save little (the parser and one branch of the erasure) and make
every port touch every `newtype`.

Where a `data` is still not the same:

- **A lazy field.** `data T = T (Lazy a)` holds a thunk. It could be erased to `Lazy a`, not to
  `a`. A `newtype` cannot have a lazy field, so it has no equivalent.
- **Types that contain themselves.** `Fix f = Fix (f (Fix f))` needs a named Go type in both
  cases, and neither is erased.
- **Haskell code that depends on the irrefutable match** on ⊥ (`case undefined of N _ -> 1`).
  In Hago that code makes no sense anyway.

See [Newtypes are free](guide/10-newtypes-synonyms-and-deriving.md#newtypes-are-free-and-so-is-data-with-one-field)
in the guide.

## What it lacks from Haskell 98

Each row was tested by compiling a small program with `hago`. The last column separates what is
worth bringing from what Hago leaves out on purpose.

| Feature of H98 | In Hago | Sense |
| --- | --- | --- |
| **Lexis and syntax** | | |
| `0xFF`, `0o17` literals | **yes**: with `0b` and `_` | |
| Escapes `'\SOH'`, `'\DEL'`, `'\^A'`, `'\o101'` | **yes**: every one of the Report's, in `show` and `read` too | |
| String gaps `"abc\   \def"` | **yes**: and GHC 9.12's `"""` strings | |
| Irrefutable patterns `~p` | **no**: a syntax error, with a message | Out on purpose: laziness is `Lazy`. |
| A `default (…)` declaration | **no**: a syntax error, with a message | Not needed: the fixed defaults, `Int` and `Double`, are enough. |
| `seq`, `$!` | **yes** | There so that ported code compiles; in a strict language they change nothing. |
| Mutually recursive modules | **no**: "import cycle" | No: compiling each module separately rules it out, as in Go. |
| Literate Haskell (`.lhs`) | **no, decided** (2026-12-16) | Markdown with checked blocks instead. |
| **Types and classes** | | |
| `Float` | **yes**: `float32`, with GHC's `show` | |
| `Real`, `RealFrac`, `RealFloat`, `realToFrac` | **yes**: `Real` with `toDouble`; `floor x :: Integer` type checks | |
| `ShowS`, `shows`, `showString` | **yes**: `ShowS`, `shows`, `showString`, `showParen`; `showsPrec` still gives a `String` | |
| `MonadPlus`, `mapAccumL` and `mapAccumR` | **yes** | In the library. |
| **IO and libraries** | | |
| `catch`, `ioError`, `userError`, `bracket` | **Go's way**: `bracket`, `finally`, `onException`, `try` with the message; `IOError`, with its kind, as a value | No hierarchy of exceptions: see [Failures and cleanup](guide/13-failures-and-cleanup.md). |
| `openFile`, `hClose`, `Handle`, `getChar`, `readLn` | **yes**: also `withFile`; no `ReadWriteMode` | Opening gives the error as a value, and `withFile` closes the file whatever happens. |
| `Data.Array`, `Data.Ix` | **yes**: with `deriving Ix` | A list's elements are computed as it is made, so a table that reads itself is written differently than in Haskell (`genArray`). |
| `Data.Complex` | **yes** | With Haskell's formulas. |
| `Numeric` (`showHex`, `showFFloat`, `readHex`) | **yes**: the same as GHC, digit for digit | |
| `Directory`, `CPUTime` (removed in 2010) | **partly**: `System.Directory`, over `os` | The errors are values. No `CPUTime`. |

What Hago leaves out on purpose and is not worth bringing: `String = [Char]`, fields as
functions, the Prelude's partial functions (`head`, `fromJust`), `Enum Double`, `Num` with `Eq`
and `Show` as superclasses, and polymorphic recursion.

## Go for Hago

What Go added from 1.18 to 1.27, ordered by what it can do for Hago. The versions come from the
release notes and from `$GOROOT/api`; the newest was tested with a program on 1.27.4.

### The language

| Feature | Version | For Hago |
| --- | --- | --- |
| Generics | 1.18 | Used for everything polymorphic without a constraint. They are implemented with *GC-shape stenciling*: every pointer shares one instance and pays for a dictionary. That is why specialising Hago itself still pays. |
| Much stronger inference | 1.21; 1.27 | A generic function can be passed where a concrete function type is expected. Fewer explicit type arguments in the generated Go. |
| `min`, `max`, `clear` | 1.21 | `min` and `max` for `Ord` on basic types without a helper function. |
| A loop variable per iteration; `range` over integers | 1.22 | Closures inside fused loops capture correctly. Simpler loops for ranges. |
| Range-over-func iterators, `iter.Seq` | 1.23 | The ground of `Data.Iter`. `iter.Pull` (over the runtime's coroutines, not goroutines) can make a `zip` of two iterators without channels. |
| Generic aliases `type P[A] = …` | 1.24 | A Hago `type` with parameters could become a Go alias instead of being expanded. It only matters for the generated Go to be readable. |
| `new(expr)` | 1.26 | A pointer to a value in an expression: shorter cells and references in the generated Go. |
| F-bounded constraints `[A Adder[A]]` | 1.26 | The closest thing to a one-parameter class whose method mentions the type (`Ord a`, `Monoid a`). It changes nothing while Hago specialises. |
| Generic methods | 1.27 | Interfaces cannot have generic methods, and a generic method does not implement an interface's. So `Functor` and `Monad` still cannot be interfaces: there is no `F[_]`. |
| Tail calls | **no** | Checked on 1.27.4: a tail-recursive loop of 10⁸ dies at 1 GB of stack, and that error cannot be recovered. Hago's trampolines and `for` loops are still needed. |

### Runtime and memory

| Feature | Version | What it does for Hago |
| --- | --- | --- |
| The Green Tea collector | An experiment in 1.25, the default in 1.26 | It marks small objects by page; 10–40% less GC cost. Hago's thunks, list cells and closures are that case. Hago also runs with `GOGC=200` by default and builds a `Data.Map` in place when nothing else sees it: a million inserts and deletes went from allocating 1.4 GB to 22 MB. |
| Allocation specialised by size | 1.27 (default) | Allocations under 80 bytes up to 30% cheaper. The same weak spot. |
| `weak.Pointer` | 1.24 | **Done** as `Data.Memo`: `memoWeak`, a function that remembers its results while something holds them. A `System.Mem.Weak` like GHC's has nothing to point at: many Hago values have no identity of their own. |
| `runtime.AddCleanup` | 1.24 | Replaces `SetFinalizer`: several per object, without resurrecting the object, without trouble with cycles. To close a `Handle` or a connection when the value is no longer reachable (as `ForeignPtr` does), as a safety net: `bracket` is still the right way. |
| `unique.Make` | 1.23 | **Done** as `Data.Symbol`: strings with one copy each, compared and hashed by pointer, for the identifiers of an interpreter or a compiler written in Hago. |
| `maphash.Comparable`; `maphash.Hasher[T]` | 1.24; 1.27 | A hash of any comparable value, and a standard `Hash`/`Equal` contract. Not used: `Data.Hashable` is a class of Hago's own, whose hashes are the same in every run, so a `Data.HashMap` gives its keys in the same order. |
| Swiss-table maps | 1.24 | `Data.HashTable` is a Go map: faster without touching anything. |
| `sync.OnceValue` | 1.21 | A concurrent thunk ready made, which repeats the panic on every call. Hago has its own (a lock and an atomic load); it is useful for comparison. |
| PGO with `default.pgo` | Stable in 1.21 | **Done**: `withCPUProfile` (`Debug.Profile`) writes one, and `hago run` builds with the one next to the program. Up to 35% less time, or none, by the program. |
| `GOGC`, `GOMEMLIMIT` | 1.19 | The equivalent of GHC's `+RTS` options. A batch program can run with `GOGC=off` and a memory limit. |
| A profile of blocked goroutines | Stable in 1.27 | Finds goroutines waiting on an MVar or a channel nothing else can reach, as GHC's `BlockedIndefinitelyOnMVar`, but as a profile. |
| `GOMAXPROCS` from the container | 1.25 | `parMap` uses the processors the container really gives. |
| Arenas | **on hold** | A proposal frozen indefinitely (#51317). Not to be used. |
| SIMD (`simd/archsimd`, `simd`) | Experiments in 1.26, 1.27 | Later, for numeric `Vector`s. Not stable. |

### Concurrency and errors

| Feature | Version | For Hago |
| --- | --- | --- |
| `context` with causes | 1.20–1.21 | **Done**: cooperative cancellation. There is no `killThread`, but `race`, `timeout`, `withAsync` and `cancel` tell a thread through a context, and it stops where it waits (`threadDelay`, MVars, channels, HTTP, `readProcess`), with its cleanups. `Control.Concurrent.Context` gives it to Go functions, and takes one from them. |
| `sync.WaitGroup.Go` | 1.25 | Structured fork and join for `mapConcurrently`. |
| `testing/synctest` | Stable in 1.25; `Sleep` in 1.27 | Deterministic tests with a virtual clock. Not for `check.sh`, whose examples wait 0.2 s in all. For a program's own tests, `hago test` could run one in a bubble, where `threadDelay` and `after` take no time; a bubble takes no network or files, and a thread left waiting for ever fails the test. |
| `panic`/`recover`; `errors.AsType` | 1.21 (`panic(nil)` defined); 1.26 | **Done**: `Control.Exception` is built on them, Go's way: `bracket` and `finally` with `defer`, and `try` with `recover`, without types of exceptions. |
| STM | **none** | It would have to be written in the runtime. MVars and channels cover nearly everything. |

### Tools

| Feature | Version | For Hago |
| --- | --- | --- |
| `//line file:line` directives | Always; relative paths in 1.27 | **Done**: every line of the Go says which definition it comes from, and each statement of a `do` its line. A failure says `at shop.hgo:12` (an `error`, with the column), and a `pprof` profile points at the `.hgo`. |
| `//go:embed` | 1.16 | **Done**: `foreign import go embed "logo.png" logo :: ByteString`, or a `String`, or a list of paths and contents for a directory or a pattern, with Go's rules on which files. The contents go in the generated Go, so it stays one file. |
| WebAssembly: `js/wasm`, `wasip1`, `go:wasmexport` | 1.11; 1.21; 1.24 | **Done** for programs: web pages with Vef, in Elm's style, and Hög's games, and with TinyGo, a fifth of the size ([In a browser](guide/12-calling-go.md#in-a-browser)). And for a module that exports functions, with `foreign export go` and `GOOS=wasip1` ([A WebAssembly module](guide/12-calling-go.md#a-webassembly-module)). |
| 47 platforms with `GOOS`/`GOARCH` | — | Cross compiling as it is: the variables, given to `hago build`, or to `go build` on the Go it writes. A `--target` of `hago build` would add nothing (decided 2026-12-16). |
| `go fix` with modernisers | 1.26 | Run on the generated Go, it points out old constructions (a lint of the generator). |
| `tool` and `toolchain` directives in `go.mod` | 1.24; 1.21 | A Hago project with a `go.mod` could fix the version of Go and bring `hago` as a tool. |
| `c-shared`, `c-archive` | — | A Hago library usable from C: a Go program that imports the package of a `foreign export go` can have cgo's `//export` today. |

## Libraries: from Haskell to Go

For each area, Haskell's library, what Go has in its standard library, what Hago has, and what
is worth doing. Go has no ordered maps and no persistent structures: Hago still has to bring
those.

| Area | Haskell | Go's standard library | Hago | Opportunity |
| --- | --- | --- | --- | --- |
| Ordered maps | `Data.Map`, `Data.Set` | **none** | **yes**: balanced trees of its own | Still its own. |
| Hash maps | `Data.HashMap` (unordered-containers) | `map`, `maps`, `maphash` | **yes**: `Data.HashMap.Strict`, persistent (a CHAMP trie), and `Data.HashTable`, a Go map, in IO and ST | — |
| Sequences | `Data.Sequence`, `vector` | slices, `slices` (they mutate) | **yes**: `Data.Sequence`, `Data.Vector` | — |
| Priority queues | `pqueue`, `heaps` | `container/heap` (mutable, without generics) | **yes**: `Data.PQueue.Prio.Min`, a pairing heap | — |
| Text | `Data.Text` | `string`, `strings`, `unicode`; the iterators `Lines` and `SplitSeq` (1.24) | **yes**: `String` and `Data.String`; the iterators in `Data.Iter` | — |
| Bytes | `Data.ByteString` | `[]byte`, `bytes` | **yes**: `Data.ByteString`, over `[]byte` | — |
| Builders | `Text.Builder` | `strings.Builder` | **yes**: `Data.String.Builder` | — |
| Formatting | `Text.Printf`, `Numeric` | `fmt`, `strconv` | **yes**: `Numeric` | A typed `printf` would need variadic classes; `showFFloat` and the rest are enough. |
| Regular expressions | `regex-tdfa` | `regexp` (RE2) | **yes**: `Text.Regex` | The same semantics (no backreferences). |
| JSON | `aeson` | `encoding/json`; `json/v2` and `jsontext` stable in 1.27 | **yes**: `Data.Json`, with `deriving (ToJson, FromJson)` in one fixed form, without aeson's options, and the path in each error | Reading a document too large for memory, over `jsontext`. |
| CSV, XML, binary | `cassava`, `xml-conduit`, `binary` | `encoding/csv`, `xml`, `binary` | **partly**: CSV in `Data.Csv`, as rows of `String`s or by the columns' names; integers as bytes, in `Data.ByteString.Binary` | XML. |
| Compression and archives | `zlib`, `zip-archive`, `tar` | `compress/*`, `archive/*` | **no** | Over `ByteString`. |
| Numbers | `Integer`, `Rational`, `Data.Complex`, `Data.Bits` | `math/big` (`Int.Divide` in 1.27), `complex128`, `math/bits` | **yes**: with `Data.Complex` | `big.Int.Divide` gives `divMod` and `quotRem` in one call. |
| Randomness | `random`, `splitmix` | `math/rand/v2` (PCG, ChaCha8), `crypto/rand` | **yes**: SplitMix of its own, which splits | Keep its own: PCG does not split. |
| Time | `time` | `time` | **yes**: `Data.Time` | — |
| Files and directories | `directory`, `filepath` | `os`, `io/fs`, `os.Root` (1.24), `path/filepath` | **yes**: `System.IO`, `System.Directory`, `System.FilePath` | `os.Root` for safe access under a directory. |
| Processes | `process` | `os/exec` | **yes**: `readProcess` | — |
| HTTP | `http-client`, `warp`, `servant` | `net/http` (routes with a method and wildcards, 1.22) | **yes**: `Network.HTTP`, and `Network.HTTP.Server`, with 1.22's routes, handlers that are functions, limits by default and tests without a network; calls with types between a server and its clients (`Network.HTTP.Call`), a record of them, as tRPC's | Routes written by hand are not checked by their types, as `servant`'s are; calls are. No WebSockets. |
| Logging | `katip`, `co-log` | `log/slog` | **yes**: `System.Log`, with fields from `Data.Json` | — |
| Cryptography and hashes | `crypton`, `hashable` | `crypto/*`, `hash/*` | **partly**: SHA, HMAC, Ed25519, base64, hex | Encryption: AES-GCM. |
| Identifiers | `uuid` | `uuid` (1.27) | **yes**: `Data.UUID`, versions 4 and 7, with instances for `Data.Json` and `Data.HashMap` | — |
| Databases | `postgresql-simple`, HDBC | `database/sql` (drivers outside) | **no** | Possible through `foreign import go` and a `go.mod` that requires the driver. |
| Testing | QuickCheck, hspec, criterion | `testing`, fuzzing, `B.Loop`, `synctest` | **yes**: `Test.QuickCheck`, with shrinking, `Test.Model`, which goes through every state of a model, and `hago test`, which finds the properties by their type | The compiler is also tested with random programs (`fuzz/`), against itself without optimising and against GHC: they found eleven bugs. `hago test` has no benchmarks, coverage or fuzzing. |
| Lenses | `lens`, `microlens`, `optics` | **none** | **yes**: `Control.Lens` and `#field` | Every optic by name, without operators; `Data.Functor.Const`. `Map`, `Seq` and `Vector` are `Traversable`. |
| Advanced concurrency | `async`, `stm` | `sync`, `context`; `errgroup` outside the standard library | **yes**: `async`, `Concurrently`, channels; cancellation with `context` | No STM. |

## Elm and PureScript: what to take

They are Hago's two closest relatives: of Haskell's family, strict, and compiled to another
platform (JavaScript) to use its ecosystem. PureScript is almost exactly "a strict Haskell that
compiles to another language", and came to several of Hago's decisions: `String` is the
platform's, laziness is a type (`Lazy`), and the class hierarchy was ordered anew. Elm gave up
power for simplicity: it has no type classes, it aims at beginners, and it is known for its
error messages.

Since Hago is for people who know Haskell and for people who are starting with functional
programming, what is worth taking comes from both sides: from Elm, what makes the compiler
kinder; from PureScript, what makes records more flexible. PureScript's whole type system is
not worth it, nor dropping classes as Elm did.

| Feature | Elm | PureScript | Hago | Worth it? |
| --- | --- | --- | --- | --- |
| **Decisions Hago shares already** | | | | |
| Strict, with explicit laziness | Yes; `Html.Lazy` for views | Yes; `Data.Lazy` | **yes**: `Lazy a`, in fields and parameters; the compiler inserts the thunks | There. PureScript shows that the choice scales. |
| The platform's `String` | Yes (JavaScript's) | Yes (JavaScript's) | **yes**: Go's | There. |
| No failures at run time from partial functions | Nearly: `List.head` gives a `Maybe` | Yes: `head` gives a `Maybe` | **yes**: a total Prelude, matches that cover every value | There; Elm is the reference. |
| **For beginners** | | | | |
| Error messages that teach | Its hallmark: they quote, explain and say what to do | Correct, more technical | **yes**: they quote the source, say which argument of which function is wrong, show the whole types, suggest similar names and give a hint | **Done**, in colour on a terminal. It is still ongoing work, message by message. |
| Typed holes | No (there is `Debug.todo`) | `?name`: the compiler says the type expected | **yes**: `_` or `_name`, as in GHC | **Done**. It gives the type that is missing, what is in scope and what fits, for every hole of the module at once. |
| `Debug.todo`, `Debug.log` | Yes | `Debug.Trace` (`spy`, `trace`) | **yes**: `Debug.Trace`, with `trace` and `todo` | **Done**. `hago build`, `run` and `check` warn of each use left in the program. |
| A pipe operator | `\|>`, `<\|` | `#`, `<<<`, `>>>` | **yes**: `\|>` in the Prelude, besides `$` and `.` | **Done**. Elm's and F#'s was chosen over Haskell's `&`. A pipeline of list functions is fused into the same loop as the nested calls. |
| An architecture for applications (TEA) | Model, update, view: it imposes it | Libraries (Halogen) | In libraries: [Vef](https://hago.ragnagrok.com/en/vef) for web pages, and `Hog.Play` for games | **Done**, as one way of writing a program and not the only one. Any `IO` is a command there, where Elm needs `Task` and a `Cmd` for each library. |
| A canonical format | `elm-format`, without options | `purs-tidy` | **yes**: `hago fmt`, in gofmt's way | **Done**. It lays out the code and keeps the author's comments and line breaks. |
| **Records** | | | | |
| Functions over any record with a field | Extensible records: `{ r \| name : String }` | Row polymorphism: `{ name :: String \| r }` | **yes**: `{ name :: String } r => r -> String` | **Done**. It is a class per field, which the compiler makes: it reads and updates, and it is specialised, so it costs nothing at run time. |
| Anonymous records | `{ x = 1, y = 2 }` without declaring a type | Yes, they are JavaScript objects | **no, decided** (2026-12-16): every record is a `data` | They fit Go's anonymous structs and JSON, but need types compared by their shape, which touches inference, errors, classes and the Go. Functions over every record with a field are there. |
| **Packages and ecosystem** | | | | |
| Packages with checked versions | `elm bump` and `elm diff` work out the semantic version from the API's change | A registry and Spago | **yes**: packages as Go modules; `hago diff` | **Done**. A package is a Go module with its `.hgo` files: `go get` brings it, and Go chooses the version and checks the checksum, with no registry of Hago's own. It is looked for after the standard library, and two packages with the same module are an error. `hago diff v1.1.0` compares the API with a tag and says whether the next version is major, minor or patch, as `elm diff` does, without enforcing it. |
| Calling the platform | Ports: messages, no direct FFI | `foreign import` with a JavaScript file beside it | **yes**: `foreign import go`, and Go glue | There, on PureScript's side. Elm's ports would give safety at the cost of convenience: no. |
| **What is not worth it** | | | | |
| No type classes | Yes (only `number`, `comparable`) | It has classes | **has classes** | **No**. Elm pays with repeated code (`List.map`, `Maybe.map`…). Hago chose classes and specialises them for free. |
| A finer hierarchy | — | `Apply`, `Bind`, `Semigroupoid`… | **GHC's** | **No**. More classes to learn for little, and further from Haskell. |
| Instance chains | — | `instance … else …` | **no**: no overlap | **No**. It brings back the order between instances that `FlexibleInstances` avoided on purpose. |
| Forbidding orphan instances | — | Yes | **a warning** | **Done**, as a warning and not an error. Checking for overlap when building the program gives coherence already, and forbidding them breaks ported Haskell code. |
| `ado` (applicative do) | — | Yes | **no** | **No**. `Concurrently` covers the case that matters. |
| Asynchronous effects (`Aff`) | `Task`, `Cmd` | `Aff` | **goroutines** | **No**. Go's goroutines are better than an asynchronous monad: blocking code is ordinary code. |

What was taken: typed holes, `Debug.Trace` with `todo`, error messages written in Elm's way,
the `|>` pipe, the formatter, functions over any record with a field, and packages as Go
modules with `hago diff`.

## Sources

For Hago: this repository's [guide](guide/01-the-idea.md) and
[progress.md](../progress.md), and test programs compiled with it. For Haskell:

- [Haskell 98 Revised Report](https://www.haskell.org/onlinereport/) (2002), with the
  libraries.
- [Haskell 2010 Language Report](https://www.haskell.org/onlinereport/haskell2010/), ed. Simon
  Marlow.
- [Announcing Haskell 2010](https://mail.haskell.org/pipermail/haskell/2009-November/021750.html)
  (Marlow, 2009-11-24), with the ten changes.
- [The Haskell' wiki](https://gitlab.haskell.org/haskell/prime/-/wikis/home): a page per
  proposal, with pros and cons.
- [Haskell 2010: libraries](https://mail.haskell.org/pipermail/haskell-prime/2009-July/002833.html)
  (Marlow, 2009-07-08).
- [Peyton Jones on Haskell 2020](https://mail.haskell.org/pipermail/haskell-prime/2018-October/004373.html)
  (2018).
- GHC proposals
  [#380 (GHC2021)](https://github.com/ghc-proposals/ghc-proposals/blob/master/proposals/0380-ghc2021.rst)
  and
  [#613 (GHC2024)](https://github.com/ghc-proposals/ghc-proposals/blob/master/proposals/0613-ghc2024.rst).

For Go: the [release notes](https://go.dev/doc/devel/release) from 1.18 to
[1.27](https://go.dev/doc/go1.27), [the specification](https://go.dev/ref/spec),
`$GOROOT/api` and a test program on Go 1.27.4. The arenas proposal:
[golang/go#51317](https://github.com/golang/go/issues/51317).

For Elm and PureScript: [the Elm guide](https://guide.elm-lang.org/),
[elm/core](https://package.elm-lang.org/packages/elm/core/latest/) (`Debug`, `Basics`) and
[PureScript's language reference](https://github.com/purescript/documentation/tree/master/language)
(records, rows, classes, typed holes). That section comes from what is known of both
languages, not from a new review of their sources.

What has no public source: why NondecreasingIndentation and QualifiedOperators were removed from
the 2010 list, and why `Data.Complex` was kept. Those decisions were taken on a private list.
