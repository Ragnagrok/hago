# Using it

In Linux and macOS:

```sh
curl -fsSL https://hago.ragnagrok.com/install.sh | sh
```

and in Windows, in PowerShell:

```powershell
irm https://hago.ragnagrok.com/install.ps1 | iex
```

That leaves `hago` in `~/.hago/bin`, one file with the library inside. It compiles to Go, so it needs
Go 1.27 or later: if there is none in the `PATH`, the installer leaves one in `~/.hago/go`, which
only hago uses. Run it again to have the newest version, and delete `~/.hago` to take it out.
The [releases](https://github.com/Ragnagrok/hago/releases) have the same binaries, for Linux and macOS on
both processors and for Windows on x86-64; to build it from its source,
see [the README](https://github.com/Ragnagrok/hago#building-it).

```sh
hago run examples/lazy.hgo                 # compile and run
hago build examples/lazy.hgo -o lazy       # just compile, to an executable
hago build examples/lazy.hgo -o lazy.go    # or to Go
hago check examples/lazy.hgo               # just type check
hago test                                  # run the tests under the current directory
hago bench                                 # measure what the *Bench.hgo under it export
hago verify                                # lay out, check and test what is in this directory
hago api Data.Map                          # what a module exports, or where a name is
hago doc                                   # the library's reference, into docs/library
hago fmt --check examples/*.hgo            # which files hago fmt would change
hago diff v1.2.0                           # what a package's API changed since a tag
hago diff --calls v1.2.0                   # what calls of a page left open would fail
hago repl                                  # evaluate expressions as you type them
hago version                               # hago's version, and that of the Go it uses
```

`HAGO_OPTIMISE=0` compiles without optimising: no function copied into its callers, no local
function or constant moved to the top, no list fused into a loop, no map built in place. A call
at the end is still a loop. It is there to check the optimisations: a program prints the same
either way, or fails only without them, since optimising may leave out a computation that fails
(the next element of a list `take` stops before) or a stack that overflows, but never changes a
value or adds a failure. `check.sh` checks that for every example, and
[`fuzz/fuzz.sh`](https://github.com/Ragnagrok/hago/blob/main/fuzz/fuzz.sh) for random programs:
well typed ones that end, which must compile, be Go that Go accepts and run, and print the same
both ways and in GHC. Each also gives three mutants, with one expression replaced by a literal
of another type: what GHC rejects as ill typed, `hago check` must reject too.
[`fuzz/library.sh`](https://github.com/Ragnagrok/hago/blob/main/fuzz/library.sh) does it for the
library: random calls to every function that Haskell has too, made from its signature, must give
what GHC's gives.

`hago build FILE -o NAME` makes an executable, for this system or for the one `GOOS` and
`GOARCH` say, with what `GOFLAGS` adds; if `NAME` ends in `.go`, or there is none, it writes the
Go, which `go build` takes anywhere. Both `hago run` and an executable are built with a profile
hago makes, which has Go copy more calls than it does by itself, or with the `default.pgo` next
to the program, if there is one (see [Performance](16-performance.md#profiles)).
A program of some thousand lines is built by `hago run` and `hago test` in parts, one for each
module or several for a big one, of which Go compiles only those that changed (see
[Performance](16-performance.md#compiling-and-the-size-of-programs)); `HAGO_PARTS=never` builds it
as one, as `hago build` does, and `HAGO_PARTS=always` builds in parts the small ones too.

`hago check FILE` type checks a file and the modules it imports, and stops there: no Go is
generated or built. It prints every error at once, up to twelve, of all the modules, and
exits with 1, or exits with 0 and prints nothing. What only follows from another error is
not said: a module that imports one with errors is checked with what is known of that one.
With the cache full it takes about 0.05 s. The file
can be a program, one of its modules (`hago check examples/Text/Json.hgo` looks for
`Text.Json`'s imports from
[`examples/`](https://github.com/Ragnagrok/hago/tree/main/examples), since the module lives
in `Text/Json.hgo`), a module of the standard library (its imports are read from
[`lib/`](https://github.com/Ragnagrok/hago/tree/main/lib) next to it, so a library being edited
is checked as it is on disk) or the Prelude.

`hago test` runs a project's tests (see [Tests](#tests)).

`hago verify` does all that a change needs: it lays out every `.hgo` file under the current
directory (or the files and directories given), checks them, runs their tests, and with
`-o NAME` builds the program. It stops at the first part that finds something wrong. It says
every error, of every file, or a few lines if there is none, since who runs it most is an agent,
to which each line read has a cost:

```
$ hago verify -o count
laid out Count.hgo
checked 3 files
2 passed
built count
```

`hago api Text.Parser` says what a module exports, a line for each name: its type and the first
sentence of its comment. `hago api alter` says where that name is in the library, with its type
and its whole comment, and `hago api Data.Map.alter` looks in one module. The modules are the
library's, the program's and those of the packages that its `go.mod` requires.

`hago doc` writes the reference of the Prelude and the standard library into `docs/library`
(`-o DIR` puts it elsewhere): a Markdown file per module and an index. Each page lists what the
module exports, in the order of its source and under the sections the source marks with
`-- Title -----` lines: functions with their types, data types with their exported
constructors and every instance of them, classes with their methods. The names and types are the
type checker's, so they are exact (a synonym appears expanded, as `StateT s Identity`). The text
is the comment block right above each declaration, and the comment at the top of the file
introduces the module. `check.sh` fails if the committed pages are not what `hago doc` makes.

`hago fmt FILE...` lays out files in place, and `hago fmt --check FILE...` names the files it
would change and exits with 1, for CI. It works as gofmt does: it keeps the author's lines and
lays out what is on them.

- **Indentation from the layout's blocks.** An item of a block (a declaration, a statement of a
  `do`, an alternative of a `case`) starts at its block's column, and the lines that go on with
  an item move as far as its block moved, so what the author aligned inside an item stays
  aligned. A block whose items start on the line after its keyword goes two columns in from
  that line; one the author aligned further right, with something on the line above, keeps its
  place. A block always stays to the right of the lines that end it, so the layout rule reads
  the same program.
- **Spaces between tokens.** One between words and around operators (`x : xs`, `[1 .. n]`),
  none inside brackets that close on the line, none before a comma and one after it, none
  after a unary minus (`-x`), a lambda's backslash or a bang, nor around an as-pattern's `@`.
  Inside braces, and inside brackets that go over lines, the author's choice stays.
- **Alignment kept, not made.** Where consecutive lines have their `=`, `->`, `<-`, `::` or
  end-of-line comment in one column, they keep it in one column; nothing else is aligned.
- **Whitespace:** tabs become spaces, whitespace at the end of a line goes, blank lines in a row
  become one, and the file ends with one newline.

A comment on a line of its own goes to the indentation of the code line after it. String and
character literals and the text of comments are left as they are; a file with a string or a
comment that goes over lines and shares a line with code only gets the whitespace changes.
Before writing, it parses the result and checks that the syntax tree and the comments are the
same and that formatting it again changes nothing, and refuses otherwise. `check.sh` runs it
over every `.hgo` file of the repository.

## Tests

`hago test` finds a project's tests, runs them and says which failed, as `go test` does:

```haskell
-- QueueTest.hgo
module QueueTest where

import Queue
import Test.QuickCheck

sameOrder :: [Int] -> Property
sameOrder xs = contents (fromList xs) === xs

popNew :: Property
popNew = fmap fst (pop (new :: Queue Int)) === Nothing

sizeKept :: [Int] -> Property
sizeKept xs = case pop (fromList xs) of
  Nothing -> property True
  Just (_, q) -> size q === length xs - 1
```

```console
$ hago test
ok   QueueTest.sameOrder   100 tests
ok   QueueTest.popNew      1 test
FAIL QueueTest.sizeKept    QueueTest.hgo:13
     *** Failed! Falsified (after 4 tests and 2 shrinks):
     [0,0]
     2 /= 1
     repeat it: hago test -seed 734950266 -run QueueTest.sizeKept QueueTest.hgo
1 of 3 failed
```

- **A test is a value that a file whose name ends in `Test.hgo` exports, and whose type is
  `Property` or a function that gives one.** Nothing in its name marks it, and there is no list
  to write. `Property` is [`Test.QuickCheck`](../library/Test.QuickCheck.md)'s: a function is
  tested with a hundred random arguments, and those that make it fail are shrunk; a property
  without arguments, as `popNew`, is an example, and is tested once.
- **What only helps the tests** and gives a `Property` too is left out of what the module
  exports: `module QueueTest (sameOrder, popNew, sizeKept) where`. A value that cannot be tested
  (it works at any type, or takes one without `Arbitrary` or `Show`) fails, and says what to
  do; the others are tested.
- **A test of actions** gives its result from `IO` with `ioProperty`:
  `saved s = ioProperty (do ...; pure (got === s))`. It runs in its file's directory, as in Go,
  so that it finds the files next to it, with nothing on its standard input. What it prints is
  shown before its line.
- **What a program's `Main` has cannot be tested,** since a test is a program with a `main` of
  its own: what is worth testing goes in modules, which both import.
- **Which tests:** the `*Test.hgo` files under the current directory, or under the directories
  given, or the files given. As with `go test ./...`, a directory whose name starts with `.` or
  `_`, `testdata`, `vendor`, and one with a `go.mod` of its own are not looked in. `-run REGEX`
  runs only the tests whose name, as it is shown, matches (Go's `regexp`), `-tests N` gives N
  cases instead of a hundred, and `-seed N` repeats a run. Each test draws from the seed alone,
  so what `repeat it` says finds the same failure whatever else runs.
- **The exit status is 1** if a test fails, gives up (`==>` discards nearly every case) or a
  file does not compile, and 0 otherwise.

Modules are looked for as by `hago run` (`-i`, `HAGO_PATH`, packages), and the tests are built in
the same Go module, without writing their Go there. The files that take their modules from one
directory are compiled as one program: ten take little more than one. Each file runs in a
process of its own, one after the other. A test that ends its process (`exitWith`, a stack that
overflows, a thread that fails) fails, and the ones after it run in another. If the program does
not compile, or a value at the top of a module fails when it starts, its files are tested in two
programs, and so on, so that only the file with the fault is lost. A test that never ends is
stopped with Ctrl-C: there is no time limit.

### Models

A random case seldom has the one order of things that breaks a protocol or a lock.
[`Test.Model`](../library/Test.Model.md) goes through all of them: a model is a state to start
in, the steps that can be taken from each state, and a rule that every state must keep. Here are
two threads that add one to a counter, each by reading it and then writing it back:

```haskell
-- CounterTest.hgo
module CounterTest where

import Test.Model
import Test.QuickCheck

data Thread = Ready | Read Int | Done
  deriving (Eq, Ord, Show)

data Event = AReads | AWrites | BReads | BWrites
  deriving Show

-- The counter, and where each thread is.
counter :: Model (Int, Thread, Thread) Event
counter = Model
  { start = (0, Ready, Ready)
  , steps = \(n, a, b) ->
      [(AReads, (n, Read n, b)) | a == Ready]
        ++ [(AWrites, (seen + 1, Done, b)) | Read seen <- [a]]
        ++ [(BReads, (n, a, Read n)) | b == Ready]
        ++ [(BWrites, (seen + 1, a, Done)) | Read seen <- [b]]
  , holds = \(n, a, b) -> n == 2 || a /= Done || b /= Done
  }

bothCount :: Property
bothCount = always counter
```

```console
$ hago test
FAIL CounterTest.bothCount   CounterTest.hgo:26
     *** Failed! Falsified (after 1 test):
     start: (0,Ready,Ready)
     AReads: (0,Read 0,Ready)
     BReads: (0,Read 0,Read 0)
     AWrites: (1,Done,Read 0)
     BWrites: (1,Done,Done)
     repeat it: hago test -seed 734950266 -run CounterTest.bothCount CounterTest.hgo
1 of 1 failed
```

- **What it shows is one of the shortest ways to break the rule,** since it looks at the nearest
  states first. There is nothing to shrink.
- **A rule that holds is proved for the model,** and not only for a hundred cases. That the
  program does what the model says is another matter: when the steps call the program's own
  functions, as `apply order event`, it is the program that is explored.
- **States are compared, and kept in a set,** so their type needs `Ord`. `always` looks at a
  million at most and fails if there are more: keep a model small (two threads, three orders),
  or give `explore` another limit. `explore` gives what it found as a value: how many states, or
  the steps.

### A disk and a clock for tests

What a program does when the disk is full, or at midnight, is hard to try with a real disk and a
real clock. So the part worth testing does not name `IO`: it asks for a class with the few things
it needs of the world, and `IO` is one of its instances.

```haskell
-- Journal.hgo
module Journal where

import Data.Time (Time, getCurrentTime, iso8601)
import System.Directory (renameFile)

-- What the journal needs of the world, and nothing else.
class Monad m => World m where
  now :: m Time
  load :: String -> m (Either IOError String)
  save :: String -> String -> m (Either IOError ())
  rename :: String -> String -> m (Either IOError ())

instance World IO where
  now = getCurrentTime
  load = readFile
  save = writeFile
  rename = renameFile

-- Adds a line to the journal, with the time.
note :: World m => String -> m (Either IOError ())
note text = do
  time <- now
  old <- load "journal"
  let add before = save "journal" (before ++ iso8601 time ++ " " ++ text ++ "\n")
  case old of
    Right before -> add before
    Left e | e.kind == NotFound -> add ""
    Left e -> pure (Left e)
```

The test has another instance: a disk that is a `Map`, with room for so many writes, and a clock
that is stopped, in a `State`. It fails when it is told to, and nothing is left to clean:

```haskell
-- JournalTest.hgo
module JournalTest (startsOne, losesNothing) where

import Control.Monad.State
import qualified Data.Map as Map
import Data.Map (Map)
import qualified Data.String as S
import Data.Time (fromUnix, utc)
import Journal
import Test.QuickCheck

-- A disk in memory, which is full after so many writes, and a clock that is stopped.
data Fake = Fake {files :: Map String String, room :: Int}

instance World (State Fake) where
  now = pure (utc (fromUnix 0))
  load path = gets (\d -> maybe (Left (IOError NotFound path "no such file")) Right (Map.lookup path d.files))
  save path text = do
    d <- get
    if d.room > 0
      then Right () <$ put (Fake (Map.insert path text d.files) (d.room - 1))
      -- As a real one, it leaves the file cut.
      else Left (IOError OtherError path "disk full") <$ put (Fake (Map.insert path "" d.files) 0)
  rename from to = do
    d <- get
    case Map.lookup from d.files of
      Nothing -> pure (Left (IOError NotFound from "no such file"))
      Just text -> Right () <$ put (d {files = Map.insert to text (Map.delete from d.files)})

-- What the journal has after a note, given what it had.
after :: Map String String -> Int -> Maybe String
after files room = Map.lookup "journal" (execState (note "hello") (Fake files room)).files

startsOne :: Property
startsOne = after Map.empty 9 === Just "1970-01-01T00:00:00Z hello\n"

-- Whichever write fails, what the journal had is still there.
losesNothing :: NonNegative Int -> Property
losesNothing (NonNegative room) = fmap (S.take 4) (after (Map.fromList [("journal", "old\n")]) room) === Just "old\n"
```

```console
$ hago test
ok   JournalTest.startsOne      1 test
FAIL JournalTest.losesNothing   JournalTest.hgo:39
     *** Failed! Falsified (after 1 test):
     NonNegative {getNonNegative = 0}
     Just "" /= Just "old\n"
     repeat it: hago test -seed 734950266 -run JournalTest.losesNothing JournalTest.hgo
1 of 2 failed
```

A full disk loses the whole journal, since writing a file starts by emptying it. The way out is to
write another file, and to give it the journal's name once it is whole:

```haskell
  let add before = do
        saved <- save "journal.new" (before ++ iso8601 time ++ " " ++ text ++ "\n")
        either (pure . Left) (\_ -> rename "journal.new" "journal") saved
```

With it both tests pass.

- **The class says what the function can do.** `note` can read and write files and ask for the
  time, and its type says that it does nothing else. A class with the four things that a module
  needs is better than one for the whole program, whose fake would have to do everything.
- **It costs nothing when the program runs:** `note` is [specialised](03-type-classes.md#how-they-compile)
  to `IO`, and calls Go's functions with no class in between.
- **A fake is only as good as what it copies.** This one cuts the file when a write fails because
  a real disk does; one that left it whole would have hidden the bug. What the program does with
  the real disk is for a test with `ioProperty` and `withSystemTempDirectory`.
- **Where there is little to go wrong, there is no need for it.** A function that takes the time as
  an argument is simpler than one that asks for it, and what computes without touching the world
  needs no fake.

## Editors

`hago lsp` is what an editor talks to, by the Language Server Protocol. An editor starts it, so there
is nothing to run, nor anything to install besides `hago`. With it, an editor has:

- **The errors** of what is being typed, in the open files and in the modules they import, without
  saving them.
- **What a name is:** its type, the one it has in that place, and the comment that its definition has.
- **Where it is defined:** in the same file, in another module, or in the library, whose source opens.
- **What can be written:** first what has the type that is missing there, and then the rest. After a
  dot, the fields of what is before it; after `import`, the modules, and what each one exports.
- **Changes ready to make:** the import that is missing, the name that was meant, and the signature
  of a definition that has none.
- The layout of `hago fmt`, and the outline of a file.

While there is an error, all of this goes on with what is known of the rest of the file.

[`editors/vscode`](https://github.com/Ragnagrok/hago/tree/main/editors/vscode) is the VS Code
extension, plain JavaScript that installs from the folder (see [its
README](https://github.com/Ragnagrok/hago/blob/main/editors/vscode/README.md)): all of that, and
highlighting, comments, brackets and indentation for `.hgo` files. For Neovim, Helix and Emacs,
[`editors`](https://github.com/Ragnagrok/hago/blob/main/editors/README.md) has the lines that their
configuration needs. The TextMate grammar,
[`editors/vscode/syntaxes/hago.tmLanguage.json`](https://github.com/Ragnagrok/hago/blob/main/editors/vscode/syntaxes/hago.tmLanguage.json),
knows Hago's own forms (`foreign import go` with its `type` and `embed`, `Lazy`, `p.name`), and
other tools that read TextMate grammars can use it too.

## Agents

[`AGENTS.md`](https://github.com/Ragnagrok/hago/blob/main/AGENTS.md) is what an agent needs to
write Hago: the commands, what is not as in Haskell, and a program with its test. For Claude Code
there is a plugin with it and with a skill, the steps that take the fewest turns and a project of
four modules to copy from, which it loads by itself when a task is in Hago. It is installed once,
for every project:

```
/plugin install hago --marketplace Ragnagrok/hago
```

## The REPL

```repl
hago> :t pure 3
pure 3 :: (Applicative f, Num a) => f a
hago> let double x = x + x
hago> double 2.5
5.0
hago> :load repl/Shapes.hgo
loaded repl/Shapes.hgo
hago> area (Rect 2.0 5.0)
10.0
hago> name <- getLine
Ada
hago> "hello, " ++ name
"hello, Ada"
```

`hago repl` keeps what you define (functions, `data`, classes, instances, imports) in a module and
type checks it as you go. An expression is compiled with that module into a small program that
prints it, or runs it if it is an action, and Go runs it: about a third of a second each. `:type`
shows the type with its constraints, in the order [type
arguments](03-type-classes.md#type-arguments) are given in, `:load` brings in a file's definitions
(and its `main`), which a definition at the prompt replaces, and `:{ ... :}` spans several lines.
`:info` says what a name is (a type and its instances, a class and its methods), `:browse` lists
what a module exports, and `:help` lists the commands. A line can be edited, the history is kept
between sessions (in `~/.local/state/hago/history`, searched with Ctrl-R), Tab completes a
command, a file after `:load` or a name in scope, and Ctrl-C stops what runs without leaving the
REPL. A line that is only a comment is skipped.

Without a terminal on its input, the REPL echoes each line after the prompt, so its output is a
transcript: `check.sh` replays the sessions in
[`repl/`](https://github.com/Ragnagrok/hago/tree/main/repl). An action that reads standard input
reads the lines after it, which the transcript shows after `stdin> ` (and which a session in
[`repl/`](https://github.com/Ragnagrok/hago/tree/main/repl) gives the same way):

```repl
hago> name <- getLine
stdin> Ada
hago> "hello, " ++ name
"hello, Ada"
```

The REPL and the program it runs read that input a byte at a time, so neither takes a line
meant for the other.

A definition typed again replaces the old one, and what uses it is checked again with the new
one, as editing a file would. When a type is defined again and something before it does not fit
the new one (a function whose `case` lacks the new constructor, a value kept from an action),
everything before keeps the old type, as GHCi does: it goes to a module of its own, and the
prompt shows the old type by that module's name.

```repl
hago> data Point = Point Int Int deriving (Show, Read)
hago> norm (Point x y) = abs x + abs y
hago> data Point = Point Double Double deriving Show
<interactive>: norm keeps the Point defined before, now Interactive1.Point
hago> :t norm
norm :: Interactive1.Point -> Int
```

`pattern <- action` runs the action once and keeps what the pattern binds for the next lines.
Every line is a program of its own, so a value cannot stay in memory: it is kept as the text
`show` gives, in a definition that reads it back with `read` at the type it had. That needs Show
and Read, which the library's types have (`Map`, `Set`, `Seq`, `Vector`, `Rational`, `Int8` to
`Word64`, `Down`); an MVar, a function, an action or a Go value cannot be kept, and the REPL says
so before running anything. The action is never run again: the next lines see the value, not
the action. A type the action leaves open (`xs <- pure []`) has to be given.

The REPL builds what it evaluates in the Go module of the file loaded, or of the current
directory before one is, as `hago run` does, so it can run code that calls the module's own Go
packages and those its `go.mod` requires, a [package](08-modules-and-packages.md#packages)'s Go
code included, and it writes nothing there either. `:load` and `:reload` read the `go.mod`
again, so a package you `go get` in another terminal is found.

## The examples

The [`examples/`](https://github.com/Ragnagrok/hago/tree/main/examples) folder has lazy lists,
ADTs with pattern matching and guards, type classes, monads (State, Maybe, Either, lists,
reader, writer, Traversable), monad transformers, modules, records, newtypes, tuples, ranges,
list comprehensions, calls to Go, files, and loops.
[`examples/json.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/json.hgo) is a bigger
program: a JSON parser with errors that say where and what was expected (the library's
`Text.Parser`, Parsec-style combinators) and a pretty printer (`Text.Pretty`, Wadler's, in
Lindig's strict form); given a file (`hago run examples/json.hgo FILE`), it pretty prints it, as
`jq .` does (a program that only needs JSON has it in the library,
[`Data.Json`](09-the-standard-library.md#json)). Each example has an `.out` file with its expected output. The
[`rejected/`](https://github.com/Ragnagrok/hago/tree/main/rejected) folder has programs the type
checker must refuse, each with the error it expects.

An error says where it is, quotes the line and marks the place:

```
rejected/mismatch.hgo:3:18: in main: type mismatch: expected String, got Int
  |
3 | main = putStrLn (length [1, 2, 3])
  |                  ^^^^^^
```
