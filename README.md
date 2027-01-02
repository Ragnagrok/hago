<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo.svg">
  <img src="docs/logo-light.svg" alt="" width="120">
</picture>

# Hago

A prototype compiler for a language that looks like Haskell but evaluates like Go: strict by
default, compiled to plain Go source, and able to call Go functions directly. It began with
Haskell 98 and went on to what came after it, the 2010 Report, GHC2021 and GHC2024, taking what
belongs in a strict language and [saying why](docs/compare.md) where it does not. The compiler is
written in Haskell.

```haskell
fibs :: [Int]
fibs = 0 : 1 : zipWith (+) fibs (drop 1 fibs)

foreign import go "strings.ToUpper" toUpper :: String -> String

main :: IO ()
main = do
  print (take 5 (repeat 1))      -- [1,1,1,1,1]
  print (take 10 fibs)           -- [0,1,1,2,3,5,8,13,21,34]
  putStrLn (toUpper "hello")     -- HELLO
```

Haskell is slow and hard to mix with other languages mostly because of laziness, not because of
its syntax. Hago keeps the syntax and drops the default: every expression is evaluated when it
is bound, like in Go. Laziness only exists where a type asks for it. Type classes compile by
specialisation, with no dictionaries at run time, so strict code at concrete types runs as the
Go one would write by hand.

## Documentation

The site, [hago.ragnagrok.com](https://hago.ragnagrok.com/en), has
[the guide](https://hago.ragnagrok.com/en/guide), [the library's
reference](https://hago.ragnagrok.com/en/library), [the book](https://hago.ragnagrok.com/en/book)
*Strictly Functional*, [the status](https://hago.ragnagrok.com/en/status) of the language, and
[Hago beside Haskell and Go](https://hago.ragnagrok.com/en/compare). The same pages can be read
here:

- [The guide](docs/guide/01-the-idea.md): [the idea](docs/guide/01-the-idea.md),
  [using it](docs/guide/02-using-it.md), [type classes](docs/guide/03-type-classes.md),
  [existentials, GADTs and rank-2 types](docs/guide/04-existentials-gadts-and-rank-2-types.md),
  [the class hierarchy](docs/guide/05-the-class-hierarchy.md),
  [laziness, loops and the stack](docs/guide/06-laziness-loops-and-the-stack.md),
  [records and lenses](docs/guide/07-records-and-lenses.md),
  [modules and packages](docs/guide/08-modules-and-packages.md),
  [the standard library](docs/guide/09-the-standard-library.md),
  [newtypes, synonyms, comprehensions and deriving](docs/guide/10-newtypes-synonyms-and-deriving.md),
  [lists, iterators and vectors](docs/guide/11-lists-iterators-and-vectors.md),
  [calling Go](docs/guide/12-calling-go.md),
  [failures and cleanup](docs/guide/13-failures-and-cleanup.md),
  [concurrency](docs/guide/14-concurrency.md), [mutable state](docs/guide/15-mutable-state.md),
  [performance](docs/guide/16-performance.md) and [HTTP servers](docs/guide/17-http-servers.md).
- [The library's reference](docs/library/README.md), which `hago doc` makes.
- [Status](docs/status.md): what there is, what is next, and what is left out on purpose.
- [Hago, Haskell and Go](docs/compare.md): Hago beside Haskell 98, 2010 and what GHC added,
  Go, Elm and PureScript.
- [progress.md](progress.md): how each piece was done, and how to check it.

## Installing

In Linux and macOS, and in Windows' PowerShell:

```sh
curl -fsSL https://hago.ragnagrok.com/install.sh | sh
irm https://hago.ragnagrok.com/install.ps1 | iex
```

It leaves `hago` in `~/.hago/bin`, and beside it a Go of its own if there is no Go 1.27 or later;
run it again for the newest version. The binaries are also in the
[releases](https://github.com/Ragnagrok/hago/releases), and need nothing but Go. Then:

```sh
hago run examples/lazy.hgo                 # compile and run
hago build examples/lazy.hgo -o lazy       # just compile (to Go: -o lazy.go)
hago check examples/lazy.hgo               # just type check
hago test                                  # run the tests under the current directory
hago bench                                 # measure what the *Bench.hgo under it export
hago repl                                  # evaluate expressions as you type them
hago fmt FILE...                           # lay out files, as gofmt does
hago doc                                   # the library's reference, into docs/library
hago diff v1.2.0                           # what a package's API changed since a tag
```

[Using it](docs/guide/02-using-it.md) says what each command does, and how to set up an
editor.

For Claude Code there is a plugin, with [AGENTS.md](AGENTS.md) and a skill that says how to write
Hago in few turns:

```
/plugin install hago --marketplace Ragnagrok/hago
```

## Building it

With GHC (9.12 is tested), cabal, and Go 1.27 or later; no C library has to be installed.

```sh
cabal build
cabal run -v0 hago -- run examples/lazy.hgo
./check.sh                                 # every example and rejected program
```

A tag `v0.1.0`, the version that `hago.cabal` has, makes a release with the binaries of each system
(`.github/workflows/release.yml`). The branch `release-try` makes and tries them, and releases nothing.

## Layout of the code

| File | What it does |
|---|---|
| `src/Hago/Lexer.hs` | tokens and the layout rule |
| `src/Hago/Parser.hs` | Parsec over tokens, fixity resolution |
| `src/Hago/Rename.hs` | modules: imports, exports and scopes, into qualified names |
| `src/Hago/Expand.hs` | `type` synonyms, expanded away |
| `src/Hago/Derive.hs` | `deriving (Eq, Ord, Show, Read, Enum, Bounded, Functor, Foldable, Traversable)` |
| `src/Hago/Via.hs` | `deriving newtype` and `deriving via`: the methods of another type, wrapped and unwrapped |
| `src/Hago/TcMonad.hs` | unification and the constraint solver (instances, defaulting) |
| `src/Hago/Typecheck.hs` | inference and elaboration, where `Lazy` and dictionaries are inserted |
| `src/Hago/Core.hs` | the typed core |
| `src/Hago/Specialize.hs` | copies of code over type constructors; instance methods become functions |
| `src/Hago/Names.hs` | tables that are only looked up by name, for the passes over a whole program |
| `src/Hago/Newtype.hs` | newtypes replaced by the type they wrap |
| `src/Hago/Inline.hs` | small functions copied into the code that calls them |
| `src/Hago/Tail.hs` | `&&` and `\|\|` that end in a recursive call as `if`s, and polymorphic recursion found |
| `src/Hago/Lift.hs` | local functions that are only called, moved to the top |
| `src/Hago/Concrete.hs` | functions used at few types, written at those |
| `src/Hago/CodeGen.hs` | Go generation |
| `src/Hago/Cache.hs` | separate compilation: what each module gives, kept on disk |
| `src/Hago/Store.hs` | how the cache writes a module |
| `src/Hago/Driver.hs` | finding modules, compiling each, then the whole program |
| `src/Hago/Files.hs` | `foreign import go embed`: which files a program has inside, and writing them in its Go |
| `src/Hago/Doc.hs` | `hago doc`: the library's reference, from the type checker and the comments |
| `src/Hago/Diff.hs` | `hago diff`: a package's API in two versions, compared, and the version it asks for |
| `src/Hago/Test.hs` | `hago test`: finds the tests by their type, makes the program that runs them, and runs it |
| `src/Hago/Format.hs` | `hago fmt`: lays code out as gofmt does, checked to keep the syntax tree and the comments |
| `runtime/runtime.go` | lists and trampolined IO, copied into every program |
| `runtime/thunk_sequential.go` | thunks for a program on one goroutine |
| `runtime/concurrent.go` | thunks any goroutine can force, threads and their cancellation, MVars, channels, `select`, `parMap`, for a program that uses them |
| `runtime/lib_*.go` | what files, bytes, hashes, encodings, processes, HTTP and the mutable structures need, copied only into a program that uses it, so that every program does not import `net/http` or `crypto` |
| `prelude/Prelude.hgo` | the prelude, written in Hago |
| `lib/` | the standard library (`Control.Monad.State` and friends), written in Hago |
| `docs/guide/` | the guide, one page per topic, which the site shows |
| `docs/library/` | the library's reference, made by `hago doc` |
| `docs/status.md` | what there is, what is next and what is left out on purpose |
| `docs/compare.md` | Hago beside Haskell 98, Haskell 2010, Go, Elm and PureScript |
| `editors/vscode/` | the VS Code extension: the TextMate grammar, and a client of `hago lsp`; `editors/README.md` says how other editors use it |
| `search-path/` | a program whose modules are found through `-i` and `HAGO_PATH`, run in its own Go module |
| `packages/` | a program that uses a package its `go.mod` requires (`app/`, `shapes/`), and three versions of another for `hago diff` (`diff/`) |
| `hago-bench/` | what `hago bench` can measure and what it cannot, and what it says |
| `hago-test/` | test files that fail in each way a test can, and what `hago test` says of them |
| `verify/` | a project with an error in each file and one without any, and what `hago verify` and `hago api` say of them |
| `bench/json-input.go` | writes the JSON of the benchmark in [Performance](docs/guide/16-performance.md) |
| `bench/run.sh` | the programs of [Performance](docs/guide/16-performance.md), built and timed, with one compiler or several side by side |
| `bench/http.sh` | requests per second of `Network.HTTP.Server` beside the same server in Go |
| `bench/ghc/` | the same programs for GHC, and `run.sh`, which times them against Hago's |

## License

MIT. See [LICENSE](LICENSE).
