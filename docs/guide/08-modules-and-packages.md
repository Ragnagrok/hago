# Modules and packages

```haskell
module Data.Stack (Stack, empty, push, pop) where   -- Stack is abstract

import qualified Data.Stack as S
import Geometry.Shapes (Shape(..), area)
import Geometry.Shapes hiding (perimeter)

module Geometry (module Geometry.Shapes, scale) where   -- re-exports Geometry.Shapes
```

- **A module `A.B` lives in `A/B.hgo`,** next to the main file, which is `Main`, or under a
  directory of the search path, or in the standard library, or in a package, looked in in that
  order. The search path is each `-i DIR` given to `hago` (`build`, `run`, `check`, `repl`),
  then the directories of `HAGO_PATH`, separated as `PATH`'s are:
  `hago run -i engine/lib game/Main.hgo`. The packages are those the program's `go.mod`
  requires (see [Packages](#packages)).
- **The imports come first,** before the module's declarations, as in Haskell; at the prompt
  an `import` can come at any time, as in GHCi.
- **Export and import lists, `qualified`, `as` and `hiding`** work as in Haskell. A type
  exported without `(..)` is abstract, and `hiding (C)` hides a type, a class or a constructor
  named `C`. The Prelude too: `import Prelude (map, putStrLn)` brings only those, and what the
  compiler defines itself (`Int`, `True`, `putStrLn`, `error`, `ord`) is among what it exports.
- **A module can re-export** names it imports, one by one or a whole module with `module M`.
  Two different things with the same name in one export list are an error.
- **A name means the nearest thing that has it:** what the module defines, so it can have its own
  `toList`; then what an import lists, `import M (toList)`; then what the program's own modules
  give; then the library's and the packages'; and then the Prelude. So a program's type can have
  a constructor `Sum`, and `import Data.Sequence` brings its `|>`, with nothing to hide. Two of
  the same distance that mean different things are ambiguous, and only where the name is used.
  In Haskell all of these are ambiguous, so a program of its that compiles means the same here.
- **Instances are global,** as in Haskell, so a program with the same one in two modules does
  not compile. That is why an *orphan* instance, in a module that defines neither its class nor
  any of its types, gets a warning from `hago build`, `run` and `check`: another package may
  define it too, and no program could use both. Put it in the module of the class or of one of
  the types, or make it for a newtype of your own (`newtype MyDay = MyDay Day`, and `instance
  Pretty MyDay`), which can take the rest of its instances with [`deriving
  newtype`](10-newtypes-synonyms-and-deriving.md#taking-another-types-instances). `Main` is not
  warned, since no module imports it, nor are the library and the packages a program uses.

A renaming pass resolves every name to an internal one qualified by its module
(`Geometry.Shapes.area`), so modules never clash once compiled.

## Separate compilation

Each module is renamed and type checked on its own, with what its imports give it (directly or
through other imports) and nothing else, which is also what decides which instances it sees.
What a module gives the modules after it (its names, synonyms, fixities, and its checked
declarations with every type resolved) is kept in a cache, under a key made of the compiler,
the module's source and its imports' keys. The next compilation reuses it while that key does
not change: the Prelude and the library are checked once, and so is every module you have not
touched or whose imports have not changed.

Specialisation and Go generation still see the whole program, as monomorphisation does in Rust:
a template is copied for the types each program uses it at. They start from `main` and only
emit what it reaches, counted again after inlining (a function copied into every caller is not
written on its own), so a program that prints a number is 5 KB of Go, not the whole Prelude.

The executable is kept too, while nothing it is made from changes: the modules, the files they
embed, Go's version and settings, and hago's. So `hago run` starts a program it ran before in
less than 0.1 s, `hago test` runs the same tests again without compiling them, and `hago verify`
builds only what a change is in. The last 32 are kept. With a `go.mod` above the program it is
made each time, since only Go knows whether the packages it uses have changed.

The cache lives in `~/.cache/hago`; `HAGO_CACHE=dir` moves it, and `HAGO_CACHE=off` turns it
off. A module that nothing has used in five days is taken out of it. Compiling an example takes
about 0.35 s the first time and 0.15 s to 0.25 s after that, plus `go build`.

## Packages

A package is a Go module with Hago modules in it: module `Data.Foo` of a package is
`Data/Foo.hgo` at the root of its repository, next to its `go.mod`, as a program's modules are
next to the program, and the Go code its modules call is in the module's Go packages. Hago has
no registry or tool of its own for them. A program asks for a package in its own `go.mod`, as
for a Go package, and Go chooses the version, downloads it and checks its checksum:

```sh
go mod init example.com/game                 # once, next to the program
go get github.com/someone/shapes@v1.2.0
hago run Main.hgo                             # import Shapes finds the package's Shapes.hgo
```

The packages are looked in last, after `-i`, `HAGO_PATH` and the standard library, whose names
are kept for it as Go keeps the paths of its own (a package cannot replace `Data.Map` for every
program that uses it). So hago asks `go` about them only for a module it finds nowhere else, and
a program that uses no package never calls `go`, with a `go.mod` or without. Then, with a
`go.mod` at or above the main file, it asks `go list -m all` for the directory of every module
the `go.mod` requires, directly or not (in Go's module cache, or where a `replace` directive
points), and `go mod download` for those the cache does not have yet, so it works offline once
the cache has them. The directories of the search path are looked in in order, the first that
has a module giving it, but the packages are not: a module that two of them have is an error
that names both, since which one a program gets should not depend on an order nobody chose. A
package's modules need names of their own, as Go's packages have their paths, and starting them
with the package's name (`Shapes`, `Shapes.Point`) is the simplest way. The program's own Go
module is not a package: its modules are found next to the program. `hago run` builds in the
program's Go module, so the package's Go code is found as the `go.mod` says. The Go it
generates is not written there: it stays in the system's temporary directory, and
`go build -overlay` shows it to Go as a file of the module.
[`packages/app/`](https://github.com/Ragnagrok/hago/tree/main/packages/app) uses
[`packages/shapes/`](https://github.com/Ragnagrok/hago/tree/main/packages/shapes), through a
`replace` directive to its directory, without the network.

`go mod tidy` only keeps in `go.mod` what the module's Go files import, and it does not see the
Go that hago generates. So `hago build`, `run` and `check` list the Go packages a program uses
from outside Go's standard library, its own and its packages', in a Go file next to the
`go.mod`, `hago_packages.go`, and say so when they write it. Commit it with the `go.mod`:

```go
//go:build hago_packages

package main

import (
	_ "github.com/someone/shapes/glue"
)
```

It is what Go programs do with a `tools.go` for their tools: `go mod tidy` reads it and keeps
(or adds) what it needs, and its build tag, which nobody sets, leaves it out of every build.
hago adds what is missing for the program it compiles and leaves what other programs of the
module use; to stop using a package, delete its line and run `go mod tidy`. A program that uses
only Go's standard library, or has no `go.mod`, gets no such file.

Go keeps a module for the Go packages in it, so **a package needs a Go file**, even one whose
modules call no Go: a `doc.go` at its root that says `package shapes` is enough. `go mod tidy`
removes a package without one whatever the program does; hago says so when a program first uses
it, and what to `go get` when it is gone, and `hago diff` tells the package's author.

A package's tests are modules beside the others, in files whose names end in `Test.hgo`
(`ShapesTest.hgo`, `Data/StackTest.hgo`), which `hago test`, run in the package's directory, finds
([Tests](02-using-it.md#tests)). They are no part of its API: `hago diff` leaves them out, and a
program that uses the package does not compile them. What they need, as another package, is in
the package's own `go.mod`.
[`packages/shapes/ShapesTest.hgo`](https://github.com/Ragnagrok/hago/blob/main/packages/shapes/ShapesTest.hgo)
tests the package above.

`hago diff` says what changed in a package's API between two versions, and which number of the
version that asks to change, as `elm diff` does. Run in the package's directory, `hago diff
v1.2.0` compares the working tree with the git tag `v1.2.0`, and `hago diff v1.2.0 v1.3.0` two
tags; a version can also be a directory with the package in it. The API is what each module of
the package exports (its types with their exported constructors, its synonyms, its classes with
their methods, its functions and values with their types and fixities) and the instances its
modules define, with the types the type checker gives them, as `hago doc` shows them. Two
versions of a thing are the same when they are written the same once type variables are named
in the order they come and every type with its module, so `push :: e -> Stack e -> Stack e` is
`push :: a -> Stack a -> Stack a`, and `(Eq k, Show k)` is `(Show k, Eq k)`; but not `(Ord k,
Show v)` and `(Show v, Ord k)`, which take their
[type arguments](03-type-classes.md#type-arguments) in another order. A data type is
one thing with its exported constructors, and a class with its methods, as in Elm: a
constructor or a method added changes it. Something removed or changed is a major version, only
additions a minor one, and nothing in the API a patch:

```console
$ hago diff v1.1.0
Removed modules: Data.Stack.Queue.

Data.Stack:
  removed  size :: Stack a -> Int
  changed  pop :: Stack a -> Maybe (a, Stack a)
       to  pop :: Stack a -> (Maybe a, Stack a)
  added    peek :: Stack a -> Maybe a

Instances:
  removed  instance Eq a => Eq (Stack a)

Something was removed or changed: a major change, so the next version is v2.0.0.
From v2 on, Go wants the module path to end in the major version: make the go.mod say
  module example.com/stack/v2
and programs get it with
  go get example.com/stack/v2@v2.0.0
```

With two tags, it says whether the second is the version the changes ask for. It only reports,
and exits with 0 whatever changed: the author tags. The modules of a package, for `hago diff`,
are the `.hgo` files whose path from the root is their module's name, in directories whose names
start with a capital letter, but for its tests (`*Test.hgo`): [`examples/`](https://github.com/Ragnagrok/hago/tree/main/examples)
and a Go package's directory are not looked in, nor a directory with a `go.mod` of its own, and
`Main.hgo` at the root is a program. A git tag is taken out with `git archive` and compiled with
the packages its own `go.mod` requires. `check.sh` compares the three versions in
[`packages/diff/`](https://github.com/Ragnagrok/hago/tree/main/packages/diff) as the tags of a
git repository.

`hago diff --calls v1.2.0` asks something else, of a server and its pages: which calls stop working
for a page that was left open ([Pages left open](17-http-servers.md#pages-left-open)).
