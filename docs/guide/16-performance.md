# Performance

These numbers come from one machine (an i7-12700K, Go 1.27, on its eight performance cores), as
a reference and not as a benchmark: each is the median of nine runs, measured on 2026-12-17. The
programs are in [`bench/`](https://github.com/Ragnagrok/hago/tree/main/bench) (and
[`examples/`](https://github.com/Ragnagrok/hago/tree/main/examples)), and
[`bench/run.sh`](https://github.com/Ragnagrok/hago/blob/main/bench/run.sh) measures them, with
the compiler of the tree or side by side with others (`bench/run.sh OLD_HAGO NEW_HAGO`).

| Program | Time | Peak memory |
|---|---|---|
| `nfib 40`, hand-written Go | 0.35 s | — |
| `nfib 40 :: Int -> Int`, Hago | 0.29 s | — |
| `nfib 40 :: (Ord a, Num a) => a -> a`, Hago, at `Int` | 0.29 s | — |
| sum of the squares of the multiples of 3 up to 3,000,000, through lazy lists | <0.01 s | ~2 MB |
| the same with `Data.Iter` (`Iter.sum (Iter.map ... (Iter.from 1))`) | <0.01 s | ~2 MB |
| the same over a `Data.Vector` of 3,000,000 elements | 0.02 s | ~73 MB |
| Pythagorean triples up to 400, as a list comprehension | <0.01 s | ~2 MB |
| the same as `do` over `Iter` | <0.01 s | ~2 MB |
| the same with `Iter.filter` for the last generator and the guard | <0.01 s | ~2 MB |
| `foldr (+) 0 [1 .. 10000000]` | <0.01 s | ~2 MB |
| ``foldr (\x r -> x `mod` 7 + r) 0 [1 .. 10000000]`` (`mod` may fail: kept, computed forward) | 0.03 s | ~79 MB |
| `mapM_` over a million elements in IO | <0.01 s | ~2 MB |
| a recursive IO loop of five million iterations | <0.01 s | ~2 MB |
| the same as two functions that call each other | <0.01 s | ~2 MB |
| two pure functions that end calling each other, a hundred million times | 0.03 s | ~2 MB |
| `mapM_` over a million elements in `StateT Int IO` | <0.01 s | ~2 MB |
| fifty million additions of a `newtype Meters = Meters Double` | 0.02 s | ~2 MB |
| the same with `data Meters = Meters Double` | 0.02 s | ~2 MB |
| parse and pretty print 3.7 MB of JSON with [`examples/json.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/json.hgo) (`jq .`: 0.09 s, 28 MB) | 0.20 s | ~100 MB |
| the same with [`Data.Json`](09-the-standard-library.md#json) (Go's `encoding/json`: 0.07 s, 34 MB) | 0.03 s | ~45 MB |
| read the same into records with `deriving (FromJson)` (`encoding/json` into structs: 0.03 s, 14 MB) | 0.03 s | ~34 MB |
| `fib 32` sixteen times with `map` | 0.08 s | — |
| the same with `parMap`, on 16 processors | 0.02 s | — |
| a million `Data.Map` inserts, then half a million deletes with `foldl`, and lookups | 0.23 s | ~81 MB |
| the same with a `Data.Set` | 0.23 s | ~81 MB |
| the primes up to a million, sieve of Eratosthenes on an `STVector` ([`examples/sieve.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/sieve.hgo)) | <0.01 s | ~3 MB |
| the same with a `Data.Map` (the incremental sieve) | 0.19 s | ~37 MB |
| the primes up to ten million, on an `STVector` | 0.03 s | ~11 MB |
| the same on an `IOVector` | 0.03 s | ~12 MB |
| the same on an `IOVector`, in a program with threads | 0.03 s | ~12 MB |
| the same with a `Data.Map` | 2.3 s | ~37 MB |
| the same, hand-written Go | 0.03 s | ~12 MB |
| how often each of a million numbers appears, in a `HashTable` in ST ([`examples/frequencies.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/frequencies.hgo)) | 0.10 s | ~35 MB |
| the same with a `Data.Map` (its list fused into the fold) | 0.17 s | ~12 MB |

The JSON is the one
[`bench/json-input.go`](https://github.com/Ragnagrok/hago/blob/main/bench/json-input.go) writes,
always the same: `go run bench/json-input.go > input.json`, then `hago run examples/json.hgo
input.json`.

- **Strict code at concrete types** compiles to the Go you would write by hand, and runs like it.
  `nfib`'s function is the one in the hand-written program, and `go build` gives both the same
  time; what `hago run` takes off it is the calls copied into it (the next point).
- **Go copies in functions of twenty-five times the size it would.** It copies a function into
  its callers when it is small, by a measure that suits Go written by hand: what comes of a
  function with a few cases is over it. A profile raises the limit for the calls it says are
  hot, so `hago run`, and `hago build` when it makes an executable, give `go build` one that
  says so of every call between the program's functions, and of those inside what is copied
  ([`src/Hago/Profile.hs`](https://github.com/Ragnagrok/hago/blob/main/src/Hago/Profile.hs)).
  It took a third off `Data.Map`, `Data.Set` and `fib` with `map`, 14% off `nfib`, the same off
  the sieve and the frequencies on a map, and nothing off JSON; building takes up to 0.05 s
  more, and the executable is up to 10% larger. Go written by `hago build -o main.go` and built
  with `go build` does not have it.
- **Small functions are copied into their callers**
  ([`src/Hago/Inline.hs`](https://github.com/Ragnagrok/hago/blob/main/src/Hago/Inline.hs)): the
  library's wrappers (`when`, `unsafePrimIO`, the instances' methods of IO and ST, a vector's
  `read`) leave no call behind, and with them an action run where it is made is not built, so a
  loop in IO or ST is a Go loop (see [Loops and the
  stack](06-laziness-loops-and-the-stack.md#loops-and-the-stack)). One whose body is an `if` or
  a `case` (`maybe`, `either`, a method as `if_ c t e = if c then t else e`) is copied where its
  value is returned, where it is statements as the caller's own are; in the middle of an
  expression it would be a Go function called on the spot, and stays a call. Its `Lazy`
  arguments are then forced where they were made, so they are not made at all: a typed
  interpreter in tagless final went from 0.02 s to under 0.01 s.
- **Local functions that are only called become top-level functions**
  ([`src/Hago/Lift.hs`](https://github.com/Ragnagrok/hago/blob/main/src/Hago/Lift.hs)), given
  what they use from around them as parameters, as GHC does: a `go` in a `where` is not a
  closure made again on each call. A function that only makes local functions and cheap values
  and gives one (`eval c s = go`) takes that function's argument too, so its `go` is only called
  ([`examples/lift.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/lift.hgo)). And a
  value written out in the code, a constructor applied to constants (a list of constants, a
  record of literals), is made once, as a top-level value, instead of each time the code around
  it runs; a call is not, even of constants, since keeping its result for the whole run could
  keep a long list alive.
- **Constrained and constructor-polymorphic code** (`Num a =>`, `Monad m =>`) costs nothing
  extra, because it is specialised. The price is code size: one copy per type it is used at. So
  is a polymorphic function that neither takes nor gives functions, as those that balance a map,
  for Go to copy it into its callers; `map` is still one generic function.
- **A list folded where it is made** (the pipeline of squares, the comprehension of triples,
  `mapM_` over a range) is a Go loop and allocates nothing (see
  [Lists, iterators and vectors](11-lists-iterators-and-vectors.md)). A list kept in a variable and
  folded later is made, and the fold is a loop over its cells. A cell is one object with its thunk
  and what the rest is computed from, of 32 bytes in a program with no threads, plus 8 for each
  variable that the rest uses; only in a polymorphic function, or with more than four variables,
  is there a closure beside it (`bench/lazy-lists.hgo`: 0.52 s, and 0.66 with the closures).
  A cell known to be the last shares one thunk with every other for its empty tail, and
  `[x] ++ ys` is one cell whose tail is `ys`. A thunk that computes its list from another, as
  the tail of `map f xs` does from the tail of `xs`, keeps that other list where its own will
  be, and the function to call on it: there is no closure when the function is a top-level
  one, as a copy of `map` for a lambda is (see below), or the loop of a comprehension or a
  `traverse` that uses no local variable.
- **Lists left nested are computed in a loop.** A program that makes a list from the last one
  over and over, without reading it, leaves as many `map`s nested as steps, and the first
  element asked for needs all of them. Since each thunk says which one it waits for, the
  runtime goes down to the first that is computed and back up, in a loop, and not in a
  recursion as deep as the nest: twelve million nested `map`s, which overflowed Go's stack, are
  fine. Moving 5,000 particles 2,000 times with `map`, 2,000 `map`s nested, takes 0.17 s, and
  took 0.42 s (`bench/lens-particles-hand.hgo`, and the same through lenses); GHC takes 0.19 s
  for the same program, and 0.13 s when it reads each step's list before the next, as
  `bench/ghc/` does (Hago, so: 0.18 s). In a program with threads, where every thunk has a
  lock, it takes 0.28 s, and took 0.54 s.
- **Parser combinators** need care. `Text.Parser`'s reply to each step is one constructor small
  enough to be kept by value (the value as a `Maybe`, the input left, what was expected there),
  so a step allocates nothing; whether it consumed input is whether what it left is what it was
  given, and the line and column of an error are only counted when `parse` returns one. A run of
  characters is one step (`takeWhileP`, on `Data.String.span`), and what a parser consumed is a
  slice of the input (`match`), so a number is never put together from its pieces. That took
  the JSON benchmark from 1.86 s to 0.32 s; most of what is left is the pretty printer's
  documents and lists, and Go's garbage collector.
- **Go's garbage collector is not generational:** each cycle marks everything alive, so what it
  costs grows with what a program allocates, and a functional program allocates much and
  briefly. Two things make it cheaper. Programs run with `GOGC=200` unless `GOGC` is set: the
  heap reaches three times what is alive, as GHC's does by default, and the cycles are half as
  many (`Data.Map` 1.79 s → 1.44 s, JSON 0.24 s → 0.22 s, a third more memory); and never less
  than 32 MB, since with little alive Go's least goal made a cycle every few megabytes, each
  waking a worker on every processor (a program with less than a megabyte alive took half the
  time). `HAGO_HEAP_MIN` sets that floor, in megabytes, for a program that should take little
  memory: a program that makes and drops a million small maps takes 35 MB at the floor of 32, 19
  MB at 16 and 12 MB at 8 or 0 (Go's own), in the same time here, though more cycles can cost
  more on a machine with many processors. And **a map built by a fold or a loop is built in
  place:** inserting into a persistent tree copies the path to the key, twenty nodes in a map of
  a million, but the nodes a fold made itself cannot be seen by anything else, so the fold
  changes them instead (each node keeps the owner that made it; see `Data.Map`). The map it
  starts from, and every map made before, stay as they were
  ([`examples/map-in-place.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/map-in-place.hgo)).
  A million inserts and deletes allocated 1.4 GB; now 22 MB. `alter` and `adjust` are built in
  place too, and so is a `Data.Set`, which is a map whose values are `()`.
- **A recursive function given a known function is copied for it.** One that passes a function
  parameter as it is to every call to itself, as `insertWith` passes its `f`, would call it
  through a curried closure on every step; given a lambda that uses no local variable, or a
  top-level function, at concrete types, it gets a copy without that parameter, the function put
  in its place, and its calls copied in
  ([`examples/specialise.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/specialise.hgo)).
  `map`, `filter` and the other list functions that fusion makes loops of get copies too, each
  recorded with the call it stands for: where the list is folded, code generation reads the copy
  as that call and makes its loop; anywhere else the copy is called, and each cell it makes
  holds the rest of the list alone, without the function. The folds themselves are
  left as they are.
- **Mutable structures** are faster than the trees of `Data.Map` for what they are for, and a
  loop over a mutable vector is Go's loop. In a program with threads, a vector made in IO takes
  a lock on each access, unless no other thread can reach it, which the sieve's cannot (0.03 s
  alone, 0.04 s in a program with threads).

## Measuring a function

`hago bench` measures what the files named as `WordsBench.hgo` export, each value of type
`Benchmark`, of `Test.Bench`:

```haskell
module WordsBench (sorted, hashed) where

import qualified Data.HashMap.Strict as HashMap
import qualified Data.Map as Map
import Test.Bench

sorted, hashed :: Benchmark
sorted = bench (foldl' (\m w -> Map.insertWith (+) w (1 :: Int) m) Map.empty) text
hashed = bench (foldl' (\m w -> HashMap.insertWith (+) w (1 :: Int) m) HashMap.empty) text

text :: [String]
text = [show (n * n `mod` 1009) | n <- [1 .. 10000 :: Int]]
```

```
$ hago bench
WordsBench.sorted   2.07 ms  ±6%    5.48 MB in 93094 allocations
WordsBench.hashed   1.87 ms  ±7%    6.87 MB in 67723 allocations
```

Each line has the time of one run, how far from it the middle half of the rounds goes, and the
memory it asked for. **Look at the memory first:** in a loop, what is asked for at each step is most
often what makes it slow, and a function that should ask for none and does has something to find.

- `bench f x` measures the function, and not what it takes to make `x`. Of what it gives, a list is
  gone through to its end, since the rest of one is computed only when something asks for it.
- `benchIO action` runs an action each time.
- `hago bench -run sorted` measures those whose name matches, as with `hago test`.
- `measure`, of the same module, gives the figures to a program of your own.

Measure with the machine at rest: a difference smaller than the `±` of the two is none. And a
function measured alone is not the program: where the time of a whole program goes is what a
profile says.

## Profiles

`withCPUProfile` (`Debug.Profile`) runs an action and writes where its time went:

```haskell
import Debug.Profile

main = withCPUProfile "default.pgo" $ do
  ...
```

`go tool pprof -top default.pgo` then lists the functions that took the time, the Prelude's and
the library's by their names, and `-list` shows the lines in the `.hgo` files.

Go can also optimise for a profile (profile-guided optimisation): it copies in the calls that
took most of the time, even of functions too big to be copied otherwise. `hago run` builds with
the `default.pgo` next to the program, if there is one, in place of the one it makes, as
`hago build` does when it makes an executable, and `go build` with the one next to the
Go that `hago build` wrote. So: in the program's directory, run it once on its usual work with
`withCPUProfile "default.pgo"`, take that out, and keep the file with the source. A run of a
fifth of a second is twenty samples, too few: profile a longer one, or join several with
`go tool pprof -proto`. The functions keep their names when an unrelated part of the program
changes, so a profile need not be taken again after each edit, only when the time goes
somewhere else.

Measure it, since it is not always a gain, and the profile hago makes gives most of it already.
These are the same programs with a profile of ten runs and with none, not even hago's
(2026-12-16):

| Program | With the profile |
|---|---|
| `fib 32` sixteen times with `map` | 35% less time |
| `nfib 40` | 24% less |
| a million `Data.Map` inserts, half a million deletes, lookups | 10 to 20% less |
| the same with a `Data.Set`; frequencies with a `Data.Map` | 4 to 10% less |
| JSON; the primes with a `Data.Map`; frequencies in a hash table; 5,000 particles moved 2,000 times | the same |

The first build with a new profile compiles Go's standard library again for it, 2 s here on
twenty processors; the next ones take what they did.

## Compiling, and the size of programs

Compiling is the type checking of each module, which the cache keeps, then the whole
program's specialisation and Go, then `go build`:

| Program | Lines of Go | `hago build`, cache empty | with the cache | `go build` | Binary |
|---|---|---|---|---|---|
| hello world | 1,401 | 0.42 s | 0.07 s | 0.14 s | 1.7 MB |
| [`examples/existentials.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/existentials.hgo) | 1,992 | 0.48 s | 0.10 s | 0.15 s | 1.8 MB |
| [`examples/transformers.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/transformers.hgo) | 3,639 | 0.57 s | 0.23 s | 0.22 s | 1.9 MB |
| [`examples/json.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/json.hgo) | 5,041 | 0.67 s | 0.28 s | 0.26 s | 2.0 MB |
| [`examples/containers.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/containers.hgo) | 8,461 | 0.86 s | 0.42 s | 0.29 s | 2.0 MB |

A change to a program builds again in a quarter to three quarters of a second; Go's first
build, of its own standard library too, takes about 2 s (GHC takes 2.1 s to compile the JSON
program with `-O2`). The binaries are as `hago run` builds them, without the symbol table
and the debugger's information (`go build -ldflags="-s -w"`), which a failure does not need
to say where it was: a third smaller (hello world is 2.6 MB with them). Go's own hello world
is 1.4 MB so, and GHC's 0.8 MB. Specialisation copies code for each type, but the programs
stay small: what it copies is only what they use.

A program of 1,900 lines in fifteen modules with 72 tests, on the same machine:

| | after a change | nothing changed |
|---|---|---|
| `hago run` | 1.6 s | 0.07 s |
| `hago test` | 2.2 s | 0.2 s |
| `hago verify -o program` | 2.9 s | 0.6 s |

`hago check` looks again only at the modules that changed, and at those that import one that now gives
something else, as another type: a change inside a function is of its module alone.

What a change costs to the program is the whole of it: a function is copied for the types it is used at
anywhere in it, so its Go is made again. Go compiles it as one package if it is small, or if it
is to be kept: `hago build` makes the program that runs fastest. With more than a megabyte of Go,
Go is told not to copy into its callers a function that has others inside, which would be half
of its work: a server does not notice, and a long computation over a `Data.Map` takes up to a
quarter more.

A big one, whose Go is of half a megabyte or more without the runtime, `hago run` and `hago test`
build in parts, a package for the types and one for each module, or several for a big one, and Go
compiles again only those that changed: the gift cards of
[Líf](https://github.com/Ragnagrok/lif/tree/main/examples/giftcards), 9,400 lines whose Go is of
fifteen megabytes, run 3 to 4 s after a change of a module, and built as one take 15 s. What it loses is
that Go copies no function of one part into another, nor uses a profile: most of the programs of
[`bench/`](https://github.com/Ragnagrok/hago/tree/main/bench), built so, take up to a fifth
more time, and the worst 80% more. One that takes a profile of itself is built as one, as is
one with a `default.pgo`.

The tests are built without copying small functions into their callers, which saves 0.3 s and
makes each case a third slower; with more than a thousand cases (`-tests`), as the program is.

## Against GHC

The same programs written for GHC 9.12 (`ghc -O2`) are in
[`bench/ghc/`](https://github.com/Ragnagrok/hago/tree/main/bench/ghc), and
[`bench/ghc/run.sh`](https://github.com/Ragnagrok/hago/blob/main/bench/ghc/run.sh) builds both
and times them side by side, on the same machine. They do the same work: the same algorithms,
Hago's strict fields as strict fields in Haskell, and JSON's combinators, reply and pretty
printer ported line by line onto `Data.Text`.

| Program | Hago | GHC |
|---|---|---|
| `nfib 40` | 0.29 s | 0.35 s |
| `nfib 40 :: (Ord a, Num a) => a -> a`, at `Int` | 0.29 s | 0.35 s |
| sum of the squares of the multiples of 3 up to 3,000,000, through lazy lists | <0.01 s | <0.01 s |
| the same over a `Data.Vector` (unboxed in GHC) | 0.03 s, 73 MB | <0.01 s, 4 MB |
| Pythagorean triples up to 400, as a list comprehension | <0.01 s | <0.01 s |
| `foldr (+) 0 [1 .. 10000000]` | <0.01 s, 2 MB | 0.14 s, 165 MB |
| `foldr max 0 [1 .. 10000000]` | <0.01 s, 2 MB | 0.13 s, 164 MB |
| ``foldr (\x r -> x `mod` 7 + r) 0 [1 .. 10000000]`` | 0.03 s, 79 MB | 0.15 s, 164 MB |
| `mapM_` over a million elements in IO | <0.01 s | <0.01 s |
| a recursive IO loop of five million iterations | <0.01 s | 0.01 s |
| the same as two functions that call each other | <0.01 s | 0.01 s |
| two pure functions that end calling each other, a hundred million times | 0.03 s | 0.02 s |
| `mapM_` over a million elements in `StateT Int IO` | <0.01 s | <0.01 s |
| fifty million additions of a `Meters`, `newtype` or `data` | 0.02 s | 0.02 s |
| JSON, 3.7 MB, the same combinators and printer | 0.20 s, 101 MB | 0.29 s, 93 MB |
| `fib 32` sixteen times with `map` (GHC computes it once) | 0.08 s | 0.01 s |
| the same, GHC without full laziness | 0.08 s | 0.13 s |
| the same with `parMap`, on 16 processors | 0.01 s | 0.03 s |
| a million `Data.Map` inserts, half a million deletes, lookups | 0.23 s, 81 MB | 1.42 s, 218 MB |
| a million `Data.Set` inserts, half a million deletes, lookups | 0.23 s, 81 MB | 1.16 s, 156 MB |
| the primes up to a million with a `Data.Map` | 0.19 s, 37 MB | 0.18 s, 8 MB |
| the same up to ten million | 2.3 s, 37 MB | 2.2 s, 9 MB |
| the primes up to ten million, on an `STVector` (`STUArray` in GHC) | 0.03 s, 12 MB | 0.04 s, 5 MB |
| the same on an `IOVector` (`IOUArray`) | 0.03 s | 0.04 s |
| the same, in a program with threads | 0.03 s | 0.04 s |
| frequencies of a million numbers, in a hash table in ST | 0.14 s, 36 MB | 0.20 s, 44 MB |
| the same with a `Data.Map` | 0.17 s, 12 MB | 0.53 s, 27 MB |

- **Even:** strict code at concrete types, newtypes, folds of lists made where they are
  folded (both make loops of them, in IO and in `StateT` too), recursive IO loops, functions
  that end calling each other, mutable arrays, in ST, in IO and in a program with threads,
  `parMap`.
- **Hago ahead:** a `Data.Map` or a `Data.Set` built by a fold or a loop, which Hago builds in
  place (five to six times faster, a third to a half of the memory); a `foldr` that is
  recursion, taken from the last element back (five times faster, with half the memory, or
  none over a range); the JSON parser and printer; the hash table; and memory where much is
  alive.
- **GHC ahead:** the sieve on a map, by a twentieth: the collector does almost nothing there (the
  map holds the primes up to the square root), and what is left is the map's work and allocating
  its nodes and the lists it keeps, which GHC does by moving a pointer; and the vector of three
  million, which GHC keeps unboxed and fuses away. A program with little alive that allocates
  much takes up to 35 MB, the heap's floor, which `HAGO_HEAP_MIN` lowers.

## Against Parsec

`Text.Parser` against Parsec and megaparsec, the libraries Haskell programs parse with (GHC
9.12, `-O2`, on `Data.Text`), on the same grammars;
[`bench/parsec/run.sh`](https://github.com/Ragnagrok/hago/blob/main/bench/parsec/run.sh) builds
and times them. The JSON is parsed into a tree whose values are counted; the expressions (`let`,
operators to the left and to the right, keywords that must not be the start of a name, so
`chainl1`, `chainr1`, `try` and `notFollowedBy`) are parsed and evaluated.

| Program | `Text.Parser` | megaparsec | Parsec |
|---|---|---|---|
| JSON, 3.7 MB | 0.10 s, 37 MB | 0.21 s, 75 MB | 0.53 s, 135 MB |
| expressions, 5.9 MB | 0.51 s, 134 MB | 0.75 s, 204 MB | 1.33 s, 250 MB |

Each library is written as it is best used: megaparsec takes runs of characters with
`takeWhile1P` and numbers with `L.decimal`, as `Text.Parser` does with `takeWhileP` and
`read`; Parsec, which has neither, a character at a time. A step of `Text.Parser` allocates
nothing (its reply is kept by value), and `chainl1`, `chainr1`, `many` and `manyTill` are
loops rather than parsers made for each element.
