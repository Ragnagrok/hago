# Progress

The developer log: what was done, in the order it was done, and how to check it. Update it in
the same commit as the work it describes. What users see of the state of the language (what
there is, what is next, and what is left out on purpose) is in [docs/status.md](docs/status.md),
and is updated in the same commit too; the guide, in [docs/guide](docs/guide/01-the-idea.md),
says how each thing works.

## Open

What is next is listed in [docs/status.md](docs/status.md). What only matters to whoever works
on it:

- **Lists of records against GHC:** 0.17 s against GHC's 0.19 s, or 0.18 s against 0.13 s when
  each step is forced. The entry "Lists left nested are computed in a loop" says what was
  changed, what was tried and not kept, and that what is left is Go's allocator.

## Done

The first commits, before this log was kept:

| Commit | What |
| --- | --- |
| `27d8225` | Lexer with layout, parser, Hindley-Milner, typed core, Go generation; `~` lazy fields and `Lazy a`; `foreign import go` |
| `04214a5` | Type classes, `deriving (Eq, Ord, Show)`, `Double`, overloaded literals with defaulting |
| `876043a` | Fixed class hierarchy (AMP, Semigroup ⊂ Monoid, MonadFail, Foldable/Traversable, no partial functions); constructor classes; trampolined IO; `MonadRec`/`tailRecM` |
| `3c4a49f` | Full specialisation: no dictionaries at run time |
| `0f2c254` | Monad transformers (data types with higher-kinded parameters, one Go type per instantiation); patterns in `do` |
| `dde8eb2` | Errors with file:line:column |
| `12b2c00` | Modules: exports, abstract types, qualified and hiding imports |
| `7920e46` | Records without Haskell's mistakes, free newtypes, type synonyms, list comprehensions, `deriving Functor/Foldable/Traversable` |

Then the language, from easiest to hardest, which is the order the pieces were taken in.

- [x] **Errors quote the source.** The line and a mark under the place, after file:line:column.
- [x] **Re-exports.** `module M` and imported names in an export list.
- [x] **Tuples up to fifteen.** Eq, Ord and Show for every size, `(,,)` as a function, `zip3`
      family; a bigger tuple is an error that suggests a record. Fixed on the way: a chain of `++`
      on strings took exponential time to compile.
- [x] **`Enum` and `Bounded`.** Total (`toEnum`, `succ`, `pred` return `Maybe`), all four range
      forms, instances for `Int`, `Char`, `Bool`, `Ordering`, `()`, `Bounded` tuples, `deriving
      (Enum, Bounded)`. No `Enum Double`, on purpose.
- [x] **Type-changing record updates.** `b { item = "x" }` from `Box Int` to `Box String`, with
      Haskell 98's rule. Fixed on the way: `case` on a constructor application made invalid Go.
- [x] **`Read`.** `read :: Read a => String -> Maybe a`; instances for numbers, `Char`, `String`,
      `Bool`, `()`, lists, tuples, `Maybe`, `Either`, `Ordering`, and `deriving Read` (records too).
      On the way: pattern bindings (`let (a, b) = e`), literals with exponents, `span`, `break`,
      `isSpace` and friends.
- [x] **Share polymorphic top-level values.** A polymorphic value is a template, one shared Go
      variable per concrete instantiation (5.2 s → 0.9 s on a 50-use benchmark). Still recomputed
      when used inside a generic function at its type variable. Fixed on the way: values are
      initialised in dependency order, functions included.
- [x] **Polymorphic local functions.** Generalised in the type checker, in context (so captured
      variables keep their real types, `Lazy` included), then lifted to the top with the local
      variables they use as parameters; constraints on their own variables become theirs. Values,
      and functions constrained on the outer function's types, stay monomorphic.
- [x] **Less visible `Lazy`.** A type variable never stands for `Lazy t`: a function with `Lazy`
      parameters passed where a plain one is expected takes plain arguments (`liftA2 (:)`,
      `map (False &&)`), and `f $ x` is `f x`. Fixed on the way: `foldr (+) 0 xs` and
      `foldr id` were rejected with an infinite type.
- [x] **Multi-parameter classes with functional dependencies.** `class Monad m => MonadState s m | m -> s`:
      the parameter on the left chooses the instance and fixes the others, also while checking
      (after `n <- get`, `n`'s type is known). `get`, `put` and `throwError` work through any
      stack without `lift`; `examples/transformers.hgo` runs one machine on two stacks. One
      dependency, from one parameter to all the others, is required. On the way: code generation
      lost its run-time dictionaries, which specialisation had made unreachable.
- [x] **Stack-safe pure monads.** A standard library compiled into hago: `Control.Monad.State`,
      `Reader`, `Except` and `Trans`, mtl style, over `Data.Functor.Identity`, which is
      trampolined like IO. Ten million steps in `State` run in 10 MB; a hand-written
      `s -> (a, s)` monad still needs `tailRecM` (Go has no tail calls).
- [x] **Separate compilation.** Each module is renamed and type checked on its own, with what its
      imports give it and nothing else, and the result (every type resolved) is cached under a
      key of the compiler, its source and its imports' keys. Specialisation and code generation
      still see the whole program, and now start from `main`: hello world went from 124 KB of Go
      to 5 KB. Compiling an example: 0.35 s cold, 0.15–0.25 s warm.

- [x] **A real program: JSON.** `examples/json.hgo`, a JSON parser on Parsec-style combinators
      (`Text.Parser`, errors with the place and everything expected there) and Wadler's pretty
      printer in Lindig's strict form (`Text.Pretty`). It found, and these are fixed: `'\b'`,
      `'\f'` and `'\x41'` were not escapes; a `where` in the column of a `case`'s alternatives
      was a syntax error; values defined in terms of each other compiled to nil or to wrong
      numbers (`x = y + 1; y = x + 1` printed 1), and now functions among them are computed on
      their first call and the rest are rejected; thunks cost seven allocations
      (`sync.OnceValue`), now two; there was no way to read a file, standard input or the
      arguments (`readFile`, `writeFile`, `getContents`, `System.Environment`), nor to read a
      `String` without unpacking it (`Data.String`). 3.7 MB of JSON: 10.3 s and 1.1 GB at first,
      3.5 s and 140 MB now; `jq .` takes 0.13 s.

- [x] **A REPL.** `hago repl`, for the book (`Ragnagrok/hago-book`), whose sessions it checks:
      definitions accumulate in a module checked as it grows, an expression becomes a program
      that prints or runs it, `:type` shows constraints (the expression typed is generalised
      even as a plain value), `:load` and `:{ :}`. A transcript without a terminal; `repl/`
      sessions are replayed by `check.sh`. The driver compiles modules given as text.

- [x] **Values from actions at the prompt, `:info`, `:browse`.** `pattern <- action` runs the
      action once and keeps what a variable, tuple, `@` or constructor pattern binds: the
      program that runs it also writes `show` of each value (checked to `read` back), and each
      becomes a definition `x :: T; x = read "..."` with the type the action gave it, so
      `:type` sees it. A value without Show and Read (an MVar, a function, an action, a Go
      value), a type left open, or a refutable pattern is refused before anything runs, with
      why and what to do instead; the action is never run again. Other ways to carry a value
      were weighed: replaying the action is wrong (`getLine`, `forkIO`); one long-lived Go
      process cannot load the next line's code (Go has no eval, and `plugin` cannot share a
      runtime's state across builds); serialising Go values (gob) would carry a few more types
      (a `Map` has Show but no Read) but none of those that matter (MVars, functions,
      goroutines) and needs a decoder for every type. Show and Read is the text the language
      already round-trips. `:info` gives a value's type, or a type's or class's declaration
      and instances; `:browse M` what M exports; `:help` lists them.
- [x] **What the REPL still cannot do** (2026-12-04). Four things, three done:
      - **Line editing,** with haskeline instead of `rlwrap`: the history kept in
        `~/.local/state/hago/history` (Ctrl-R searches it), Tab completing a command, a file
        after `:load` or a name in scope (the Prelude's, the compiler's own such as `putStrLn`,
        each import's as it is imported, the session's), Ctrl-C stopping what runs or what is
        typed without leaving. Only the shared `libtinfo.so.6` is installed here, not the one
        GHC's haskeline links against, so `cabal.project` builds haskeline without terminfo:
        nothing to install anywhere, and a line longer than the terminal scrolls instead of
        wrapping. A line that is only a comment is skipped.
      - **Standard input without a terminal.** The REPL read its input through a Handle, which
        reads ahead (even with `NoBuffering`), so an action found nothing. Now the REPL reads its
        lines from file descriptor 0 a byte at a time, and the program, told by
        `HAGO_REPL_INPUT`, reads its own the same way (`rt_replInput`) and writes each one after
        `stdin> `, so the transcript shows it and `check.sh` feeds it back (`repl/stdin.txt`).
        The book's checker needs the same: `stdin> ` among the prefixes it types.
      - **A type defined again.** It did not forget the values kept of it: it refused the new
        type when anything before used a constructor the new one lacks. Now the new definition
        replaces the old one when everything still type checks, as editing a file would;
        otherwise (or when a value kept from an action has the type, read at the old one)
        everything typed before goes to a module of its own, `Interactive1`, `Interactive2`...,
        which the next ones import hiding what was defined again, as GHCi's `Ghci1`. The prompt
        says what keeps the old type and shows it as `Interactive1.Point`; a type mismatch
        between two types of the same name writes them qualified, in any program. For this,
        `hiding (C)` now hides a constructor `C` too, as the Report says
        (`rejected/hiding-constructor.hgo`). `repl/redefine.txt`.
      - **A value without Show and Read** still cannot be kept: every line is a program of its
        own (see the item above for why). What can be kept grew instead: `Read` for `Map`,
        `Set`, `Seq`, `Vector`, `Rational`, `Int8` to `Word64` and `Down`, reading what `show`
        writes and refusing what is out of range (`examples/read-library.hgo`); and a kept
        value's type is written as the session spells it (`Map.Map` when imported qualified),
        which failed before.
- [x] **Several compilers at once could break each other** (`Map.!: given key is not an element
      in the map` in the book's checker, which runs a `hago repl` per chapter): every writer of
      a module's interface used the same temporary file, so after a new build, with every
      chapter compiling the Prelude at once, one truncated the file another was writing and
      renaming, and a reader could decode the zeros in it as an interface with things missing.
      Each writer has a temporary file of its own now. 40 compilations started together on an
      empty cache failed 5 times in 1,680 before, and none in 3,600 after.
- [x] **The imports come first,** as in Haskell (2026-12-04): an import after a declaration
      compiled, and is a syntax error now that says to move it up.
      `rejected/import-after-declaration.hgo`. The REPL still takes one at any time.
- [x] **Syntax errors say where and what is missing** (2026-12-04). The end of the input had
      no place (the layout's closing braces were at 0:0), so an error there had none, and the
      REPL could not quote it; an operator with nothing after it was reported at the operator,
      as its operand was tried and given up; a bracket that closed nothing printed Parsec's
      `Token {tokLine = ...}`; and the expected tokens listed everything that could continue an
      expression. Now the lexer ends with a token right after the last one, where the blocks
      still open close; the layout's braces and semicolons are tokens of their own, "a new
      line" and "the end of a block", apart from written ones; an error at one of them is shown
      right after the token before it, at the end of its line; after an operator its operand
      is due; a signature is committed to after its `::`; what may continue an expression, a
      type or a pattern is left out of what was expected, and the rest is named as "an
      expression", "a type", "a pattern", "a condition", "a constructor", "a declaration".
      Hints for the common mistakes: a bracket not closed (quoting where it opens, with no
      line and column, which the REPL's module would not match), a line indented left of the
      one before, a `where` at the left margin, a top-level `let`, `=>` for `->`, an `if`
      without `else`, a `let` without `in`, a type or class named in lowercase, a class's
      definitions without `where`. In the REPL, an error in `let x = ...` pointed four columns
      left of its place, and now quotes the line as typed. And an instance that leaves out a
      method with no default, or every method of a group whose defaults use each other
      (`show` and `showsPrec`: an instance of `Show` whose `show` was at the left margin
      printed forever), is an error, with a hint when the module defines the missing method
      at the top. `rejected/syntax-*.hgo`, `rejected/instance-*.hgo`, `repl/session.txt`.
- [x] **The book caught up with the compiler's messages and syntax:** `3 * -2` is no longer a
      syntax error (chapter 2's first error is now `2 + * 3`), a lazy field is `Lazy T` (chapter
      7), files give an `Either IOError` (chapter 12), and the transcripts show the newer
      messages. Reading them again found three faults of the compiler's, fixed: the REPL's
      `print` showed in errors as "the first argument of print" (it is `hagoPrint` now, left
      out as `hagoIO` is); `addThree 1 2 3.5` got the hint about `/`, and a literal with a
      decimal point has a hint of its own now; and the hint on guards broke into a short line,
      and is one sentence now, the advice first.
- [x] **A name hidden from the Prelude was still found:** the Prelude's names are unqualified
      inside the compiler, and a name not in scope resolved to itself, so `import Prelude hiding
      (Just)` then `Just 3` compiled, and an import list of the Prelude limited nothing. Now a
      name the Prelude exports and its import leaves out is not in scope, and the Prelude exports
      the compiler's own names (`Int`, `True`, `putStrLn`, `error`, `ord`...) too, documented in
      its reference; `Data.Char` re-exports its `ord` and `chr`.

- [x] **`Integer`, and what the book's first chapters use.** Any size, a `*big.Int` never
      modified; literals past `Int` are read from their digits; `toInteger` is a method of
      `Integral`. Also `last` and `init` (with `Maybe`), `words`, `lines`, `notElem`, `scanl`,
      `scanr`, `scanl1`, `scanr1`, `until`, `lcm`, `logBase`.

- [x] **`++` has an honest type.** It was a built-in `a -> Lazy a -> a` that failed at run time
      on anything but lists and Strings (`1 ++ 2` compiled); now it is
      `Semigroup a => a -> Lazy a -> a`. Using a `String` as a list says that it is not one, and
      how to convert.

- [x] **Errors at the operator.** An operator's application is located at the operator, so a
      constraint it raises (`Fractional Int` for `/`, `Eq` on functions for `==`) is reported
      there instead of at the start of the definition, or nowhere.

- [x] **Pattern matches cover every value.** Clauses, `case`, lambdas, pattern bindings and
      `p <- e` in `do` are checked (Maranget's usefulness, reduced to finding one uncovered
      value), and the error shows it. Guards count only if the last is `otherwise` or `True`.
      Found by the book's chapter 4: `describe 3` compiled and failed at run time.
- [x] **Local bindings where they are needed.** A `let` or `where` binding used by some
      branches moves into them, and an unused one is dropped (`Hago/Sink.hs`), so a `where`
      under guards does not fail before the guard that protects it. Also from chapter 4.

- [x] **Failures without Go's traces.** A program that fails (`error`, a division by zero, a
      stack overflow at the prompt) prints `error: ...` and exits with 1, instead of a panic
      with the trace of every goroutine. `hago run FILE ARGS...` passes arguments.

- [x] **`Data.List`, `Data.Char`, `Data.Ord`, `Data.Map`, `Data.Set`,** for the book's chapter on
      modules. Maps and sets are weight-balanced trees, as in containers; nothing partial
      (`!?` instead of `!`, `maximumBy` returns `Maybe`). `intercalate` joins any `Monoid`.
      A million inserts, half a million deletes and lookups took 2.6 s and 590 MB at first
      (see below for now).

- [x] **What the book's chapter on types needed.** `:kind` at the prompt; constructors that
      are operators take applied types on both sides (`a :+: Chain a`), and a derived `Show`
      writes them between their operands, at their declared precedence; a file loaded at the
      prompt shadows the Prelude, as it does in the file itself.

- [x] **Input and output for the book's chapter 9.** `interact`, `appendFile`, `System.IO` (the
      three standard handles under Haskell's names, `isEOF`), `System.Exit`, `getProgName`, and
      `System.Random` (SplitMix64; `HAGO_RANDOM_SEED` repeats a run). No handles on files yet:
      files are read and written whole.

- [x] **`Control.Applicative` (`ZipList`) and `Data.Monoid` (`First`, `Last`, `Min`, `Max`),** for
      the book's chapter 11.

- [x] **`Control.Monad`:** `foldM`, `replicateM`, `filterM`, `zipWithM`, `>=>`, `liftM2`, `ap`,
      `void`, and the Prelude's `when`, `forM_` and the rest, for the book's chapter 12.

- [x] **`Control.Monad.Writer`,** for the book's chapter 13.

Then, found by the JSON program:

- [x] **Data types without allocation, where their shape allows it.** One constructor: its
      struct, by value. A small sum that does not contain itself (up to eight words): one
      struct with a tag, by value. Two constructors, one without fields (lists, trees): a
      pointer, nil for the empty one. A `Lazy` is one pointer to a thunk instead of a closure
      over one, a suspension of a value that is already computed costs one allocation instead
      of three, and the Prelude's `&&` and `||` are Go's. Measured on one machine, each program
      three times, before and after:

      | Program | Before | After |
      | --- | --- | --- |
      | JSON, 3.7 MB, parse and pretty print | 3.6 s, 150 MB | 2.6 s, 145 MB |
      | `Data.Map`: 1M inserts, 500k deletes with `foldr`, lookups | 2.6 s, 570 MB | 1.65 s, 410 MB |
      | the same, deleting with `foldl` | 2.5 s, 220 MB | 1.45 s, 170 MB |
      | `data Meters = Meters Double`, 50M additions | 0.38 s, 10 MB | 0.02 s, 4 MB |

      Most of what is left is Go's garbage collector (half of the CPU time in both). The
      `foldr` version's extra memory is the stack: `foldr` with a strict function recurses
      500k deep.
- [x] **A parser's reply without allocation.** Not by overlapping `Ok`'s and `Failed`'s fields
      (Go has no unions), but by needing fewer: `Reply (Maybe a) String [String]`, one
      constructor of seven words, kept by value. Whether a parser consumed input is whether what
      it left is what it was given (both are suffixes of the input, so `/=` is immediate), and
      the line and column of an error are counted from the input only when `parse` returns it,
      so the parser carries no position. `liftA2`, `*>` and `<*` run both parsers directly
      instead of through `>>=`, which made a parser on every run.
- [x] **Runs of characters in one step.** `Data.String.span`, `break`, `takeWhile`,
      `dropWhile` (slices, found by one Go loop) and `stripSuffix`; `takeWhileP` and
      `takeWhile1P` in `Text.Parser`, which name what was expected where the run stops, as
      `many (satisfy f <?> name)` did, and `match`, what a parser consumed, as a slice.
- [x] **The JSON benchmark, measured with pprof and taken from 1.86 s to 0.32 s.** The input is
      `bench/json-input.go`'s, always the same (3.7 MB of records, with escapes, characters
      outside ASCII, numbers of every form, nesting); `examples/json.hgo FILE` pretty prints a
      file. Each change measured on its own, on an i7-12700K pinned to its performance cores, the
      median of nine runs, all in one interleaved round:

      | Change | Time | CPU | Peak memory |
      | --- | --- | --- | --- |
      | before | 1.86 s | 5.6 s | 98 MB |
      | the reply by value; `liftA2`, `*>`, `<*` without `>>=` (library) | 1.00 s | 3.2 s | 97 MB |
      | runs: white space, the characters of a string, digits (library) | 0.85 s | 2.8 s | 113 MB |
      | `quote` by runs, instead of a `String` per character (library) | 0.60 s | 1.7 s | 87 MB |
      | `null` a method of `Foldable`, without `foldr`'s suspension for lists (Prelude) | 0.53 s | 1.5 s | 84 MB |
      | the pretty printer's stack a type of its own, not a list of triples (library) | 0.51 s | 1.4 s | 89 MB |
      | a list cell and the thunk of its tail in one allocation (compiler) | 0.47 s | 1.3 s | 82 MB |
      | what a parser expects made once, with the parser (library) | 0.43 s | 1.2 s | 83 MB |
      | a number as the slice it matched; the document at hand apart from the printer's stack; documents joined without lists; a string without escapes quoted at once (library) | 0.32 s | 0.8 s | 82 MB |
      | `jq .` | 0.09 s | 0.1 s | 28 MB |

      pprof showed the garbage collector at more than half of the CPU time at first, from 2.2 GB
      allocated (a reply per step, a thunk per list cell, a `String` per character quoted); now
      270 MB. What is left is mostly the pretty printer's documents and lists of pieces, and
      merging what is expected at a choice (`e1 ++ e2`, 10%). On the way, the compiler counted a
      field of a type that contains itself as too big to keep by value, so a record with a `Map`
      or a tree in it was an interface; it now counts as the pointer or interface it is. The
      README's Performance programs were measured before and after on the same machine: the
      lazy list pipeline went from 0.23 s to 0.21 s, the rest did not change.

      **`debug.SetGCPercent(200)` was measured and left out.** It took a third of the CPU and an
      eighth of the time off JSON (0.49 s → 0.43 s) and `Data.Map` (1.30 s → 1.09 s), for half
      again as much memory at the peak (86 → 129 MB, 94 → 145 MB), but made the small IO loops
      up to twice as slow (`mapM_` 0.08 → 0.12 s, the recursive loop 0.09 → 0.17 s, a few KB
      alive in both). Go's default stays; `GOGC=200` can be given to one program.
- [x] **`Text.Parser` and `Text.Pretty` belong in the library** (decided 2026-12-07): with no
      package manager, a program that parses something would have to copy them. They moved
      from `examples/` to `lib/`, with what Parsec and Wadler-Leijen programs use most:
      `try` (whose error is at the place the alternative began, labelled), `lookAhead`,
      `notFollowedBy`, `choice`, `manyTill`, `sepEndBy`, `endBy`, `skipSome`, `chainl1`,
      `chainr1`, `anyChar`, `digit`, `letter` and the like, `Show` for `ParseError`; and
      `<+>`, `vsep`, `sep`, `hcat`, `vcat`, `cat`, `softline`, `softbreak`, `enclose`,
      `parens`, `brackets`, `braces`. `examples/parsing.hgo` uses them.
- [x] **`Text.Parser` against Parsec and megaparsec** (asked by the user, 2026-12-07):
      `bench/parsec/`, the same grammars on GHC 9.12 `-O2` and `Data.Text`. JSON: 0.10 s
      against 0.21 s (megaparsec) and 0.53 s (Parsec). Expressions with `let`, `chainl1`,
      `chainr1`, `try` and `notFollowedBy`: first 1.01 s against 0.92 s and 1.47 s; the
      profile showed two things, both fixed. `chainl1` and `chainr1` made a parser for each
      operator (through `>>=` and `<|>`), and are loops now, as `many` is (0.95 → 0.84 s of
      parsing). And `read` at `Int` took a quarter of the time: it unpacked the `String` and
      lexed it twice. `Read` has a method with a default, `readWhole`, which `read` is; the
      numbers' instances take a plain number (`rt_plainNumber`: sign, digits, fraction,
      exponent, spaces around) in one step, and anything else (parentheses) through
      `readsPrec`, to the same value. Now 0.51 s, against 0.75 s and 1.33 s with the GHC
      programs at their quickest (`L.decimal`, digits folded).

Then, concurrency (decided 2026-11-18), in this order:

- [x] **A runtime safe on several goroutines.** Two versions of the thunks: a program that uses
      concurrency gets ones with a lock, taken only to compute, and an atomic load once computed
      (2% slower on the lazy list benchmark); the others keep the ones without. The global
      random seed is stepped atomically, and standard input is read under a lock. A failure in
      any thread ends the program with `error:`. A deadlock is Go's one line
      (`all goroutines are asleep`), without the traces: the program starts itself again with
      `GOTRACEBACK=none`, which Go only reads at start.
- [x] **`Control.Concurrent`:** `forkIO` (no `ThreadId`: Go cannot kill a goroutine), MVars
      (a mutex and a condition, so `readMVar` is atomic), `threadDelay`, `yield`.
- [x] **`Control.Concurrent.Channel`:** Go's channels, with a buffer, `close`, `receive` giving
      `Nothing` once closed, and `select` over `onReceive`, `onSend` and `after`
      (`reflect.Select`).
- [x] **`Control.Concurrent.Async`:** `async`, `wait`, `poll`, `concurrently`, `race` (the loser
      runs to the end), `mapConcurrently`, `forConcurrently`.
- [x] **`Control.Parallel`:** `parMap`, on as many goroutines as processors (16 × `fib 32`:
      0.11 s → 0.02 s on 8).
      On the way: `foreign import go type` for Go types Hago only passes around, and polymorphic
      foreign imports, which call a generic Go function with its types given. The concurrent
      examples run under Go's race detector in `check.sh`, and `failing/` holds programs that
      must fail at run time with a given message.
- [x] **More of Go.** A foreign symbol that starts with a dot is a selector on the first
      argument (`".Query().Get"`), so fields and methods of Go types are reachable. A Hago
      function or action given to a Go function from outside the runtime becomes the Go
      function it expects (all arguments at once, the action run, `defer rt_failed()`), and
      turns on the concurrent runtime. A Go function that returns only an `error` is an
      `Either String ()`. `examples/http-server.hgo` serves pages with `net/http` and asks for
      several at once, under the race detector too; `examples/foreign-types.hgo` has the rest.
- [x] **Chapter 16 of hago-book, "Concurrency"** (first written as 15). On the way: `parMap` computes an element
      only as far as it is strict, so a list element gets only its first cell; the chapter says so.

Then, sequences (decided 2026-11-18): lists stay as they are, lazy cells for recursion,
patterns and sharing; two more kinds of sequence come from Go.

- [x] **Functions given to Go as Go functions of all their arguments.** A lambda, a known
      function, or one given some of its arguments becomes a direct Go function, without the
      curried closures that would allocate on every call.
- [x] **`Data.Vector`:** a Go slice Hago never changes, `Vector String` is Go's `[]string`
      (`foreign import go type "[]" Vector a`), so `strings.Split` returns one.
- [x] **`Data.Iter`:** Go's `iter.Seq`. The README's lazy list benchmark: 0.43 s, 10 MB with
      lists; 0.01 s, 4 MB with `Iter`; 0.01 s, 60 MB with a `Vector`. Not `Foldable`: `foldr`
      would need a lazy rest, which an `Iter` cannot give without running again or keeping
      what it computed (a list).
- [x] **Chapter 15 of hago-book, "Data structures":** lists, vectors, iterators, maps and sets,
      and when each fits.
- [x] **`do` over `Iter`, instead of ranges and comprehensions.** `Iter` is a `Monad`
      (`>>=` is `concatMap`, `pure` is `singleton`), an `Applicative`, an `Alternative` and a
      `MonadFail` (`empty`, `append`), and a `Semigroup` and `Monoid`, so `do` with `guard` is a
      comprehension that builds no list. Pythagorean triples up to 400 (10.7 million inner
      steps): 1.34 s as a list comprehension, 0.63 s as `do` over `Iter`, 0.03 s with
      `Iter.filter` for the last generator and the guard, all in ~10 MB. The `do` still
      allocates per value the `Iter` each step returns (`pure`, `guard`) and the closures over
      the bound variables. Comprehensions and ranges stay lists, on purpose: they are desugared
      by the parser, and to give an `Iter` they would need either GHC's monad comprehensions,
      which make every comprehension over a parameter of unknown type
      `(Monad m, Alternative m) => m a -> ...` (in inferred types, at the REPL's `:type`, and in
      errors), or a choice made by the type checker that most uses leave open (`length`,
      `sum`, `mapM_` take any `Foldable`), so it would need a defaulting rule of its own. A
      pattern that can fail on the left of `<-` is still rejected, for `Iter` as for lists.

Then, more of Go's library (decided 2026-11-18), the easy ones first:

- [x] **`Data.Ratio`** (`*big.Rat`), **`Data.String.Builder`**, **`Text.Regex`** (`regexp`),
      **`Data.Time`** (`time.Time`), **`Crypto.Hash`** and **`Data.Encoding`**,
      **`System.Process`** (`os/exec`), **`Network.HTTP`** (a client). The runtime has optional
      parts (`runtime/lib_*.go`), copied only into programs that call one of their functions,
      so a program that does not use them does not import `net/http` or `crypto`.
- [x] **Mutable structures in a monad.** `Data.IORef` (an atomic pointer to the value;
      `modifyIORef'` and `atomicModifyIORef'` are CAS loops), `Data.STRef`,
      `Data.Vector.Mutable` (`MVector s a` over a Go slice) and `Data.HashTable`
      (`HashTable s k v` over a Go map), and `Control.Monad.ST`. Decided on the way:
      - Vectors and tables are parameterised by a state, as in Haskell's vector
        (`IOVector = MVector RealWorld`), and their operations run in any `PrimMonad s m`
        (`class Monad m => PrimMonad s m | m -> s`, IO and `ST s`), so one function serves
        both; specialisation makes it free. References are two types, because an `IORef` must
        be atomic and an `STRef` need not. No `stToIO`: what ST makes has no lock.
      - `ST s a` is a newtype over `IO a`, in `Control.Monad.ST.Unsafe` (with `unsafeIOToST`
        and the class's methods); `runST` is `primRunIO`, as `runIdentity` is.
      - `runST` has its own rule in the type checker: its argument is checked against
        `ST s a` for a new rigid `s` (a type variable no program can write), which may appear
        neither in `a` nor in the types of the local variables in scope, after improvement by
        functional dependencies. Unapplied, `runST` is an error. The rigid variable becomes `()`
        once the module is checked (`closeUp`), since nothing at run time depends on it.
        `rejected/runst-*.hgo` hold the escapes.
      - An index out of range ends the program (`error: index out of range: 5, in a vector of
        length 5`, `failing/index-out-of-range.hgo`), as in Go and as a division by zero does;
        `readMaybe` is there for indices from outside. No `new` with undefined elements.
      - Keys are the instances of `Data.HashTable.Key`: `Int`, `Char`, `String`, `Bool`, `()`
        and tuples of keys up to four. Only `Data.HashTable` may give instances (the type
        checker rejects others), since a type kept as a pointer would be compared by identity.
        The Go table keeps its map as an `any` and asserts it to `map[K]V` in functions with
        `K comparable`: generated generic code declares its type parameters `any`, and
        a `Key k` constraint makes every call to those functions specialised to a concrete key.
      - A vector or table made in IO, in a program that has threads, has a mutex; one made in
        ST, or in a program without threads (`rt_concurrent` is a constant), has none.
        `examples/concurrent-mutable.hgo` runs under the race detector.
      Measured (one machine, noisy): the primes up to 1M, sieve on an `STVector` 0.26 s against
      1.65 s with the incremental `Data.Map` sieve; up to 10M, 2.3 s against 23 s (Go: 0.03 s).
      Frequencies of 1M numbers: `HashTable` in ST 0.33 s, `Data.Map` 1.0 s. Each operation is
      an IO action, some 60 ns; the sieve in IO takes 2 s, and 3.1 s in a program with threads.
- [x] **Keys that wrap keys.** A module may give `instance Key T` for its own `T` of one
      constructor with one field, a `newtype` or a `data` whose field is not `Lazy` (the two are
      erased the same way), when what `T` wraps is a key given the instance's context
      (`instance Key a => Key (Wrap a)`); erased, it is compared as what it wraps. One that
      contains itself, through other such types too, is not erased and is refused, and so is
      any other type (`examples/hashtable-wrapper-keys.hgo`, `rejected/hashtable-wrapper-*.hgo`,
      `rejected/hashtable-lazy-wrapper.hgo`).
- [x] **`PrimMonad` through the transformers.** `StateT`, `ReaderT`, `ExceptT` and `WriterT`
      are `PrimMonad p` when the monad under them is, so vectors and tables are used in
      `StateT Int IO` or `StateT Int (ST s)` without `lift` (`examples/mutable-transformers.hgo`;
      the Go is as fast as with `lift`). Two fixes in the checker on the way, both shown by a
      local `go :: StateT Int (ST s) Int` under `runST`: the improvement by dependencies follows
      the one instance a constraint can be into its context (`PrimMonad p (StateT Int (ST s))`
      fixes `p` to `s` only through `ST`'s instance), and runs before a local group is
      generalised; and generalising binds the variable each one stands for after solving, not
      the one before, which solving may have joined to an instance's fresh one (a variable was
      left that the specialiser called an ambiguous type constructor).
- [x] **Every mtl class through every transformer.** `MonadWriter` through `ReaderT` and
      `ExceptT`, `MonadReader` and `MonadError` through `WriterT`, and `MonadRec` for `WriterT`
      (`tailRecM` did not type-check in `Writer`), so `tell` works in `ReaderT r (WriterT w m)`
      and the README's "each class passes through the other transformers" is true
      (`examples/mtl.hgo`).
- [x] **Cheaper mutable loops.** Each read or write was an IO action allocated and run by the
      trampoline. Done by the compiler instead of the runtime: see "Actions run where they are
      made" below.

- [x] **Go 1.27.** A type kept by value whose struct refers to itself through its alias (a
      list of itself) made Go 1.27's type checker panic ("incomplete alias", go.dev/issue/78296):
      the struct now takes the type's name, and the constructor's is the alias. CI runs on Go
      1.25 and on the newest. The README asked for Go 1.21; iterators and generic aliases need
      1.24, and 1.25 is what is tested.
      The same panic came back (2026-12-28) with a type kept by a pointer that has a list of itself
      and is inside another, and with two that have each other: no declaration of a type names
      such an alias now, but the pointer it stands for (`examples/incomplete-alias.hgo`).

Then, performance (decided 2026-11-25): first the distance to Go, which was ten to seventy
times on the programs that use IO, ST or small library functions in loops, and only then
whether a second backend (C, with reference counting that reuses cells in place, as Koka and
Lean do) is worth its cost (Go's libraries, goroutines). Go is within one to three times of
Rust on most programs; GHC's generational collector does better than Go's on code that
allocates much and briefly (`Data.Map`, parsers), so those are where Hago has most to gain.

- [x] **Actions run where they are made, and small functions copied in.** Measured on the
      sieve to ten million on an `STVector`: 2.0 s, against 0.06 s for the same loop written in
      Go by hand inside the program, and 0.03 s for Go's own. Two parts:
      - **`Hago.Inline`**, after specialisation and newtypes: a function that is not recursive
        and whose body is small (16 nodes) is copied where it is called, and what that leaves
        is simplified (a suspension forced at once, a lambda applied at once, a `case` that
        only names its scrutinees). An argument goes into the body only if that computes the
        same thing at the same time: a variable or a literal anywhere; a value that cannot
        fail (a lambda, a suspension) where it is used once, not inside a lambda (a lambda
        anywhere it is used once); anything else, one per call, where it is used once,
        outside lambdas and `do` blocks. Otherwise the call stays (`failing/argument-before-action.hgo`).
        Names bound in a copied body are renamed (`x#n`), and the bindings are taken callees
        first, since specialisation adds its copies after their callers. Only an action or a
        body without `case`, `if` or `let` is copied, which in an expression would be a Go
        function called on the spot. `&&` and `||` stay Go's. The library's wrappers vanish:
        `when`, `unsafePrimIO`, ST's and IO's `>>=`, `pure` and `*>`, `read` and `write`.
      - **Run forms** (`genRun` in `Hago.CodeGen`): a function that returns an action also
        gets `hgrun_f`, a Go function that does what the action would and returns its result,
        and an action run as soon as it is made (a statement of a `do` block, the action a run
        form returns, `primBindIO` and `primThenIO`, `runST`) is generated as the statements
        that run it: a call to Go, a call to a run form, an `if`, a `case`, a `let`. Stack:
        a tail call to itself is a `for`; to a function outside its group of mutually
        recursive ones (and the functions around a local one), a direct call, so a chain of
        them is as long as the program has functions; to one inside it, or to an action whose
        source is not known, the trampoline, which keeps the loop flat from there on.
        `examples/io-loops.hgo` runs ten million steps of each kind in constant memory.
      On the way: a Go function's parameter declared `a -> b` was given a Go function of all
      the arguments when `b` was a function (`Iter.map (,)`), now of one, as declared; a self
      tail call in a local function whose parameters were not `_arg0...` assigned the wrong
      variables (renamed locals made it reachable); `rt_iterConcatMap` is not inlined by Go,
      whose copy of its loops over functions ran `do` over `Iter` with `Iter.filter` in 0.05 s
      instead of 0.03 s. The README's programs are now in `bench/`, and `bench/run.sh` times
      them with one compiler or several side by side. Before and after, on one machine, the
      median of nine runs, interleaved:

      | Program | Before | After |
      | --- | --- | --- |
      | sieve to 10M, `STVector` | 2.04 s, 24 MB | 0.06 s, 11 MB |
      | sieve to 10M, `IOVector` | 0.87 s, 24 MB | 0.06 s, 11 MB |
      | the same, in a program with threads (a lock per access) | 1.34 s | 0.37 s |
      | frequencies of 1M, `HashTable` in ST | 0.22 s | 0.17 s |
      | JSON, 3.7 MB | 0.32 s, 91 MB | 0.24 s, 72 MB |
      | recursive IO loop, 5M | 0.08 s | 0.05 s |
      | `mapM_` over 1M in IO | 0.09 s | 0.06 s |
      | `mapM_` over 1M in `StateT Int IO` | 0.18 s | 0.12 s |
      | Pythagorean triples, comprehension | 1.23 s | 1.14 s |
      | `nfib 40` | 0.34 s | 0.37 s |

      The rest did not change. `nfib`'s Go function is now the one written by hand (which
      takes 0.35 s): its time moves by a tenth with where Go places the code, as two builds of
      the same body in different programs show. The generated Go is a little smaller (JSON:
      116 KB → 111 KB). The README's rows whose programs were not in the repository are
      measured with the ones now in `bench/`, close to the earlier ones but not the same: the
      keys of the `Data.Map` program are scattered, so it takes 2.1 s where the earlier one
      took 1.57 s, with either compiler.
- [x] **A tail call between functions that call each other** (2026-11-25) went through the
      trampoline (`ping`/`pong` in `examples/io-loops.hgo`). Two parts:
      - **One loop for the group** (`genRunLoop` in `Hago.CodeGen`). Of a group of mutually
        recursive functions, those with a run form that give the same type and have the same
        type parameters get one Go function, `hgloop_f`: a `for` around a `switch` over which
        of them is running, each with its own variables for the next round's arguments. A
        call at the end to one of them (at those type parameters) assigns its arguments, says
        which, and goes round again, as a call to itself already did; each one's run form
        enters the loop at its own case. Local functions too (`evenStep`/`oddStep` in ST). A
        call in the middle is still a direct call; a call at the end to one that gives
        another type, or to an action passed as an argument (`hop`/`bounce`), still goes
        through the trampoline; and a group in which none calls another at the end keeps its
        run forms apart. `examples/io-loops.hgo` adds three functions in a ring that give a
        value, over a list, with `case`; a polymorphic pair; a group with one that gives
        another type, called in the middle by the others and calling them; and closures made
        in each round, which keep that round's arguments. GHC prints the same.
      - **`main` runs its body.** Measuring showed that neither this nor a loop calling itself
        was reached from `main = loop 5000000 0` (`bench/loop-io.hgo`): `main` was an action,
        made in `init` and run by the trampoline, so it was `loop`'s action that ran, not its
        run form, and every step went through the trampoline. A `main` that nothing refers to
        is no longer a value: `main()` runs its body (`genRun`). One that something refers to
        is still made and run (`examples/loops.hgo`).
      Only these two programs' hot code changed; the rest of `bench/` differs in `main()`
      alone. Before and after, nine runs interleaved; GHC 9.12 with `-O2`:

      | Program | Before | After | GHC |
      | --- | --- | --- | --- |
      | recursive IO loop, 5M | 0.05 s, 11 MB | <0.01 s, 2 MB | 0.01 s, 4 MB |
      | the same, two functions calling each other (`bench/loop-io-mutual.hgo`) | 0.05 s, 12 MB | <0.01 s, 2 MB | 0.01 s, 4 MB |
      | `examples/io-loops.hgo` (two rounds) | 2.7 s, 3.2 s | 2.0 s, 1.7 s | |
- [x] **Pure functions that end calling each other** (2026-11-25) were Go calls, a stack frame
      each: `isEven`/`isOdd` of ten million took 250 MB of stack, a hundred million went past
      Go's 1 GB. The same loop as the run forms' (`genRunLoop`, given whether its functions
      are pure): of a group of mutually recursive functions that are not actions and give the
      same type, one `hgloop_f` with a `switch` over which is running, and each function a
      call that enters it at its case; local ones too. Only those that go round a circle of
      tail calls, two or more, are put in it, for the run forms as well: a chain of tail calls
      that ends (`Eq` of JSON, whose calls round go through `&&`) is as deep as the program,
      and direct calls are faster. A function that builds a map in place in its own loop is
      left out. `examples/loops.hgo` adds even and odd, a state machine over a string, local
      functions that use a variable around them, a polymorphic pair, and closures made in each
      round; GHC prints the same. Only `examples/loops.hgo` changed its Go.

      | Program | Before | After | GHC |
      | --- | --- | --- | --- |
      | two pure functions calling each other, 100M (`bench/mutual-pure.hgo`) | stack overflow, 1.9 s, 1 GB | 0.03 s, 2 MB | 0.02 s, 3 MB |
- [x] **Lists made only to be folded are loops** (2026-11-25). Against GHC 9.12 with `-O2`,
      on the same programs, the largest gaps were its fusion: the pipeline of squares 0.13 s
      against under 0.01 s, the comprehension of Pythagorean triples 1.10 s against under
      0.01 s, `mapM_` over a million 0.06 s against under 0.01 s. Done in `Hago.CodeGen`, not
      with rewrite rules: once `Hago.Inline` has copied the Prelude's folds in, every
      consumer of `Foldable` over a list is `listFoldl` (`sum`, `length`, `maximum`, `foldl`)
      or `listFoldr` (`any`, `all`, `elem`, `find`, `and`, `or`, `null`; `mapM_`, `forM_`,
      `traverse_` for actions), and when the list it gets is made by producers (ranges and
      the `Enum Int` methods, `map`, `filter`, `take`, `takeWhile`, `repeat`, `iterate`,
      `++`, `if`, `let`, literals, and `listFoldr` steps that end in their rest, which is
      what `concatMap` and comprehensions become) it is generated as nested `for` loops that
      visit the elements. A `listFoldr` is a loop when its step either ends in its rest or
      does not use it (it stops there, returning from a Go function called on the spot), or,
      for actions, runs some and then its rest (run with `genRun`). Every element a cell
      would hold is still computed, in order (`failing/fusion-strict-elements.hgo`), and no
      more than the fold asks for: `take` and `takeWhile` break out of all the loops, and
      `iterate` computes its next element only after the fold took the last one. The names
      the fold binds are renamed first (`Hago.Inline.renameBinders`), so nested Go blocks
      never hide one another. `examples/fusion.hgo` checks the edges (steps, empty ranges,
      the ends of `Int`, infinite lists cut by `take` or a fold that stops) against GHC's
      output. A `listFoldr` over a list that exists is a loop too, since the Prelude's
      allocates a suspension per element; a `listFoldl` over one is not, since the Prelude's
      is already a loop. Measured, before and after:

      | Program | Before | After |
      | --- | --- | --- |
      | squares of multiples of 3, lists | 0.12 s, 8 MB | <0.01 s, 2 MB |
      | Pythagorean triples, comprehension | 1.1 s, 8 MB | <0.01 s, 2 MB |
      | `mapM_` over 1M in IO | 0.06 s, 8 MB | <0.01 s, 2 MB |
      | frequencies of 1M, `HashTable` (`mapM_` over a list) | 0.17 s, 18 MB | 0.11 s, 13 MB |
      | `Data.Map`, 1M inserts, deletes, lookups (`length (filter ...)`) | 2.09 s, 102 MB | 1.78 s, 94 MB |

      The rest did not change.
- [x] **What fusion did not reach at first**, in this order:
      - **`mapM_` in `StateT s IO`.** Once its newtype is gone, the fold makes a function of
        the state, applied to the first one: `listFoldr (\x rest s -> ... rest s') z xs s0`.
        Generated as a loop with the state in a variable. For the fold to meet its list,
        `Hago.Inline` now copies a function whose body is a fold whatever its size (64 nodes
        at most), one that returns a lambda up to 32 (a transformer's action: `modify`), and a
        value that is a lambda (`get`); and a call with more arguments than parameters gives
        the rest to the lambdas the body returns, so `put (s + x)` is copied. 0.12 s → <0.01 s.
      - **`zip` and `zipWith`.** One list visited by its loops, the other a step at a time (a
        range, a list that exists, `repeat`, `iterate`, a `map` of those): the second when it
        can be, else the first, a step ahead, so that its cell is always reached before the
        second's and an empty one ends it before the second is looked at, as `zip` does. A
        list that exists moves to its tail only when the next pair is asked for. When neither
        can be visited a step at a time, the second list is made and its cells visited.
      - **`do` over `Iter`.** An `Iter` is Go's `iter.Seq`, so a do made of `Data.Iter`'s
        functions (`concatMap` as `>>=`, `singleton`, `range`, `guard`) compiles to one Go
        function with the loops, which gives each value to `yield` and returns when it says
        to stop; `Iter.foldl` (and with it `length`, `sum`, `maximum`) and `Iter.mapM_` of an
        Iter made right there are the loops. On the way: a `case` makes a list too (each row
        its loops, then out), as `guard` is two clauses; a function whose result is a Go type
        (`Iter`) is copied even with a `case` or an `if`; and a value that only names another
        (`Iter`'s `empty` is `none`) is replaced by it. 0.59 s → <0.01 s; with `Iter.filter`,
        0.04 s → <0.01 s.
      `examples/fusion.hgo` checks each against the same computed with lists or by hand.
- [x] **The rest of what fusion did not reach:**
      - **A step that drops its rest** ends the list there (`foldr (\x rest -> if x < 5 then
        x : rest else []) [] [1 ..]`): its elements, then a labelled break out of the fold's
        loops, the end of the fold too, which foldr would never reach.
      - **`drop` and `dropWhile`,** of lists and of `Iter`s: a counter, and a flag that stops
        computing the test once it failed. **`zip3` and `zipWith3`:** the first list visited
        by its loops, the other two a step at a time (made, when they cannot be).
        **`Iter.find`,** and with it `any`, `all`, `elem` and `head`: a loop that returns the
        first value that satisfies the test.
      - **A `foldr` that is recursion** (`foldr (+) 0 xs`): when the step forces its rest once,
        outside branches, lambdas and suspensions, and everything else in it is total
        (variables, constructors, suspensions, the primitives that cannot fail: `+`, `-`,
        `*`, comparisons, `/` of `Double`), its elements go into a Go slice and the step is
        taken from the last back, the rest being the value so far. Nothing but the rest can
        fail, so the order of the steps cannot be seen. `foldr (+) 0 [1 .. 10000000]` ran out
        of the Go stack (1 GB) before; now 0.10 s and 190 MB, GHC 0.13 s and 169 MB.
      `examples/fusion.hgo` checks the lists' cases against GHC and the `Iter`s' by hand.
- [x] **Left as recursion** (2026-11-25): a `foldr` whose step called a function not known
      to be total (`max x rest`, `x `div` rest`, even `x + rest` when `+` stayed a call to the
      `Num Int` method) ran out of the Go stack at ten million; and the backwards fold's slice
      held every element and grew by doubling, 215 MB for ten million. Three changes, in
      `strictStepOf` and `fuseFoldrBack`:
      - **Before the rest, forward; after it, back.** In `listFoldr g z (x : xs)`, what the
        step computes before it forces its rest is computed from the first element on, as
        the cells are made, and what it computes after, from the last back. So the step is
        split where the rest is first forced (the function and earlier arguments of a call,
        the bindings before a let's body, the condition of an `if`, the scrutinee of a
        `case`): what comes before is computed on the way forward and kept with its element,
        unless it is total (then on the way back, which nothing can tell); what comes after,
        any call, on the way back. Everything happens in the recursion's order, so the step
        no longer needs to be total: `failing/foldr-before-rest.hgo` fails at the second
        element, `failing/foldr-after-rest.hgo` at the fourth, as the recursion does. The
        rest may be used again after it is forced, anywhere, since it is then a value; each
        round has its own variable for it, which closures keep. Only what the way back uses
        is kept.
      - **Blocks, not a slice that doubles.** The elements go onto a stack of blocks (32 to
        16384 elements), never copied, each let go on the way back: no garbage is left for
        the collector while the elements are kept.
      - **A range from its end.** When nothing is kept but the element and the list is a
        range whose step is a literal, through maps and filters of total functions, it is
        visited from its last element back (counted in `uint`, so the ends of `Int` hold),
        and nothing is kept.
      `examples/fusion.hgo` checks steps with `max`, `mod`, a recursive function, `let`s,
      an `if` and a `case` on the rest, a map that may fail, closures that keep the rest, and
      ranges at the ends of `Int`, against GHC. Library code gained too: `replicateM` and
      `traverse` in applicatives that are not IO (the parser's `count`) are such folds.
      Measured, before and after, nine runs interleaved; GHC 9.12 with `-O2`:

      | Program | Before | After | GHC |
      | --- | --- | --- | --- |
      | `foldr (+) 0 [1 .. 10000000]` | 0.11 s, 220 to 310 MB | <0.01 s, 2 MB | 0.14 s, 169 MB |
      | `foldr max 0 [1 .. 10000000]` (`bench/foldr-max.hgo`) | out of Go stack (1.45 s, 1 GB) | <0.01 s, 2 MB | 0.14 s, 169 MB |
      | ``foldr (\x r -> x `mod` 7 + r) 0 [1 .. 10000000]`` (`bench/foldr-mod.hgo`) | out of Go stack (1.40 s, 1 GB) | 0.03 s, 81 MB | 0.15 s, 169 MB |
- [x] **A `foldr` left as recursion:** a step whose rest is forced only in a branch
      (`if x > 0 then x + rest else rest - 1`), or in a lambda or a suspension, or passed on
      unforced: `foldl` written with `foldr` (`foldr (\x k acc -> k (acc + x)) id xs 0`) made
      a closure per element and called them nested. Now a step that forces the rest in every
      branch of an `if`, or of a `case` whose last row matches anything, is taken from the
      last element back as the others are (the condition or scrutinee computed forward if it
      may fail), and `foldr (\x k acc -> k (g acc x)) z xs a` is `z (foldl g a xs)`. A million
      elements of the first: 1.0 GB to 120 MB. Still recursion: a rest forced in only some
      branches (that is a step that may stop, a loop only if the others drop the rest), or
      under a lambda in other shapes.
- [x] **A point-free fold was not fused:** `branchy = foldr g 0` was a value that called the
      Prelude's `foldr` through a closure, while `branchy xs = foldr g 0 xs` is a loop. Now a
      top-level value that is a function given only some of its arguments takes the ones it is
      missing (`Hago.Eta`, after the erasure of newtypes), when what it is given costs nothing
      to compute again (variables, literals, lambdas, partial applications), as GHC's
      eta expansion does with what it calls cheap. A function's arguments count those of a
      lambda it gives at once, so `squaresOf = sum . map sq` is one loop too. A million
      elements of `branchy`: 2.15 s and 1.0 GB to 0.7 s and 85 MB. On the way, functions
      defined in terms of each other point-free (`ping = countdown pong`) are plain Go
      functions instead of deferred cells. A parser value made of combinators
      (`document = spaces *> value <* eof`) makes its closures on each call instead of once,
      as in GHC; a `State` action point-free, called five million times, takes the same time.
- [x] **Errors as Elm writes them, first part.** The first line stays `file:line:column: ...`
      (Go's tools and editors read it); after the quoted line, a blank line and what helps,
      wrapped at 90 columns. A name, type, class or constructor not in scope suggests the
      closest written in scope (`Did you mean length?`; a swap of two letters is one edit, and
      only the closest are shown; `Map.lookpu` suggests `Map.lookup`). A mismatch in an argument
      of a known function says which (`This is the right side of ++:`) with the function's type.
      Hints for the common mixes: a `Maybe` where its value is expected (Hago's `head`, `last`,
      `(!!)`, `lookup` and `read`), `Int` and `Double`, a value where a `String` is, an action
      and its result, a missing or extra argument; a list, tuple or `String` used as a number,
      `/` on `Int`s, a function shown or compared. `rejected/typo-*.hgo`, `rejected/hint-*.hgo`.
- [x] **Typed holes, Debug.Trace and todo.** `_`, or a name that starts with `_` and is not
      defined, is a hole: once the top-level definition it is in is checked, an error gives its
      type, the local variables in scope with theirs, and what fits (locals, then the module's
      and the Prelude's definitions, shortest first: each is tried and the state put back; it
      must not fix what the hole leaves open, and its constraints must have an instance, or be
      given at a rigid type), then the definition's other holes (`rejected/hole*.hgo`).
      `Debug.Trace` (`trace :: String -> Lazy a -> a`, so the message comes before what its
      value computes, and recursion traces in order; `traceShow`, `traceId`, `traceShowId`,
      `traceM`, `traceShowM`) is a runtime part of its own, `runtime/lib_debug.go`; no
      optimisation moves a call (statics are constructors only, and fusion keeps a call
      where it may fail). `todo msg` is `error ("TODO: " ++ msg)` at its own place
      (`examples/trace.hgo`, `failing/todo.hgo`).
- [x] **`Lazy` in fields as in parameters; no more `~`** (decided with the user). A field
      of type `Lazy t` is a lazy field of type `t` (`lazyField` in the parser): what goes in is
      suspended and reading it forces it, as `~t` did. Before, `Lazy t` in a field was accepted
      but stayed a `Lazy t` when read, and broke the field's class instance. `~` in a field,
      GHC's `StrictData` mark, is refused with a message that says how to write it
      (`rejected/lazy-tilde.hgo`); `~` was in three examples and nowhere in the library. `:i`
      and `hago doc` print `Lazy`.
- [x] **Functions over every record with a field** (`{ name :: String } r =>`, decided with
      the user after comparing GHC's `HasField`, Elm's and PureScript's rows, OCaml's objects,
      F#'s SRTP, Roc, Gleam and Go). A class per field name, made by the compiler
      (`fieldClass`: `HasField%name`, its key the record type and the field's type determined
      by it, methods `get%name` and `set%name`), made in `typecheckModule` for the fields a
      module declares, reads, updates or names in a context, if no module before made it; an
      instance for each record type and each field every constructor has (`fieldInstances`,
      bodies `r.l` and `r { l = v }` at the known type). `p.name` and `p { name = v }` go
      through the class when the type is a variable, or is not known yet and several visible
      types have the field; with one, it is that type, as before. Specialisation picks the
      instance, so each call reads the struct (no dictionary is left). The solver refuses a
      type whose fields are not visible (`stFields`, from the renamer), and says which type
      lacks which field, which function needs it (`needs`, a note on the constraints of a
      function's type) and which types have it; a field whose type is not the one wanted names
      both. Contexts print fields together (`predTexts`). `hago doc` and `:i` leave the
      instances out. No alias for GHC's `HasField "name" r a`.
      (`examples/records-polymorphic.hgo`, `rejected/field-*.hgo`,
      `rejected/abstract-field-polymorphic.hgo`, `rejected/ambiguous-field.hgo` now the case
      nothing fixes.)
- [x] **`|>`, the pipe of Elm, F# and OCaml, in the Prelude** (`infixl 1`, Haskell's `&`).
      The type checker reads `x |> f` as `f x`, as it reads `f $ x`, so a pipeline of list
      functions fuses into the same loop as the nested calls (the Go was diffed), a `Lazy`
      parameter stays lazy, and a type error names the argument of the step. `Data.Sequence`
      keeps its `|>` (add at the end, as containers'), which is the one meant where it is imported
      (`examples/pipelines.hgo`, `examples/haskell-names.hgo`).
- [x] **Errors as Elm writes them, the rest.**
      - A constraint that arises in an argument keeps which argument it is (`stArgOf`, by
        dictionary hole), so a `no instance` found when it is solved, later, says it too:
        `map (+ 1) 5` is "the second argument of map" (`rejected/hint-instance-argument.hgo`).
      - A mismatch inside a type also shows the whole types (`unifyIn` carries them):
        `expected Bool, got Char`, then `Map String [(Int, Maybe Bool)]` against
        `... Maybe Char` (`rejected/mismatch-whole-types.hgo`).
      - Colour on a terminal, unless `NO_COLOR` is set or `TERM=dumb`: the place bold, the
        marks red, `warning:` yellow, `Hint:` bold (`reportError` in `Hago.Driver`).
      - Every hole of the module, each with its own type, scope and fits, in the order of the
        source; checking goes on past a hole, and another error is reported alone. Several
        errors in one message are separated by `errorSeparator` and quoted each.
      - `hago build`, `run` and `check` warn of each use of `Debug.Trace` left
        (`file:line:col: warning: trace is still in the program`); the uses are kept in
        `Checked`, so a module from the cache warns too.
- [x] **What the garbage collector costs, and `Data.Map`** (2026-11-25). pprof had Go's
      collector marking at two thirds of the CPU of the `Data.Map` programs, and the nodes of
      the tree at 84 % to 97 % of what they allocated (2.3 GB for the sieve to a million): a
      persistent insert copies the path to its key. GHC allocates as much; its generational
      collector makes most of it free. Two changes:
      - **`GOGC=200` by default** (`debug.SetGCPercent` in the generated `main`, unless
        `GOGC` is set): what marking costs is what is allocated times 100/GOGC. Measured at
        100, 200, 300, 400, nine runs interleaved: 200 takes a fifth off `Data.Map` and a
        tenth off JSON for half again as much memory, which is about GHC's own default (a
        heap three times what is alive); 400 takes a third off for two and a half times the
        memory, and made the backwards `foldr` slower.
      - **Maps built in place.** Each `Bin` keeps the owner that made it (for `Map Int Int`
        that word fits in the size class Go already gave the node). `insertWith`, `delete`,
        `deleteMin`, `deleteMax`, the rebalancing and the rotations take an owner (`...T` in
        `Data.Map`); given `noOwner`, as the persistent operations give them, every node is
        new. A node whose owner is the one given, and active, is changed in place
        (`rt_overwrite`, which Go inlines, so the node it copies from stays off the heap).
        Code generation gives an owner of its own to a fused `foldl` whose step is such an
        operation on the accumulator, used nowhere else (fromList, fromListWith, folds of
        inserts), and to a loop (a function calling itself at the end) whose map parameter
        is only read before (given at once to functions whose result has no map) and then
        given back through such operations or such a fold; the owner ends when the fold
        ends or the call returns (`defer`). The map a fold starts from is never changed,
        whoever else holds it. `examples/map-in-place.hgo` checks kept maps, two folds from
        one map, a map given from one fold to another, a loop from a kept map, and twenty
        thousand random inserts and deletes against `alter`, which is never in place, and
        `Data.Map.valid` (new, as containers' `valid`); GHC's containers print the same.
      Allocated: a million inserts and deletes, 1.4 GB → 22 MB; the sieve to a million, 2.3 GB
      → 254 MB. Measured, before and after:

      | Program | Before | After | GHC |
      | --- | --- | --- | --- |
      | `Data.Map`, 1M inserts, deletes, lookups | 1.69 s, 93 MB | 0.48 s, 66 MB | 1.43 s, 218 MB |
      | sieve to 1M, `Data.Map` | 1.48 s | 0.61 s | 0.31 s |
      | sieve to 10M, `Data.Map` | 27 s | 8.7 s | |
      | frequencies of 1M, `Data.Map` | 1.11 s | 0.49 s | 0.60 s |
      | JSON, 3.7 MB | 0.24 s, 71 MB | 0.22 s, 101 MB | 0.31 s, 93 MB |
- [x] **The three where GHC was ahead** (2026-11-25):
      - **A vector in IO in a program with threads** (0.36 s, GHC 0.04 s) took a lock on each
        access. A vector or table that the action that made it only gives to the operations
        of its module, in its own statements, binds, `if`s, `case`s, folds and the local
        functions it only calls, reaches no other thread, and is unshared (`rt_mvecUnshare`,
        `rt_tableUnshare`) as soon as it is made. Across functions: for each top-level
        function, which of its structure parameters it keeps so, the greatest such (local
        functions lifted to the top get the vector as a parameter); a value that is only
        another name for it is it too. `examples/concurrent-escapes.hgo` runs, under the race
        detector, the ways one escapes (an action given to `forkIO`, a local function given
        to other threads, an `MVar`, a function that gives it back) and one that does not.
        0.36 s → 0.04 s.
      - **Mutable arrays** (0.06 s, GHC and Go 0.03 s): pprof had `rt_mvecWrite` and
        `rt_mvecRead` at two fifths of the time, not inlined, since Go calls a generic
        function's shape through a dictionary here. A read or a write run at once is now
        written out where it is, the lock and the index tested as `v.mu == nil && uint(i) <
        uint(len(v.xs))`, after which Go checks nothing more, and the runtime's function is
        kept for the lock and for the error, whose message stays. 0.06 s → 0.03 s.
      - **The sieve on a map** (0.61 s, GHC 0.31 s). A recursive function that passes a
        function parameter as it is to every call to itself (`insertWith`'s `f`), given a
        lambda that uses no local variable or a top-level function, at concrete types, gets
        a copy without the parameter (`Hago.Inline`, `specialiseOn`): no curried closure
        per step. That did little here (0.61 s → 0.60 s); pprof then had `rt_overwrite` at a
        quarter of the time, `*dst = *src` being a `typedmemmove` with a write barrier per
        pointer, and a node changed in place now has its fields assigned (0.60 s → 0.43 s
        measured alone; 0.55 s in the interleaved round). What is left is the lists each step
        keeps (`[p]`, `++`), which GHC allocates too.
      Found on the way, by `examples/specialise.hgo`: a loop (a function calling itself at
      the end) assigned its parameters for the next round, and a closure made in a round that
      used a parameter (the inliner had put the parameter for the name a pattern gave it)
      saw the next round's value, and called itself forever. Each round now copies the
      arguments into new variables, which closures keep. And a `case` whose scrutinee was a
      constructor given fewer arguments than it has fields declared it as a value of the
      data type, not as the function it is. Measured, before and after:

      | Program | Before | After | GHC |
      | --- | --- | --- | --- |
      | sieve to 10M, `STVector` | 0.07 s | 0.03 s | 0.04 s |
      | the same, `IOVector` | 0.06 s | 0.03 s | 0.03 s |
      | the same, in a program with threads | 0.36 s | 0.04 s | 0.04 s |
      | `Data.Map`, 1M inserts, deletes, lookups | 0.48 s | 0.36 s | 1.43 s |
      | sieve to 1M, `Data.Map` | 0.68 s | 0.55 s | 0.31 s |
      | sieve to 10M, `Data.Map` | 8.7 s | 5.9 s | |
      | frequencies of 1M, `Data.Map` | 0.50 s | 0.42 s | 0.58 s |
- [x] **What was left of the map programs** (2026-11-25):
      - **The sieve's lists.** pprof had `[p]` and `++` at 213 of the 265 MB the sieve to a
        million allocated. A cell whose tail is `[]` computed already points to one thunk
        every list shares (`rt_nilTail`: a `rt_thunk[List[T]]` is laid out alike for every
        `T`), so `[p]` is one allocation of 16 bytes instead of 48. And `append` asks
        whether the rest of its first list is computed and empty (`primNilNow`, only for
        definitions whose two branches mean the same), and if so gives the last cell `ys`
        itself as its tail, without a suspension of `append [] ys`: `[p] ++ ps` is one cell.
        265 MB → 120 MB; what is left is the map's own work.
      - **`alter` and `adjust`** walk the tree once and take an owner (`alterT`, `adjustT`), as
        `insertWith` does, so folds and loops build with them in place. A loop got no owner
        when its call to `alter` had two arguments that were expressions, since the inliner
        copied a call only with one: a function whose body is a call given its parameters
        as they are, once each, in their order, as `alter f k m = alterT noOwner f k m`, is
        now copied whatever its arguments, each still computed once, where the call was,
        in the same order.
      - **`Data.Set`** is a `newtype` of `Map a ()` (a `()` takes no room in Go), and has
        everything a map has in place.
      - **A `foldl` over a list that exists** (a variable, a parameter) is a loop over its
        cells too; it was a call to `listFoldl`, which called the step's curried closure,
        one allocation per element (a fold of three million cells, 0.41 s → 0.34 s).
      - Not done: `map f xs` that is not folded calls `f` through a closure. Specialised by
        hand in the Go of three million elements it took the same time and a fifth less
        memory, which is not worth the copies.
      `examples/map-in-place.hgo` checks `alter` and `adjust` in loops and folds against the
      persistent ones (GHC's containers print the same), `examples/lazy.hgo` that `++`
      demands no more than before. Measured, before and after:

      | Program | Before | After | GHC |
      | --- | --- | --- | --- |
      | sieve to 1M, `Data.Map` | 0.59 s, 25 MB | 0.42 s, 17 MB | 0.31 s, 16 MB |
      | sieve to 10M, `Data.Map` | 5.8 s, 188 MB | 5.2 s, 120 MB | |
      | `Data.Set`, 1M inserts, deletes, lookups | 1.10 s, 96 MB | 0.35 s, 66 MB | 1.12 s, 156 MB |
- [x] **A real program** (2026-11-26). A game engine's pure core ported line by line to Hago
      (thirteen modules, a driver that prints the match tick by tick and matches the Haskell
      original over a million ticks; removed since) took 10.1 s for a million ticks where GHC
      takes 1.5 s. Three causes, each fixed:
      - **Go's collector ran every few megabytes.** Less than a megabyte is alive, so Go's
        least goal, 8 MB at `GOGC=200`, made 2,200 cycles a million ticks, each waking a mark
        worker on every processor: with one processor the run took 2.6 s where sixteen took
        4.2 s, and without a collector 2.2 s. The goal is now never less than 32 MB
        (`rt_tuneGC`, from a finalizer after each cycle: the percentage that gives that goal
        for what is alive, at most 800, since Go's least goal grows with it, and 200 once three
        times what is alive is more). 4.2 s → 2.2 s at 300,000 ticks. The cost is memory:
        a program with little alive that allocates much takes up to 35 MB (the sieve on a map
        17 → 35 MB, frequencies 12 → 35 MB, `Data.Map` 66 → 81 MB); the hash table went from
        0.26 s to 0.12 s.
      - **A record of many fields was an interface:** a type of one constructor too big to be
        kept by value (`Fighter`, `Match`) was a Go interface, and every field read asserted
        it to its struct and copied the struct out. It is now a pointer to the struct
        (`dataReprs`), as the trees of `Data.Map` were: 8 % fewer bytes allocated.
      - **A comprehension kept as a list** was `concatMap`: a curried closure and a suspended
        rest for every element, kept or not, and `[x] ++ rest` for each kept. Comprehensions
        are now translated as GHC does, a generator a `foldr` whose step puts an element before
        the rest or skips to it (a generator inside another still joins its list with `++`,
        since Hago's `foldr` computes its end first), a `case` in a step fuses as `if` does,
        and a `foldr` whose list is kept and whose step makes at most one element is a loop
        that skips without allocating, and for each element kept a cell whose tail goes on
        from the next cell (`fuseFoldrLazy`). 9 % fewer allocations. `examples/lazy.hgo`
        checks an infinite source, an error in a cell never reached, nested generators over an
        infinite list, patterns that drop elements.
      The per-tick output is still the original's. A million ticks, five runs, cores 0-15:

      | | Before | After | GHC |
      | --- | --- | --- | --- |
      | the engine's core, 1M ticks | 10.1 s, 14 MB | 6.4 s, 37 MB | 1.5 s, 9 MB |

- [x] **Local functions lifted** (2026-11-26). A third of what the engine's core allocated was
      `evalTerm`'s local functions, closures made again on each call (`evalTerm c sight self =
      go`, `go` capturing them, and on the heap, since a closure that calls itself holds the
      variable that holds it). `Hago.Lift`, after inlining: a function whose body only makes
      local functions and cheap values (variables, constructors, a field of a type of one
      constructor, arithmetic that cannot fail) and gives one of them takes that function's
      argument too; then a group of local functions whose every use is a call with all its
      arguments moves to the top, its free variables first among its parameters and in each
      call, the type variables those of the function around it, after binders are made
      unique. A local function given as a value stays a closure, and one whose `where`
      computes something costly is not expanded, so that it is computed once.
      `examples/lift.hgo` checks those, mutual recursion, a polymorphic function around, a
      `do`, and shadowing; GHC prints the same. Nothing else in `bench/` moved. The engine, a
      million ticks, cores 0-15: 7.0 s → 5.5 s (GHC 1.5 s), allocations 350 → 206 a tick.
- [x] **Constants made once** (2026-11-26). A value written out in the code, a constructor
      applied to literals and to such values at a type with no type variable (the engine's list
      of buttons, built twice a tick), is a top-level value made at start
      (`floatStatics` in `Hago.Lift`), the same one wherever it is written twice. A call is
      not moved, even of constants: keeping its result for the whole run could keep a long
      list alive, as GHC's full laziness can. The engine: 5.5 s → 5.0 s, 206 → 192 allocations a
      tick; in `bench/` only the sieve and frequencies have one (a `[Char]` of the Prelude's),
      and did not move.
- [x] **Go that calls back one call at a time** (2026-11-26). A program that gives Go a
      function got the concurrent runtime, since Go may call it from any goroutine; but
      `strings.Map`, a regex's replace, or a game library's update and draw (Hög, on
      Ebitengine) call it one call at a time. `foreign import go sequential "strings.Map" ...`
      says so (`fSequential`, Haskell's FFI has `safe` and `unsafe` in the same place), and
      the program keeps the runtime for one goroutine, whose thunks take no lock.
      `Text.Regex.replaceAllWith` is declared so; `examples/foreign.hgo` uses `strings.Map`.
- [x] **Two bugs the engine's port found** (2026-11-26):
      - **An import list could name what the module does not export** (`import Data.List
        (noSuchThing, sort)` compiled). It is an error now, as in GHC, for values, types and
        a type's constructors; in a hiding clause it is not (GHC only warns).
        `rejected/import-not-exported*.hgo`.
      - **A local value with a polymorphic signature stayed monomorphic** (`where ev :: b -> b;
        ev = id`, used at two types, was a type mismatch at a use). Local functions are
        generalised by lifting them to the top, which only happened to those with
        parameters: Haskell's monomorphism restriction, which does not apply when the
        signature asks for the polymorphism. A value with a signature is lifted too, given
        the variables it uses as parameters. `examples/locals.hgo`; GHC prints the same.
- [x] **The libraries the engine's port missed** (2026-11-26): `Data.Bits` (a class, for `Int`);
      `Data.Word` and `Data.Int` (`Word8` to `Word64`, `Word`, `Int8` to `Int64`: Go's
      integers, declared with `foreign import go type` and given the instances with the
      Prelude's primitives, which are Go's operators, and `runtime/lib_bits.go`, generic
      over Go's integers, for division as Haskell's, bits and conversions); `Data.Maybe`;
      `foldl'` in `Data.List`; `Data.IntMap` (`Map Int`), and `Data.Map.Strict` and
      `Data.IntMap.Strict` under containers' names. `examples/bits.hgo`; GHC prints the same
      but for `succ` and `toEnum`, which give a `Maybe` in Hago. A field used as a function
      (`name p`) now says what to write instead. Then `Data.Sequence`: containers' is a finger
      tree, a type nested in itself (`FingerTree (Node a)`), which specialisation cannot make
      copies of; Hago's is a balanced tree by position, Data.Map's balancing with sizes and no
      keys, everything logarithmic (adding at an end too, where containers' is constant).
      `examples/sequence.hgo` runs three thousand random operations against a list and checks
      the tree after each (twenty thousand passed). And `Data.Foldable`, the Prelude's under
      that name.
- [x] **Operators of one precedence and different associativities** side by side (`0 <| s |>
      11`, infixr 5 and infixl 5) were accepted and grouped somehow, and `a == b == c` too
      (`infix 4`, neither associative); Haskell refuses them. Two operators of one
      precedence, every operator between them binding tighter, that are of different
      associativities or neither associative, are now an error, with GHC's words ("cannot mix
      ... in the same infix expression"), checked before fixities are resolved
      (`fixityConflict`). `rejected/fixity-*.hgo`. A minus after such an operator is still
      negation (see below).
- [x] **Pattern guards** (2026-11-26), which the engine's port missed (they became nested
      `case`s; the error was "unexpected `<-`"). A guard is qualifiers separated by commas, as
      Haskell 2010's: conditions, patterns with `<-`, and `let`s. The parser makes one with
      more than a condition into a condition that the qualifiers hold in turn (`case e of p ->
      ...; _ -> False`) and puts the body where they bind their variables, so the guards,
      their order and the fall through to the next clause are the ones there were. Code
      generation (`genRow`) sees a condition and a body of that shape, the same expression and
      pattern but for the names of its variables, and makes one block: the expression
      computed once, matched once, the rest of the condition and the body inside, a failure
      falling through to the next guard. The layout
      closes a `let` opened in a guard at the comma after it, as the Report's parse-error(t)
      does. `examples/pattern-guards.hgo`; GHC prints the same.
- [x] **A minus after an operator** (2026-11-26): `x < -0.4` was a syntax error ("unexpected
      operator -"), where Haskell reads the minus as negation; and a minus at the start was
      `negate` of the first operand alone, so `-2 ^ 2` was 4 where Haskell gives -4. Found
      writing Hög's Asteroids. A minus before an operand, at the start or after an operator, is
      now a mark that fixity resolution reads as negation of precedence 6: the operand takes
      the operators after it that bind tighter (7 and up) before `negate` applies. After an
      operator of 6 or more, which the Report refuses (`a - - b`, `a * - b`), it negates what
      follows. `examples/syntax-definitions.hgo` checks them; GHC prints the same where it
      accepts them.
- [x] **The same programs in GHC** (`bench/ghc/`, `bench/ghc/run.sh`; the README's "Against
      GHC"). Even on strict code and on folds of lists made where they are folded; Hago ahead
      on JSON (0.23 s against 0.28 s, the combinators and printer ported line by line) and on
      the hash table (0.11 s against 0.20 s), and in memory everywhere; GHC ahead on what
      allocates much (`Data.Map` 1.37 s against 1.80 s, the sieve on a map 0.32 s against
      1.77 s), on mutable arrays (twice), and on `mapM_` in `StateT`.

Then, tools around the language, in this order:

- [x] **`hago check FILE`:** type checks a program, a module of one, a module of the library or
      the Prelude, with what it imports, and generates no Go: about 0.05 s with the cache full,
      for editors to run on save. The first error only, as the compiler stops there.
      `check.sh` runs it over every example and module, and over `rejected/`.
- [x] **`hago doc`:** the reference of the Prelude and the library in `docs/library/`, a page per
      module and an index. What is exported and every type come from the type checker; the text
      from the comment above each declaration, read from the source text since the lexer drops
      comments, with sections from `-- Title -----` lines and instances listed under their
      type. Synonyms appear expanded (`runState :: StateT s Identity a -> ...`): the checker
      does not keep them. The Prelude has no export list, so its helpers (`readParens`,
      `goAtoi`) are listed too. `check.sh` regenerates the pages and compares.
- [x] **Editor support:** `editors/vscode`, a VS Code extension in plain JavaScript, installed
      from the folder. A TextMate grammar (Haskell's forms, and `foreign import go`, `foreign
      import go type`, `Lazy`, `~` on fields, `p.name` against `f . g`), tried with
      vscode-textmate on every `.hgo` file of the repository; comments, brackets, folding and
      indentation; the error of `hago check` as a diagnostic on open and on save, also on the
      saved file when it is in a module it imports. One error at a time, as `hago check` gives.
- [x] **`hago fmt`, the part that needs no new syntax tree:** whitespace only, so that every
      token keeps its column as the lexer counts it and its line among the lines that are not
      blank: tabs in code become spaces, trailing whitespace goes, blank lines in a row become
      one, one final newline. Literals and comments are untouched (blank lines inside a block
      comment too). It checks every result itself (same syntax tree but for locations, same
      comments in the same columns, the same file when run again) and refuses to write
      otherwise; that check found its first bug, a block comment rebuilt backwards.
      `--check` for CI. `check.sh` runs it on a copy of every `.hgo` but `rejected/`'s. The
      repository's own files are not reformatted (two have a double blank line).
- [x] **`hago fmt` that lays code out** (2026-12-05), as gofmt does, not as ormolu: it keeps
      the author's lines, so it needs no syntax tree that keeps every form and comment (the
      plan written here before, a large change to the parser), only the tokens and the blocks
      the layout rule finds (`Hago.Format`). Each code line gets its indentation from its
      place: an item of a block at the block's column, a line that goes on with an item moved
      as far as its block; a block whose items start on the line after its keyword two in from
      that line (or from the item the keyword is in, for `let f = do`) when it was up to four
      in, and where it was, moved with that line, when the author aligned it further; always
      right of the block it is in and of the lines that end it, so the layout reads the same
      blocks. Tokens get one space or none by what they are (`x : xs`, `[1 .. n]`, `-x`,
      `\x`, `f (x, y)`), but inside braces and brackets that go over lines the author's spaces
      stay; where consecutive lines had `=`, `->`, `<-`, `::` or the end-of-line comment in one
      column, they stay in one. Decided with the user: gofmt's way, and alignment kept where
      the author made it but never made. A file with a string or a comment over lines that
      shares a line with code only gets the whitespace changes. The checks are as before (the
      syntax tree, the comments, formatting again), with the names the parser gives pattern
      bindings, which say their column, numbered by order instead. Every `.hgo` of the
      repository and of Hög formats.

Then, the language: what building real programs found missing, and what was talked about on
2026-11-26. Not decided or ordered yet:

- [x] **Existential types,** the first part of GADTs, with their syntax: `data Shape where
      Shape :: HasArea a => a -> Shape`. Decided with the user: a closed world, without
      dictionaries. The checker gives a match on such a constructor rigid types for the hidden
      ones and the context as given constraints, solves there the constraints that speak of
      them, and refuses a hidden type that leaves the match (in its result, or in a variable
      from outside). A lambda's pattern cannot open one, and a local function that speaks of a
      hidden type is not lifted. The specialiser collects the types each constructor is given
      (`K#0`, `K#1`, ..., a Go type each), copies a match's alternative for each with the
      types and instances in place, and goes over the program again until no copy makes a type
      not seen before; one that never settles (`Showy [x]` from `Showy x`) is refused, and so
      is a value made at a type not known there. Not derived. hago check now specialises a
      program too, for those errors. `:info` and hago doc show such a type in GADT syntax, and
      hago fmt lays the block out (a `deriving` in its column). On the way: a value bound with
      `<-` of a data type kept as a Go interface was declared with its constructor's struct
      type, which Go refused in a match on it.
- [x] **No type refinement for GADTs,** decided 2026-12-08. It is for a typed syntax tree
      (`data Expr a where IntE :: Int -> Expr Int; ...`). It would take local equalities in
      the type checker (inference is no longer Hindley-Milner, a match needs a signature,
      GHC's OutsideIn(X)), it brings Haskell's hardest errors (`could not deduce a ~ Int`,
      rigid variables) to the beginners Hago is for, and it serves typed interpreters and
      DSLs only; nor would it be faster: GHC's GADT interpreter takes 0.19 s where one over a
      tree and a `Value` takes 0.20 s. Instead, tagless final (`examples/tagless.hgo`), which
      Hago specialises to the Go of what a term computes (0.02 s, `bench/interp-tagless.hgo`),
      and for a tree, a phantom type over an untyped tree with its constructor hidden. The
      README's "Typed languages, without GADTs that refine types" says all this.
- [x] **Polymorphic recursion is an error, and more last calls are loops** (2026-12-08). With a
      class constraint the specialiser was meant to stop at 5,000 copies, but at types that
      double each time it ran out of memory first; now a copy's types have a limit (a hundred
      deep, ten thousand parts). Without one, Go refused the program ("instantiation cycle");
      `Hago.Tail.endless` finds the circle as Go does, in Hago's terms
      (`rejected/polymorphic-recursion*.hgo`). And a call to itself on the right of `&&` or
      `||` (`tailBools`), in the function given to `maybe` or `either`, in a `Lazy` argument or
      at the end of a `do` in `Maybe` or `Either` (`Inline.applied`) is a loop
      (`examples/tail-calls.hgo`). `bench/` takes the same time; `hago build` 0.01 to 0.02 s more.
- [x] **What the course on advanced functional programming found** (2026-12-08). An
      instance's variable with the name of one in a method's signature (`instance Functor
      (Pair a)`, as fmap's `a`) was taken for it: Go refused the program, and an ill-typed
      `fmap` was accepted (`methodFor`, `examples/instance-variables.hgo`,
      `rejected/instance-variable.hgo`). And a function whose only parameter is a function it
      passes to itself (`arr f = SF (\a -> (f a, arr f))`) crashed the compiler
      (`examples/signal-functions.hgo`). `Fix (ListF a)` in a generic function and `Fix (ListF
      Int)` were two Go types: the types inside a type constructor are always parameters of
      the Go type now (`canonArgs`, `examples/recursion-schemes.hgo`). And `property` is
      `Lazy`, so a test that fails with an error no longer ends `runTests`
      (`examples/run-tests.hgo`).
- [x] **`fuzz/`: random programs against Hago, stage 1** (2026-12-08). `fuzz/fuzz.sh [COUNT
      [FROM]]` makes well-typed programs that end (`Gen.hs`: data types, of a higher kind too,
      classes, instances, constrained and recursive functions, `Fix`, a state monad, signal
      functions, with type variables whose names clash), and each must compile, be Go that Go
      accepts, and run. A failure is shrunk (`Shrink.hs`) and left in `fuzz/out`, one for each
      kind of message. Of the first 200, 49 failed. Found and fixed: there was no check of
      kinds (`H Int Int`, `P Maybe Int`, `deriving Show` on `H f a`: `kindError`,
      `contextKinds`); loops over empty lists left a label or a counter unused; a type
      constructor nothing fixes crashed the compiler; a type over constructors used only in a
      field was not emitted; a constructor bound in a fused loop had its struct's type
      (`examples/fuzz-found.hgo`, `rejected/kind-*.hgo`).
- [x] **`fuzz/`, stage 2** (2026-12-09). `HAGO_OPTIMISE=0` compiles without `inlineSmall`,
      `etaValues`, `liftLocals`, `floatStatics`, fusion (`fusableIn`) or maps built in place
      (`ownedLoop`, `ownedStep`); binders are still made unique (`uniqueBinders`), which code
      generation needs. Every random program must print the same both ways, or fail only
      without optimising (optimising may leave out a computation that fails, or a stack that
      overflows), and `check.sh` checks that for every example and sixty random programs with
      fixed seeds. The generator also uses `enumFromTo`, `replicate`, `concat`, `all`,
      `scanl`, `dropWhile`, `span`, `splitAt` and `unzip`. Found and fixed: without lifting,
      a name bound twice in nested blocks was declared twice, or the wrong one was read
      (`readFloat "2.5e-3 x"`); `take` computed the element after the last it took, where the
      fused loop does not; a call at the end to the function itself at other types (`f` at
      `a` calling `f` at `()`) was a loop that gave its parameters values of other types; a
      generic type holding itself at other types (`data D a = K (D Int)`) made Go fail on its
      alias; a quote in the name of a type or constructor (`Maybe'`) was a rune literal in
      the Go; and a `foldr` whose step gives back the rest, of a type that is not a list, was
      taken for one that makes a list lazily, which crashed the compiler
      (`examples/fuzz-found.hgo`). 2,000 more programs after that: none failed.
- [x] **`fuzz/`, stage 3** (2026-12-10). Each program is compiled by GHC too (with Hago's
      `head`, `type Lazy a = a`, and Hago's defaults, `ExtendedDefaultRules` and `default ((),
      Int, Double)`) and must print the same; a `[Char]`, which Hago shows as a list, is read as
      GHC's `String`. Hago's strictness only matters where a program fails or does not end, and
      these do neither. GHC rejects a few that Hago accepts, where Hago defaults a type only
      after choosing an instance (`C (D r)` with `instance Show r => C (D r)` makes `r` `()`);
      they are counted and left, as are those with instances for both `String` and `[Char]`,
      which overlap in GHC. Then three mutants of each (`fuzz/Mutate.hs`: one expression
      replaced by a literal of another type): what GHC rejects as ill typed (a mismatch, a
      missing instance, an infinite type, not an ambiguity), `hago check` must reject. Of
      2,000 programs (seeds 1001 to 3000), 1,986 print the same in GHC, 14 are left (6
      ambiguous for Hago, 8 that GHC rejects as above); of their mutants, 5,699 are rejected by
      both, 259 GHC accepts (the expression could be of any type there), and none is accepted
      by Hago and rejected by GHC. No bug in Hago was found this way.
- [x] **`fuzz/`, stage 4: the library** (2026-12-23). `fuzz/library.sh [COUNT [FROM]]` (`Lib.hs`)
      reads what `hago api` says of the 27 modules that GHC's packages have too, and makes random
      calls from the signatures: 758 functions, at types that have the classes asked, with
      literals, lambdas, and calls to other functions that give the type wanted. A seed is a
      program of 150 calls, the same text for both compilers; where Hago gives a `Maybe`,
      `fuzz/ghc/Shim` says so with Haskell's functions. Numbers alone are taken from the edges of
      their types. What is not compared is in `left`, and what differs on purpose in `own`. The
      first 60,000 calls found, all fixed (`examples/fuzz-library.hgo`): `quot x 0` with the 0
      written was Go that does not compile; `x ^ n` took n steps, on the stack, and gave 1 for
      a negative n; `maximumBy` gave the first of several equal, and not the last;
      `permutations` had an order of its own; `B..&.` was read as `B..` and `&.`; `read "+5"` was
      a number; `isAlphaNum` left out the digits of other alphabets, `isUpper` the letters of
      title case and `isPrint` the wide spaces; `properFraction` gave a wrong fraction when the
      whole part did not fit; `popCount` of a negative `Integer` was one off when it was a power
      of two; `magnitude` overflowed; and `fromIntegral` of a `Word64` past the largest `Int` was
      negative as an `Integer` or a `Double`. The predicates of `Data.Char` were then compared on
      every character: what is left is a newer Unicode in Go. 1,500 more programs of the first
      three stages (seeds 100000 on) found nothing.
- [x] **The skill for agents is a plugin of Claude Code** (2026-12-23), for a project that is not
      this repository: `/plugin install hago --marketplace Ragnagrok/hago`. The repository is the
      marketplace (`.claude-plugin/marketplace.json`) and `.claude` the plugin, with the skill as it
      was and a copy of `AGENTS.md` beside it, which `check.sh` compares. It has no version: each
      commit is one.
- [x] **A local signature is as general as it says** (2026-12-08). Its variables were
      unification variables and its context was ignored, so `let f :: a -> a; f x = x + 1` was
      accepted. They still are while the definition is checked, and then each must be any type,
      with only what the context gives asked of it, or the variable of that name in the
      signature around (`checkSigVars`); the same for `e :: t`. So Haskell 2010's local
      signatures and those of `ScopedTypeVariables` are both accepted. No program of the
      library, the examples, the book, the course or Hög was relying on the old rule. Refused
      now though Haskell accepts it: a local function with a signature that calls itself at
      another type (`go :: b -> ..` calling `go 'c'`), which worked only if every use was at
      that type. (`examples/local-signatures.hgo`, `rejected/local-signature-*.hgo`,
      `rejected/annotation-rigid.hgo`.)
- [x] **Methods with type variables of their own in a class over plain types** (2026-12-10):
      `class ListFn t where apply :: t -> [a] -> [a]`, with constraints on them too. They were
      refused because such a class's dictionary was once a Go struct, whose fields cannot be
      generic; since every call is specialised there is no dictionary, and nothing else
      needed changing: such a method is used at several types, given as a value, through a
      superclass and behind an existential (`examples/class-own-variables.hgo`). It stands in
      for most of what Rank-N types are used for. On the way: a default method that only
      calls itself (`rep n x = ... x : rep (n - 1) x`) was refused as if it were defaults that
      use each other; only cycles of two or more are now. And a type, synonym or class declared
      twice in a module, or a type and a class of one name, was accepted, the second taking
      the place of the first; it is an error now (`declaredTwice`,
      `rejected/declared-twice-*.hgo`).
- [x] **No Template Haskell,** decided 2026-12-08. Code run while compiling would make the
      compiler much larger, and fit badly with specialising the whole program; `deriving`
      and records with a dot cover what it is mostly used for. With LLMs, code written once
      (an instance, the list `runTests` takes) is cheap to write and check in, as
      `go generate` does; what that does not give is code that follows the type by itself,
      which deriving does. The README's "Missing" says so, and `{-# LANGUAGE
      TemplateHaskell #-}` and `QuasiQuotes` are refused with that reason
      (`rejected/template-haskell.hgo`).
- [x] **No rank-N types,** decided 2026-12-10. `runST` has a rule of its own, a lens library
      can use `data Lens s a = Lens (s -> a) (a -> s -> s)`, a function given at every type is
      a method with a type variable of its own, and a Church encoding takes its result as a
      parameter (`examples/church.hgo`). Even without constraints, a `forall` in a field would
      have been compiled either by copying for each type it is used at, which spreads to every
      generic function that uses it, or with Go's `any` in its place, which boxes and stops at
      types inside other types (`[r]`); with constraints, dictionaries come back. The README's
      "Missing" says so.
- [x] **`FlexibleInstances`.** An instance's type may be a constructor applied to any types:
      `instance C [Int]` and `instance C [Bool]`, `instance Num (Length Meters)`, with
      contexts. The instances of a class for a constructor are kept by the constructor and
      their type ("T Int"), a constraint takes the one that can be it, waits while several can
      (`C (Maybe _)`) until the rest of the program or defaulting says, and is ambiguous if
      nothing does. Two instances a constraint could both be are refused, in one module or in
      two that do not import each other (no `OverlappingInstances`: the instance never depends
      on which is found first). `examples/flexible-instances.hgo`, with `Units`.
- [x] **`StandaloneDeriving`.** `deriving instance ctx => C t` makes what a deriving clause
      would, with the context and the type written: for one type only (`Show (Pair Int)`), or
      a type of another module, which reaches it through `ifDatas`, the data types whose
      constructors a module exports, as declared. One whose constructors are not in scope is
      refused (`rejected/deriving-abstract.hgo`). `examples/standalone-deriving.hgo`.
- [x] **`show` of a `Double` is Haskell's:** Go's shortest digits, laid out as `showFloat` does
      (fixed from 0.1 up to 10^7, `1.0e7` and `1.0e-3` outside it), `Infinity` and `NaN`, and
      `-0.0` in parentheses where a negative number has them. Found on the way: arithmetic on
      literals alone was a Go constant expression, computed exactly (`0.1 + 0.2` was `0.3`, `-0.0`
      was `0.0`, `1.0 / 0.0` and an `Int` that overflows did not compile); the first operand now
      goes through `rt_val`, which Go inlines and still folds, at the type's own arithmetic.
      `examples/doubles.hgo` is checked against GHC's output.
- [x] **`abs` and `signum` are not methods of `Num`** (a ring here, on purpose), so a type such
      as an expression tree cannot overload them, and defines functions of its own.
      Decided to keep it so (2026-12-04), as PureScript does. Every other way costs more where
      numbers are common: methods of `Num` make a vector invent a `signum` and every instance
      write both (without an order there is no default); a class over `(Ord a, Num a)` asks an
      expression tree for a made-up order and every ordered type for an empty instance; a
      default that asks for `Ord` is GHC's `DefaultSignatures`, and one instance for every
      ordered type beside the tree's overlaps. An instance of `Num` that defines `abs` or
      `signum` now gets a hint saying so (`rejected/abs-not-in-num.hgo`).
- [x] **What of Haskell 2010 is missing** (audited 2026-12-05, against chapters 2–6 and 9 and the
      library chapters but Foreign; some 80 test programs). What is left is below, under
      "Haskell 2010: what the audit found"; what Hago does otherwise on purpose was already
      written down (now in docs/guide/01-the-idea.md, "Where the syntax parts from the Haskell
      2010 Report", and in docs/status.md, "Left out on purpose").
- [x] **`Concurrently`,** in `Control.Concurrent.Async`: `<*>` and `liftA2` are `concurrently`,
      `<|>` is `race`, `empty` never finishes, and `Semigroup`/`Monoid` lift the result's, so
      `traverse` over it is `mapConcurrently`. `examples/concurrent-async.hgo` checks it, under
      the race detector too.
- [x] **A search path, and a program's own go.mod.** Modules are looked for next to the main
      file, then under each `-i DIR` (`build`, `run`, `check`, `repl`), then under the
      directories of `HAGO_PATH`, then in the library; the error names every place looked in.
      The REPL also looks next to the file it loaded. `hago run` builds in the Go module of the
      nearest `go.mod` at or above the program (in `.hago-run-PID` at the module's root, with
      `go build` run there), so its requirements and replacements hold and the module's own Go
      packages can be imported; a program that imports packages outside Go's standard library
      without one is refused, with the packages and the commands that make one. `hago build`
      only writes the Go. `search-path/` and `check.sh` check all of it, without the network.
      Hög can now give `-i lib` instead of copying its modules; its glue (Go files of package
      `main`) still has to sit next to `main.go`.
- [x] **Failures and cleanup,** as Go, Rust and Gleam do them: an expected error is a value, a
      failure is a bug (`error`, a division by zero, an index out of range), and cleanups always
      run. `Control.Exception` has `bracket`, `bracket_`, `finally`, `onException` (cleanups that
      run when the action fails or exits, innermost first, with `defer`), `try` (Go's
      `recover`, giving the message) and `evaluate`, their actions `Lazy` so that a failure making
      them is inside. `exitWith` is a panic that runs the cleanups, that `try` lets through, and
      that ends the program with its status from any thread. A thunk whose computation failed is
      computed again when forced again (1% on a program forcing millions, within the noise).
      `Async` carries an action's failure to the thread that waits for it, and `parMap` a
      worker's to its caller. The Prelude has `divMaybe`, `modMaybe`, `quotMaybe` and
      `remMaybe`, and the README says where the line between `Maybe` and a failure is. No types
      of exceptions, `throwIO` or exceptions from other threads, on purpose. Fixed on the way: a
      `main` whose type nothing fixes (`main = ... >> error "..."`, `IO b`) compiled to Go
      without a `main_`; it is now taken at `()`.
- [x] **Errors of IO with a type.** `readFile`, `writeFile` and `appendFile` give an
      `Either IOError`, not an `Either String`: an `IOError` has a `kind` (`NotFound`,
      `PermissionDenied`, `AlreadyExists`, `IsADirectory`, `OtherError`), the `path` and Go's
      `message`, as Rust's `io::ErrorKind` and Gleam's `FileError`. A foreign function that
      returns `(T, error)` and is declared to give an `Either IOError T` gives one too, its kind
      told by `errors.Is` in the runtime and the value made by code generation, so any binding
      of `os` has it. `examples/files.hgo` checks every kind but `PermissionDenied`, which
      depends on who runs it.
- [x] **Design principles, and Haskell's small syntax.** The README says when Hago differs from
      Haskell (a real problem fixed, refused at compile time with a message that leads, porting
      still mechanical) and that it follows GHC2021 where today's Haskell improved on the
      Report. With them: `0xFF`, `0o17`, `0b1010`, `1_000_000`; every escape of the Report
      (`'\SOH'`, `'\^A'`, `'\o101'`, `\&`), gaps in strings, and `"""` strings as GHC 9.12's
      `MultilineStrings` (`examples/syntax-literals.hgo`, checked against GHC); bang patterns,
      a `!` after a space and touching what follows it, as in GHC 9, which change nothing;
      `data Void`, `case v of {}` over a type without constructors, and `deriving` for one;
      `{-# LANGUAGE #-}` pragmas checked against the extensions Hago has, any other refused.
      `hago fmt` keeps the new literals as they are. Fixed on the way: a signature with no
      definition next to it crashed code generation ("unknown variable"); it is an error.
- [x] **`Float`, `Real` and `RealFrac`.** `Float` is Go's `float32`, with Haskell's instances
      (`show (0.1 :: Float)` is `0.1`, the shortest digits of the float32), literals made
      `float32` in the Go, and `Random`. `Real` has `toDouble` where Haskell has `toRational`
      (as `Fractional` has `fromDouble`), so `realToFrac` goes through a `Double`; `RealFrac`
      is what `truncate`, `round`, `floor` and `ceiling` take, now with Haskell's types
      (`(RealFrac a, Integral b) => a -> b`), which still compile to `int(math.RoundToEven(x))`
      at `Double` and `Int`. The conversions are runtime functions Go inlines, as `rt_val` is,
      because a Go conversion of a literal is a constant (`int(float64(float32(2.7)))` does not
      compile). `examples/floats.hgo` prints what GHC does.
- [x] **`data` with one strict field is a `newtype`.** Measured again first: the README's
      0.36 s against 0.02 s for fifty million additions was from before a one-constructor
      `data` was passed by value; both took 0.024 s. What was left was the Go type
      (`struct{F0 float64}` against `float64`, so a `[Meters]` was not a list of `float64`) and
      the check of values defined in terms of each other, which exempted a function wrapped in
      a `newtype` and not one in a `data`. Now both are erased the same way after
      specialisation and both are exempt; `newtype` stays, for Haskell code, and keeps its
      check of one constructor with one field. A lazy field keeps its struct. The Prelude's
      `Sum`, `Product`, `All` and `Any` (`data` here) went with it. Every benchmark the same.
- [x] **`Numeric`, `RealFloat` and `ShowS`.** `showHex`, `showOct`, `showBin`, `showIntAtBase`,
      `showSigned`, and `showFFloat`, `showEFloat`, `showGFloat` and their `Alt` versions, a
      port of GHC's `formatRealFloatAlt` over Go's shortest digits, rounded half to even, so
      they print what GHC does digit for digit (`examples/numeric.hgo` is diffed against
      GHC); `readHex`, `readOct`, `readDec`, `readBin`, `readInt`, `readSigned` and
      `readFloat` give a `Maybe` where Haskell gives a list. The Prelude got `RealFloat`
      (`isNaN`, `isInfinite`, `isNegativeZero`, `floatDigits`) and `ShowS` with `shows`,
      `showString`, `showChar` and `showParen`; its own `readSigned`, used by `Read`, is
      `readNumber` now. Fixed on the way: since the last commit, `""` right after a bracket or
      a comma was read as the start of a `"""` string.
- [x] **GHC2021's syntax, and what was found on the way.** `\case` (one token that opens a
      block, as `of` does), tuple sections, a multiway `if` (a `case ()` with its guards, so
      they must cover every case: `rejected/multiway-if-partial.hgo`), block arguments (a `do`,
      lambda, `case`, `if` or `let` as the last argument), and `import M qualified as N`, all
      in `examples/syntax-ghc2021.hgo` and allowed in a `LANGUAGE` pragma. `show` of a `Char`
      or a `String` writes Haskell's escapes (`'\SOH'`, `"\SO\&H"`) and `read` reads them
      (`rt_readLiteral`, which replaced Go's `strconv.Unquote`), except that a character that
      can be printed stays as it is, ñ and λ too, where GHC writes its code: a difference
      that fixes a real problem. `deriving` constrains only the parameters a field has, so a
      phantom one needs no instance.
- [x] **Line directives in the Go, and where a failure happened.** Every top-level definition
      keeps where it is written (`tbLoc`, through specialisation, lifting and inlining, and an
      instance's place for its methods), and every line of its Go has a `/*line file:L:1*/`
      in front: the program's files by their full path, the Prelude and the library under
      `<hago>/`, and what has no place under `<hago>/generated`, so nothing is counted as the
      code before it and `gofmt` cannot shift the lines. `rt_failed` reports the innermost
      frame in a file of the program: `at shop.hgo:12`, which `check.sh`
      checks for every program in `failing/`. The Go is a third bigger (json: 147 KB to
      205 KB), `go build` 6% slower (0.26 s to 0.28 s), the binary 1.3% bigger.
- [x] **A failure's line inside its definition.** Each statement of a `do` block has a mark
      in front of it (`lineMark`: a `let` of `()` whose name has the line and file), which
      code generation makes the line directive of the statement's Go instead of code, and
      the `do` of another monad drops when it becomes `>>=`; the Go is otherwise the same,
      every example's checked. An `error` applied to its message is `errorAt`, given where
      it is written, and fails with that place, to the column (`rt_failure`). Pure code still
      has its definition's line: marks in the alternatives of a `case` would change the rows
      that two optimisations ask to have no bindings. `-- at:` in `failing/` checks the
      line. Fixed on the way: a module's cache key had no path, so two files with the same
      source shared what was kept, and its places.
- [x] **The line of a failure in pure code.** The body of each clause, guard and `case`
      alternative of the program's own files (with more than one, or a guard) is a `let` of
      a mark (`markedAt`: `l-12`, the file is the definition's), which code generation makes
      the line directive of its Go, the guard's condition included, and the line it was at
      again after it (`cxLine`, `atMark`). The passes look through it: `Sink` leaves it where
      it is and puts what it sinks under it, inlining leaves the marks out of what it
      copies and out of the steps of folds, whose shape code generation knows them by, and
      does not count them in a size; a mark in an expression makes no Go of its own. The
      cases the parser makes, of pattern guards and list comprehensions, have no marks (an
      alternative of the program has a place on its pattern), nor do the Prelude and the
      library, whose lines a failure never names. The Go of every example and failing
      program is the same but for the directives and the numbers of names. Compiling
      `json`, a program of many cases, takes 3% longer (0.295 s to 0.304 s with the cache):
      a mark is small (each character of a name is a node to the generic traversals), and
      the let's type is `()`, which nothing reads. `failing/pure-failure-line.hgo` (a case
      alternative, line 19 where it was 14), `failing/lifted-local-failure.hgo` (a guard).
- [x] **A failure or an `exitWith` in a function Go calls back reaches the Hago code around
      the call,** when that is below on the same goroutine, one Hago started (main's or a
      thread's, which `rt_calledBack` tells from the goroutine's first frame, only when
      something fails): the panic goes on through the Go in between, carrying where it
      happened (`rt_failure`), so a `try` around the call stops it and the cleanups run. On a
      goroutine Go started, the program ends, as before. Found by Hög, which now runs
      Ebitengine in its single thread mode, on Hago's main goroutine, so an `exitWith` in a
      callback runs the cleanups around `Hog.run`. `examples/callback-failures.hgo`,
      `failing/callback-failure.hgo`.
- [x] **Performance looked at again** (2026-12-07): the README's tables measured anew, and a
      section on compiling and the size of programs. `hago run` builds without the symbol
      table and the debugger's information (`-ldflags=-s -w`): a third smaller, linked a
      little sooner, and every program of `failing/` says the same where it failed. And
      `HAGO_HEAP_MIN` sets the heap's floor, 32 MB unless it is given, in megabytes: a
      program that makes and drops a million small maps takes 12 MB at 8, in the same time.
- [x] **The sieve on a map** (2026-12-08): a prime goes in at its square only if that is at
      most n, in `examples/sieve.hgo` and in GHC's, as O'Neill has it: up to ten million, 5.1 s
      and 120 MB to 2.5 s and 37 MB (GHC 3.8 s to 2.2 s), and in both bench scripts now. GHC
      is a sixth ahead; the collector takes under 1% (`GOGC=off` is no faster), and what is
      left is allocating. Two changes to `Data.Map`'s Go, tried by hand, were no faster: a
      `compare` at `Int` as `<` and `==`, and an overwrite of a node writing only the fields
      that change. Nor was a `++` whose second list is computed already (`rt_ready` around
      it, a second allocation): the only `rt_ready` a profile of `bench/` finds (6.6% of the
      sieve on a map, 8% of the expressions against Parsec, nothing elsewhere), and a cell and
      its thunk made in one allocation instead took the same time. A cell whose tail is
      lazy is one allocation already, with its thunk.
- [x] **Small functions that branch are copied where their value is returned** (2026-12-08).
      `Hago.Inline` copied no function whose body is an `if`, a `case` or a `let` (it would be
      a Go function called on the spot in the middle of an expression); now a call whose value
      the caller returns gets it, as statements (`simpAt`, `Candidate`'s flag). A typed
      interpreter in tagless final is now the Go of its term (`if_`'s suspended branches are
      forced where they are made, so neither is): 0.02 s to under 0.01 s, as GHC. 60 of 115
      programs change their Go, the `read` examples by a third (recursive functions copied
      for the function they are given, which the copies expose); `bench/` takes the same
      time, `go build` too, and those binaries are smaller. The tree with a `Value` stays at
      0.33 s against GHC's 0.20 s: Hago allocates half the bytes GHC does (580 MB against
      1.16 GB), and each costs more in Go; `GOGC=off` is slower.
- [x] **`Test.QuickCheck`** (2026-12-08): properties tested on random values, as Haskell's,
      in `lib/Test/QuickCheck.hgo`. `Gen` is a function of a size and a SplitMix generator;
      `Arbitrary` with `shrink` for numbers, `Char`, `String`, lists, `Maybe`, `Either`,
      tuples; `Testable` for `Bool`, `Property` and functions; `forAll`, `forAllShrink`,
      `==>` (its property `Lazy`, or strictness computes it where the condition fails),
      `===`, `counterexample`; `quickCheck`, `quickCheckWith` (`replay`), `runTests`, which
      ends with status 1 if a property does not hold. A test is a rose tree whose children,
      the smaller arguments, are lazy; a property that fails with an error does not hold
      (`rt_tryValue`, internal, catches it), and the arguments and notes are shown only for
      a test that fails (computing them for every test was 15% of a run).
      `examples/properties.hgo`. 100,000 tests of a property that sorts a list: 0.87 s
      against GHC's QuickCheck's 0.35 s, nearly all of it the property (Hago's lists and
      `sort`), not the library. Left out: `CoArbitrary`, labels and coverage.
- [x] **Ideas for libraries, from the user:** FRP over goroutines is `Ragnagrok/hago-frp`
      (2026-12-08), and lenses are `Control.Lens` (below).
- [x] **Lenses** (2026-12-10), decided with the user: the whole of lens's optics, by name
      without operators, and `#name` for a field. `Control.Lens`: `Lens`, `Traversal`, `Iso`,
      `Prism`, `Getter`, `Fold`, `Setter`, `Getting`, `ASetter`, `AReview`, `AnIso`,
      `APrism`; `lens`, `iso`, `prism`, `prism'`, `to`, `folded`, `sets`; `view`, `views`,
      `toListOf`, `preview`, `has`, the `...Of` folds, `over`, `set`, `traverseOf`, `review`,
      `from`, `withIso`, `withPrism`, `matching`; `_1`, `_2`, `both`, `traversed`, `mapped`,
      `filtered`, `_head`, `_last`, `_Just`, `_Nothing`, `_Left`, `_Right`, `non`, `ix`
      (lists, maps, `Seq`, `Vector`), `at` (maps); `use`, `uses`, `assign`, `modifying`.
      `Data.Functor.Const` too. What it took:
      - **Synonyms with a `forall` and a context** (`STForall`): only a signature's whole type
        or what its arrows give in the end, where `Hago.Expand` takes the variables (renamed
        apart) and the context to the signature's; elsewhere an error that names the synonym
        (`rejected/forall-synonym-*.hgo`). No rank-2 types: a function that takes an optic
        takes it at one functor.
      - **`#name`**, a token of its own (`labels`), for `\f r -> fmap (\v -> r { name = v })
        (f r.name)`, so the field classes make it work for any record with the field, and
        updates that change a type.
      - **Inlining**: a lambda given fewer arguments than it takes, all values, is the
        lambda of the rest with those in place (a lens given its function by `(.)`); a lambda
        applied to arguments that cannot be put in place binds them in a `let`, computed once
        and in order, instead of being a Go function made and called there; and a suspension
        forced, given to a parameter the body only suspends again (`ys` in the lazy tail of
        `y : ys`), is passed as it is, which makes `traverse` at the functor that changes a
        lazy `map` (it computes less, never more). And a list made lazily by a fused `foldr`
        allocates each cell with its tail's thunk at once, as `map` does.
      Moving 5,000 particles 2,000 times through two lenses each (`bench/lens-particles.hgo`):
      0.62 s, and 0.61 s with the same updates in record syntax; before the inlining, 1.06 s.
      GHC with microlens takes 0.13 s, and 0.13 s by hand: the difference is Hago's lists, not
      its lenses. (`examples/lenses.hgo`.)
- [x] **The rest of lens** (2026-12-12), decided with the user: `zoom` (`StateT`, through a
      lens or, with a `Monoid` result, a traversal) and `magnify` (`ReaderT`, a lens, a getter
      or a fold), each at a functor of its own (`Focusing`, `Effect`) as in lens; indexed
      optics (`Indexed`, `Indexable`, `TraversableWithIndex` for lists, `Maybe`, maps, `Seq`
      and `Vector`; `itraversed`, `imapped`, `iix`, `iat`, `indexing`, `iover`, `iset`,
      `iview`, `itoListOf`, `ifoldMapOf`, `ifoldrOf`, `ipreview`, `itraverseOf`, `imap`);
      `ALens` with `cloneLens` and `withLens`, `ATraversal` with `cloneTraversal` and
      `partsOf`, `cloneIso`, `clonePrism`; `_1` to `_5` and `each` as classes. None needs
      rank 2: what lens does with `Bazaar`'s forall, a list of the parts and a function that
      takes as many back does here. What it took:
      - **An instance may leave variables of the dependent types unfixed** by the type that
        chooses it, and each use fixes them (`Field1 (a, c) (b, c) a b`, `Indexable i (->)`).
        It was an error (`rejected/instance-not-fixed.hgo`); the instance is copied for each
        use's types anyway, so `over _1 show` and `over _1 not` on one pair type are two.
      - **`Traversable` for `Map`, `Seq` and `Vector`**, with `Map.traverseWithKey` and
        `Seq.traverseWithIndex`, so `traversed` and `each` go through them too.
      (`examples/lenses.hgo`.)
- [x] **A faster CI** (2026-12-12). A run took about twelve minutes: three to four installing
      GHC 9.12.2, which ghcup unpacks and installs anew each time, and five to seven in
      `check.sh`, whose parts ran one program at a time on a machine with four processors.
      Now CI keeps GHC's installation, the cabal store and `dist-newstyle` between runs
      (`actions/cache`), so only the modules changed since compile again; `check.sh` runs the
      programs of each part `JOBS` at a time, printing what each printed in the same order,
      and vets the runtime while the compiler builds; and the sixty random programs of `fuzz/`
      are a job of their own beside the rest (`CHECK_FUZZ`), on the newest Go only. Locally,
      with the compiler built, `check.sh` went from 164 s to 83 s.
- [x] **Packages as Go modules, and `hago diff`** (2026-12-12), decided with the user, the last
      idea taken from Elm. A package is a Go module with Hago modules at its root (`Data.Foo` is
      `Data/Foo.hgo` next to its `go.mod`) and any Go code they call; a program asks for it in
      its own `go.mod` (`go get example.com/x@v1.2.0`), and versions, downloads and checksums are
      Go's, with nothing of Hago's own. The packages are looked in last, after `-i`,
      `HAGO_PATH` and the standard library, whose names are kept for it as Go keeps its own
      paths; so hago asks `go` only for a module it finds nowhere else, and a program that uses
      no package never calls it. Then, with a `go.mod` at or above the main file, `go list -m
      all` gives the directory of every module it requires, directly or not (in the module
      cache, or where a `replace` points), and `go mod download` fetches those the cache does
      not have, so it works offline once they are there. A module two packages have is an
      error that names both. `hago diff OLD [NEW]` compares a
      package's API between two git tags, a tag and the working tree, or two directories: what
      each module exports and the instances the package defines, from the type checker's
      interfaces, compared with type variables named in the order they come and every type
      with its module; a data type is one thing with its exported constructors, and a class with
      its methods. It lists what was removed, changed and added, and says the version it needs
      (major, minor, patch, with v0's rule and Go's `/vN` for a new major version), without
      enforcing anything. `packages/` and `check.sh` check both, without the network: a program
      that uses a package through a `replace`, two packages with one module, and three versions
      of a package as the tags of a git repository. Left open: `go mod tidy` removes a package
      of Hago modules from `go.mod`, since it does not see the Go that hago generates, and the
      REPL cannot yet run code that calls a package's Go code.
- [x] **Packages with `go mod tidy` and at the prompt** (2026-12-16), the two things the entry
      above left open. `go mod tidy` keeps the modules of the Go packages that the module's Go
      files import, so `hago build`, `run` and `check` list in `hago_packages.go`, next to the
      `go.mod`, the Go packages outside the standard library that the program's `foreign
      import`s name, in its modules and its packages' (`Hago.GoModule`): blank imports under a
      build tag nobody sets, as the `tools.go` convention does. A package none of those is in
      is kept by one Go package of it, its root's first. hago writes the file only when
      something is missing from it, and says so; what other programs of the module use stays.
      The tidy then also adds what `go get` does not, the requirements of a package's Go code.
      Not chosen: a `tool` line in `go.mod`, which needs a Go package just the same and shows
      it in `go tool`; editing `go.mod` back, which is the user's. A package without a Go file
      cannot be kept by anything (an import of it makes the tidy fail), so it needs one, a
      `doc.go`: `hago diff` says so to its author, and hago to who uses it, the first time and
      when the tidy has removed it. The prompt builds in the Go module of the file loaded (or
      the current directory's) with `go build -overlay`, which shows Go the file as if it were
      in the module, so nothing is written there even if the REPL is killed, and the module's
      `internal/` packages are found, which Go refuses to a file outside it; then it runs the
      program in the REPL's own directory. `:load` finds the `go.mod` again. Fixed on the way:
      a program that declared a Go function without arguments, a constant or a generic function
      of a Go package it used nothing else of, and did not use it, was Go that Go refused
      ("imported and not used"). Checked with Go 1.27 and 1.25; `check.sh` runs the tidy, a
      package without a Go file, and a session (`packages/repl.txt`) in a module it cannot
      write in, without the network.
- [x] **Lists of records against GHC** (found 2026-12-10 with the lenses; 2026-12-12):
      moving 5,000 particles 2,000 times with `map` and record updates took 0.50 s, and
      0.13 s in GHC with `-O2`. What pprof showed: the records cost nothing (a `Particle` is
      a struct of two `Point` structs, by value, in the cell), and nearly all the time is the
      ten million cells, made lazily: 875 MB allocated, a 64-byte cell with its tail's thunk
      and a 32-byte closure per cell (the function, the rest, `map`'s dictionary), and
      `run`, which never forces a step, leaves 2,000 `map`s nested, so each element of the
      last list is computed through 2,000 thunks on the stack. The same program forcing each
      step, as the GHC one does, takes 0.25 s (GHC without forcing: 0.18 s). Three changes:
      - **`map` and the other producers get copies for a known function**, as other recursive
        functions did: a copy is recorded with the call it stands for (`progCopies`), which
        code generation reads in its place where the list is folded, so fusion sees `map`
        as before. The closure of each cell holds the rest alone (16 bytes), and the lambda
        is copied in. A function whose body becomes that small is copied into its callers in
        turn: `numbers n = map f (take n (iterate g 42))` is now fused into the fold of
        `examples/frequencies.hgo`, which with a `Data.Map` went from 0.36–0.41 s and 36 MB
        to 0.21 s and 12 MB (the README's figures for it are these now).
      - **A cell that is returned is made by the function's own statements**, not in a Go
        function called on the spot, which Go copies in but which cost the step a seventh.
      - **A comprehension or `traverse` that uses no local variable and ends in `[]`** makes
        its cells in a top-level Go function instead of a local closure, so each cell's
        closure holds the rest alone and calls it directly (`hoisted` in `fuseFoldrLazy`).
      With record updates: 0.50 s → 0.40 s; through lenses: 0.56 s → 0.40 s. Tried and not
      kept: a strict `map` builds each step at once (0.14 s), but computes elements the
      program may never ask for, and could fail or never end where the lazy one does not,
      unless a whole-program analysis proved every list consumed, total and finite; the
      thunk's closure in the cell's allocation, through an interface in the thunk, saved
      nothing for `map` alone (the thunk grows to hold it) and made every other thunk an
      indirect call slower; a thunk without the `defer` that resets it after a caught
      failure is 5% faster here, but nothing else finds the thunks a caught failure left
      half computed. What is left is the nesting and the cells themselves: Go's allocator
      and its stack against GHC's bump allocation.
- [x] **Files, paths and bytes in the library** (2026-12-16): `System.FilePath`,
      `System.Directory` and `Data.ByteString`.
      - **`System.FilePath` does what Haskell's does,** not Go's `path/filepath`, where they
        differ (`"a" </> "/b"`, `..` in `normalise`, the name in `"a/b/"`), so that a path
        taken apart is the same when put together; its comment lists them. Written in Hago,
        with the POSIX rules on every system. Compared with the filepath package on 29,450
        lines of results: they differ only in `makeRelative` between two absolute paths whose
        `/`s at the start are not as many (`makeRelative "//" "/a"` is `"a"` here).
      - **`System.Directory`** is `runtime/lib_directory.go` over `os`, each error an
        `Either IOError`. `removeFile` and `renameFile` refuse a directory, as Haskell's do,
        where Go's `os.Remove` and `os.Rename` take both; `copyFile` writes beside the target
        and renames. `listFilesRecursive` and `listFilesInside` are the extra package's, and
        `withSystemTempFile` and its kin the temporary package's.
      - **`Data.ByteString`** is a `[]byte` (`runtime/lib_bytes.go`), with bytestring's
        functions and a `Maybe` for the partial ones; compared with bytestring 0.12 on 443
        lines of results, `show`'s included, with no difference. A part is a slice whose
        capacity ends with it, so an `append` in Go cannot write on another's bytes, and a
        `String` and its bytes are the same memory, since neither is ever changed.
        `Data.ByteString.Binary` has the integers, under the names of the binary package.
        `Crypto.Hash`, `Data.Encoding` and `Network.HTTP` got functions on bytes beside the
        ones on `String`, which stay as they were.
      - **A `Handle` is the runtime's `*rt_fileHandle` itself,** the standard ones included,
        so that `Data.ByteString` can read and write one without `System.IO` showing how it
        is made. Writing to `stdin` and reading from `stdout` or `stderr` now fail, where
        they wrote to standard output and read standard input.
      - **A part of the runtime is taken when its type is in the program,** in a definition or
        a constructor, and no longer when a module that declares it is imported: hashing a
        `String` does not bring in files and bytes.
      (`examples/file-paths.hgo`, `directories.hgo`, `bytes.hgo`, `http-server.hgo`.) Left
      out: permissions, the XDG directories and `findExecutable`; `os.Root`; Windows' paths
      with `\`; `Data.ByteString.Char8` (text is a `String`); floating-point numbers as bytes.
- [x] **`weak`, `unique`, `synctest` and a `default.pgo`** (2026-12-16), from Go's runtime and
      tools:
      - **`Data.Memo`**: `memoWeak f` is `f` remembering each result while something holds it.
        There are no weak pointers to any value, as `System.Mem.Weak` has: an `Int`, a record
        kept by value, a `Maybe` or an empty list has no pointer of its own, and whether a type
        has one is the compiler's choice, which a new field changes, so such a table would
        forget at once, or never, in silence. The result comes in a `Shared`, an allocation made
        for it, which is what the weak pointer points at, so the type says what to hold. Dead
        entries are dropped when the table has doubled, without `runtime.AddCleanup`, whose
        goroutine a program on one goroutine would have to lock against: ten million different
        keys, nothing held, stay at 45 MB (14 MB with `HAGO_HEAP_MIN=0`).
      - **`Data.Symbol`**: strings interned by `unique`, 8 bytes, with `==` and the hash of a
        `Data.HashTable` by pointer, and `Ord` by the strings, so that it is the same in every
        run. Of strings only: a handle of any `Key` would need `comparable`, which generated
        generic code does not have. What it saves is modest, since Go hashes strings fast: a
        lookup takes 22 ns and by the string 27 to 30; `intern` 35 to 45.
      - **`Debug.Profile`**: `withCPUProfile`, in Hago over `runtime/pprof`, and `hago run`
        gives `go build` the `default.pgo` next to the program (`go build` finds by itself the
        one next to the Go of `hago build`). `-d=pgodebug=1` shows Go finding the calls through
        the line directives and in generic functions. What did not match were the names with a
        number from one count for the whole program (`insertWithT__Int__f118`, the local
        functions moved to the top), which any edit changed, taking out `withCPUProfile` too:
        they are numbered by function now. Over two rounds, `fib` and `nfib` take 35% and 24%
        less, a million `Data.Map` inserts 10 to 20%, a `Data.Set` 4 to 9%; JSON, the sieve on a
        map and the hash table the same; and the particles too, which took 5 to 8% more until
        their nested lists were computed in a loop (the entry below).
      - **`testing/synctest`: tried and not kept.** The nine concurrent examples wait 0.2 s of
        real time in all, nearly all of it in `concurrent-async`. In a bubble (a `main_test.go` that
        calls `main`, with `go test -race`), that part of `check.sh` went from 2.3 s to 2.5 s
        (`JOBS=6`, ten runs), since `go test` links more; `concurrent-async` fails, because a
        bubble must not end with a thread still waiting (`Concurrently`'s `empty` waits for
        ever), and `http-server` never ends, since a bubble has no network. The waiting was the
        race detector's, which sleeps 1 s before each program exits, for the goroutines still
        running to show their races; with 0.4 s (`GORACE=atexit_sleep_ms=400`), longer than the
        0.3 s of the actions that lose a `race` there, the part takes 1.1 s and still finds a
        race at 0.3 s, which 0.2 s does not.
- [x] **`hago build -o` in a directory that is not there** (2026-12-16) says so, where it ended
      with a Haskell exception.
- [x] **Lists left nested are computed in a loop** (2026-12-16), what the entry "Lists of
      records against GHC" left open. Measured again: 0.42 s, GHC 0.13 s, and GHC
      without forcing each step, which is the program Hago runs, 0.19 s. The collector is
      not it: 27 cycles of a millisecond, and with `GOGC=off` the user time goes from 0.46 to
      0.40 s; floors of the heap from 4 to 128 MB are no faster than the 32 there is. Each
      idea was tried first by editing the generated Go (minimum of eleven runs, interleaved;
      0.41 s before):

      | Change | Time |
      | --- | --- |
      | a thunk without its `defer` | 0.39 s |
      | the same, with a count of the failures caught in its state, so that one left half computed is seen and computed again | 0.39 s |
      | no closure: the thunk holds the tail it waits for where its value will be, and a static function | 0.30 s |
      | the same, and the nest computed in a loop instead of a recursion | 0.15 s |

      The last one is kept. `rt_tailFrom` (runtime.go) makes a list's thunk from the thunk it
      waits for and a function of its list, and `rt_computeTail` goes down the ones that wait
      and back up, computing each; going down it makes each hold the one above it, so it
      needs no stack of its own and one `defer` for the whole nest, which puts them back if a
      failure passes. In a program with threads it does the same holding the locks the
      recursion would hold (0.54 s → 0.28 s). Code generation uses it for a suspended call
      whose first argument that is not total is the tail of another list (`tailFrom`), which
      is `map`, `filter`, `append`, `take`, the comprehensions and most recursive producers.
      What is computed, and when, is as before (`examples/nested-lists.hgo`, and
      `examples/concurrent-nested-lists.hgo` under the race detector).

      With record updates and through lenses: 0.42 s → 0.17 s; forcing each step, 0.23 s →
      0.18 s. One `map` kept, five million cells: 0.51 s and 520 MB → 0.43 s and 424 MB; a
      lazy sieve of 3,000 primes, 0.23 s → 0.08 s; twenty million cells streamed through
      `iterate`, `map`, `filter` and `take`, 3.2 s → 2.1 s, in 36 MB both. Twelve million
      nested `map`s overflowed Go's stack and now print. The rest of `bench/` is the same
      within the noise (the sieve on a `Data.Map` measured 2 to 4% more by the minimum, with
      no thunk computed in its profile: it is where Go places the code, since a function
      added and not used moves the program of before from 2.44 to 2.58 s, and this one from
      2.48 to 2.37 s).
      `take` now chooses between its last cell and another before making the cell, so that its
      tail is such a call (a hundred nested: 0.53 s → 0.39 s). Not kept: an explicit stack in
      the loop (the same time, and a slice to keep or to let go); a path of its own for a
      thunk whose source is computed already (no gain that could be told from the noise);
      looking for the first list forced inside an argument too (`sieve (filter p xs)`, no
      gain); and, not tried, cells allocated in blocks, since one cell kept would keep its
      block's others, and through their tails the whole list. What is left against GHC, 0.18 s
      and 0.13 s when each step is forced, is ten million 64-byte cells from Go's allocator.
- [x] **Files inside the program** (2026-12-16): `foreign import go embed "PATH" name :: T`,
      Go's `//go:embed` (`Hago.Files`). `T` is `String`, `ByteString`, or a list of pairs of
      path and contents for a directory or a pattern, which is `embed.FS` as a value: a
      `Map.fromList` of it finds a file by name, and Hago needs no type of file systems. Which
      files can be embedded is as in cmd/go's `resolveEmbed` (below the module's directory, no
      symbolic links, hidden files with `all:`, not another Go module's), so that what a module
      embeds comes with its package.
      - **The contents are string literals in the generated Go,** after the rest of it, and not
        a `//go:embed` with the files copied next to it, or shown there with `-overlay`:
        `hago build` writes one file, which people move and build with `go build main.go`, and
        a directory beside it would be lost, or left behind when a file is taken out. An
        overlay works for `hago run` and the REPL, and not for what `hago build` writes.
        Measured with bytes at random, the worst case (text is written as it is; one
        run each, a small program, Go 1.27.4):

        | | 1 KB | 1 MB | 20 MB |
        | --- | --- | --- | --- |
        | `go build`, literal | 0.09 s | 0.13 s | 1.46 s (0.82 s in pieces) |
        | `go build`, `//go:embed` | 0.10 s | 0.10 s | 0.22 s (the same with `-overlay`) |
        | the Go written | 3 KB | 2.9 MB | 57 MB |
        | the binary, either way | 1.6 MB | 2.6 MB | 21.6 MB |
        | memory of its own when it runs, either way | 0.9 MB | 0.9 MB | 0.9 MB |
        | `hago build` | 0.11 s | 0.11 s | 0.24 s |
        | `hago run` | 0.26 s | 0.29 s | 1.10 s |

        A literal is written in pieces of 64 KB joined with `+`: whole, 100 MB took Go 19 s
        and in pieces 4 s, with 1.1 GB of memory (whole, 200 MB took 49 s, and
        `//go:embed` 1 s). `gofmt` runs before they are written, since it would take 0.7 s
        over 20 MB. So it is for tens of megabytes.
      - **A `ByteString` is the literal's memory,** which is read-only: a Go function that writes
        on it stops the program, where the variable of a `//go:embed` `[]byte` would be changed
        for every other use. A file two declarations embed is in the program once, and one that
        no code uses is not.
      - **The files are looked for outside the interface of the module,** which the cache keeps
        by its source (`locateEmbeds`, after the modules are compiled), and read when the Go is
        written: so one that changes, comes or goes is seen by the next `hago build`, `run` or
        `check`. `hago diff` compares types, and does not look for them.
      (`examples/embed-files.hgo`, `rejected/embed-*.hgo`, `repl/embed.txt`, and a package
      with files in `check.sh`; by hand, one from Go's module cache through a `file://` proxy,
      and after `go mod vendor`, which hago does not read.) Left out: several patterns in one
      declaration (`++` joins the lists), patterns for one file, a `Map` as the type.
- [x] **`deriving newtype` and `deriving via`** (2026-12-16), for any class: the program's own,
      with superclasses, defaults and constrained methods, those over type constructors
      (`newtype App a = App (StateT Int IO a) deriving newtype (Functor, Applicative, Monad,
      MonadState Int)`), and those with several parameters. Several clauses on a type,
      `deriving stock`, the standalone forms, and the pragmas. The parser makes a declaration
      of each class (`DVia`), and the type checker the instance (`Hago.Via`): the context, by
      taking the instance of the wrapped type to constraints on variables (from none on, until
      nothing changes, since one can ask for another), and each method from the other type's,
      following the method's type at both: it wraps and unwraps inside functions, tuples,
      `Lazy`, any `Functor` and the types with visible constructors. No `coerce` and no roles,
      so it is the same for a `data` of one field, and for `via` the two types only have to
      wrap the same, at whatever depth. Where the types are erased the methods' two types end
      up the same, and then `Hago.Newtype` takes the other method as it is (`rewrapName`
      carries both until it is known): without that, a method over `[a]` would copy the list
      with a `map` of the identity. The Go of an `App` over four transformers is, but for
      names, that of the stack itself written as a synonym. A type that is not erased (it
      contains itself, or goes to a data type without its arguments) gets the real wrapping
      (`examples/deriving-newtype-kept.hgo`).

      Refused, saying which method and why: a type the method puts inside a constructor it
      leaves open (`traverse`'s `f (t b)`; with an `Applicative f` it could be an `fmap`, but
      not for free, and plain `deriving` writes `Traversable`), or inside one with neither a
      `Functor` nor constructors to see (`Set`). Plain `deriving (Num)` is an error that
      suggests `deriving newtype`, where GHC takes it with the extension on. Not there:
      `deriving anyclass`, which is an empty instance. (`examples/deriving-newtype.hgo`,
      `examples/deriving-via.hgo`, `rejected/deriving-*.hgo`.)
- [x] **A warning for orphan instances** (2026-12-16): one in a module that defines neither the
      class nor any type in the instance's head, also inside another (`instance C (T Mine)` is
      not one, as in GHC), from `hago build`, `run` and `check`, quoted as errors are. Never an
      error: building a program already refuses two of the same, and code ported from Haskell
      has them. Only for the program's modules (next to it, or in `-i` or `HAGO_PATH`), not the
      library's nor a package's, which its user cannot change; nor for `Main`, which nobody
      imports. It found one, in `examples/Data/Json.hgo` (`MonadFail Parser`), now a function.
      `orphans/` has the test, and `check.sh` that a package's are not warned of.

- [x] **Type arguments, and floating-point literals in hexadecimal** (2026-12-16), two ideas of
      the comparison that were decided: GHC2021's `TypeApplications` and `HexFloatLiterals`.
      - **`read @Int`.** The `@` is told from an as-pattern's as a bang pattern's `!` is from the
        operator: a space before it and none after. `ETypeApp` goes as far as the type checker,
        where a name is instantiated with the types given unified with its variables before its
        arguments are checked (`instantiateAt`), so the core, specialisation and the Go know
        nothing of it. A wrong kind, an argument too many and a name without a signature are
        errors at the argument, and so is a constraint one does not satisfy, which shows the
        signature that asks for it. An ambiguous type suggests it (`convert @_ @T`).
      - **The order is GHC's:** a signature's variables from left to right, its context first.
        A scheme had those of the type first, so the order of `Forall` changed, and `:type f` and
        the signatures in errors show the constraints in that order (they went by the type, so
        `traverse` showed `Applicative f` before `Traversable t`). Of the 478 names of the
        Prelude and the library that GHC has too, checked against `ghci`'s explicit `forall`s,
        all agree but ten whose type is another (over lists, and not any `Foldable`). Decided
        here: `{ size :: s } r` is `s` and then `r`, as it is written; a constructor declared by
        its signature takes the signature's order, and `hago doc` and `:info` show its type with
        `where` when that is not the parameters'; and a synonym counts as what it stands for, so
        a lens's `f` comes before its own variables, where GHC puts the variables of the
        `forall` last. GHC's was not kept because nothing Hago shows has the synonym: the order
        would be one that no signature says. `hago diff` compares the order too, so swapping two
        constraints on different variables is a change now.
      - **Local definitions** take them when they have a signature. Their variables are
        unification variables until the definition is generalised, so the environment keeps what
        each is in the scheme (`envLocalSigs`). The variables in scope keep their kinds, which a
        type argument is checked against (`envSigKinds`).
      - **`0x1.8p3`** is read exactly, and rounded once to the nearest `Double`, half to even;
        an exponent no `Double` has is not computed with (`0x1p-99999999999` is 0, where GHC
        fills the memory). It is a `TFloat` as a decimal one is, so a `Double` before anything
        else: at `Rational` it is exact up to 53 bits. Carrying a fraction in the syntax to have
        the rest was not worth it. The underscores GHC allows before an exponent are read in
        decimals too (`1_e3`, which was `1` applied to a hole).
      - **Found on the way, and fixed:** a decimal literal in a pattern was a `Double`'s only, and
        is at any type with `Eq` and `Fractional` (`CPFrac`); one too big for its type
        (`1e400`, or `1e39` at `Float`) made Go that Go refused, and is its infinity, as in GHC;
        one at `Float` was rounded by Go from the `Double`'s shortest text, which could be the
        next `Float`; and `read "0x10"` was `Nothing` at every number, and is 16, as in GHC, whose
        `read` takes no hexadecimal fraction either. `Numeric` has `showHFloat`; GHC has no
        `readHFloat`.
      - **Left out:** type arguments in patterns, which bind type variables in GHC, and after a
        value argument, which would need types with a `forall` inside.
      - **Checked** against GHC 9.12 on programs with some 240 type arguments and on 40 lines
        of literals, with the least and greatest numbers and the ties at `Double` and `Float`;
        and `fuzz/` writes the type arguments of one call in seven, in the order of the
        signature: 400 programs printed the same in GHC but one that GHC refuses, and 1,148
        mutants were rejected by both (`examples/type-applications.hgo`,
        `examples/hexadecimal-floats.hgo`, `rejected/type-argument-*.hgo`,
        `repl/type-arguments.txt`).
- [x] **`hago test`** (2026-12-16), like `go test` (`Hago.Test`, and
      [Tests](docs/guide/02-using-it.md#tests)). A test is what a `*Test.hgo` file exports whose
      type is a `Property` or a function that gives one: the type checker's types say it, so
      there is no prefix and no list. A `Main` made as text runs them, and is never written in
      the user's directory: Go sees the program through `-overlay`, as at the prompt.
      - **One program for the files of a directory, and a process for each file.** Compiling and
        linking cost the same for one file as for ten, nearly: ten test files of four properties
        take 3.8 s, one 2.6 s (`hago run`, 2.4 s), and the ten, a program each, 21 s (minimum of
        four, interleaved, on a busy machine; with it quieter, 1.8, 1.5 and 9.3 s). Isolation comes from elsewhere. The
        files that do not compile are found by halves and said; if the program cannot be made
        (two files with the same instance of `Arbitrary`, which is common, or Go that Go
        refuses) or fails before its first test (a value at the top of a module), it is made in
        two halves, and so on. A test that ends its process (`exitWith`, the stack, a thread, a
        deadlock) is known because the program writes each test it starts and ends in a file
        beside it, and the rest run in another process.
      - **A test without arguments is a value at the top of a module,** computed when the program
        starts, so one that failed took every other with it. `hago test` compiles the tests
        themselves as functions (`tbShared`), computed when each is run.
      - **`-seed` is the same for every test,** and not a seed for each made from one, so that a
        test fails the same alone (`-run`) as among the others, and as `replay` in
        `quickCheckWith`. `-run` is matched by Go's `regexp`, in the program.
      - **In `Test.QuickCheck`:** a property with no random argument is tested once, and
        `==>` that discards it gives up at once, as Haskell's does, which is seen when it runs
        (`Outcome`), so `forAll` without arguments is still tested a hundred times; `once` is not
        needed. `ioProperty`, for tests that run actions, without shrinking the arguments of a
        property the action gives, as Haskell's. A `Result` has `numTests` and `output`, and
        `Args` has `chatty`, Haskell's names.
      - A value with a test's type that cannot be one (polymorphic, or without `Arbitrary` or
        `Show` for what it takes) is a test that fails saying what to do, looked for in the
        instances before any code is made.
      - `hago diff` leaves a package's tests out of its API.
      - **Left out:** a time limit (Go has ten minutes), running files side by side (they may
        share a port or a file), a bubble of `testing/synctest`: it only starts from a
        `*testing.T`, so the program would have to be one of `go test -c`.
      - Found on the way: a top-level list of constants takes Go long to compile (one of 80
        elements, 17 s; of 20, 0.5 s), its cells made in functions one inside another. The
        program made here uses a function instead; the lists are left as they are.

      `check.sh` runs `hago-test/`, whose files fail in each way above, compares what is said and
      that nothing is left there, runs a failure again as it says, and runs
      `packages/shapes/ShapesTest.hgo` (`examples/run-tests.hgo` has the library's part).

- [x] **`Data.Json` and `Data.Csv`** (2026-12-16).
      - **How a document is read** (`runtime/lib_json.go`): it is checked whole in one loop,
        with a stack of its own, and each value is written down in one slice, its kind and
        where its text is. A `Decoder` is a function of a place in that slice. So a number is
        read from its text at the type asked for, a value nobody reads costs nothing more, an
        error keeps only its place, from which the path is worked out when it is shown, and no
        document overflows the stack: past 10,000 levels, `encoding/json`'s limit, it is an
        error. It uses neither `encoding/json` nor `jsontext`, and `Decoder` is abstract, so
        either can come in under it.
      - **Why not a tree first,** as aeson's `Value`: records are read without making it, and
        `Json`, the data type to match on, is made from the same slice as it is read. On the
        3.7 MB of `bench/json-input.go` (the whole program, the minimum of fifteen interleaved
        runs, with other work on the machine; Go 1.27):

        | | `Data.Json` | `encoding/json` | `examples/json.hgo` | `jq` |
        | --- | --- | --- | --- | --- |
        | any document, its values counted | 20 ms | 44 ms | | |
        | into records | 27 ms | 28 ms | | |
        | any document, written indented | 31 ms | 69 ms | 204 ms | 89 ms |

        An array of 300,000 arrays of ten `Int`s (17 MB) takes 0.28 s, and 0.22 s with
        `encoding/json`. It was 0.40 s: `append` growing the slice of values was a third of it,
        which is now grown by what is left of the text (four times at the most), and the list
        of an array is made in one block, since it is made whole.
      - **Writing** adds to one `[]byte`. A derived instance has, besides `toJson`, a method
        that is not exported and writes the fields with what goes between them already joined:
        the records above are read and written in 40 ms, and in 55 ms through the `Json`.
      - **`deriving`** (Hago.Derive) calls functions of the module by their internal names, as
        `Ix` does. The form is fixed: a sum is an object with a `"type"`, TypeScript's and
        most APIs' tagged union, with the fields beside it; aeson's `tag` and `contents`, and
        Rust's `{"Circle": {...}}`, were the others. A type is what it wraps by its shape and
        not by `newtype`, as everywhere in Hago, but a field with a name makes it an object,
        since `data Settings = Settings {theme :: String}` must read `{"theme": "dark"}`.
        `data'` is `"data"`, for the keywords only, as no record could have such a field.
        `Nothing` is written as `null`, so that an object always has the same fields.
      - **`absent`**, a method of `FromJson` that is not exported, says what a missing field
        is, so that `field` works for a `Maybe` and for a parameter that turns out to be one,
        without another function and without looking at the type when deriving.
      - **Checked** against `encoding/json` with Go's fuzzing (twelve million documents,
        numbers and doubles: what is valid, what is read, written and indented). They differ
        on purpose on text that is not UTF-8 and on half of a surrogate pair, which are errors
        here and U+FFFD in Go, and on a byte order mark, which is skipped.
        (`examples/json-values.hgo`, `json-errors.hgo`, `rejected/derive-json-*.hgo`.)
      - **`examples/Data/Json.hgo` is `examples/Text/Json.hgo`,** since a module next to a
        program comes before the library's, and no example could have imported the library's.
        `examples/json.hgo` and `bench/` are the same otherwise.
      - Left out: options for `deriving` (an instance by hand has any form); a `Map` whose keys
        are not `String`s; `Rational`; a document larger than the memory; a warning for a field
        that the type does not have.
      - **`Data.Csv`** is over `encoding/csv` (`runtime/lib_csv.go`). Rows are lists of
        `String`s of any length, and `named` makes each a `Map` by the header and refuses one
        of another length: a class to read rows into records would be a second `FromJson` for
        little. The separator is one of four and not a `Char`, for which a quote or a line
        end would be an error in `encode` too. `withFile` gives the rows as an `Iter` that opens
        the file each time it is gone through, so the header can be read first and the rest
        after; two million rows (64 MB) take 0.33 s in 38 MB, and 0.19 s with Go alone. A row
        with one empty field is written `""`, where `encoding/csv` writes an empty line, which
        it does not read back. (`examples/csv.hgo`.)
      - Found on the way: `hago doc` said "for every tuple up to fifteen elements" of any class
        with an instance for a triple, which `Ix`, `Key` and `Arbitrary` do not have.
- [x] **Cancellation** (2026-12-16), cooperative, as Go's `context`. `race` let the loser go on to
      its end. Now `race`, `concurrently`, `mapConcurrently`, `withAsync`, `cancel` and
      `System.Timeout` tell a thread to stop, and it does where it waits: `threadDelay`, MVars,
      channels, `select`, `wait`, standard input, `readProcess`, `Network.HTTP`, `yield`
      ([Cancellation](docs/guide/14-concurrency.md#cancellation)). The decisions:
      - **`try` does not stop it,** as it does not stop `exitWith`. The other way, `forever (try
        (takeMVar box))` would fail for ever at each wait, at full speed.
      - **Nothing cancels a cleanup** (Go's `WithoutCancel`), where in GHC a masked cleanup can
        still be interrupted while it waits. There is no `mask`: a thread is cancelled only where
        it waits, so never between an acquisition and its `bracket`.
      - **What waits stops though it had not to,** so that a loop that always finds something to
        receive ends; but not `putMVar` in an empty box, or a value taken could not be put back.
        `modifyMVar_` and its kin put it back when their action fails or is cancelled.
      - **`race` waits for the loser,** as Haskell's does: no thread is left, and the cleanups are
        done. A loser deep in a pure computation, or in a Go function that takes no context, holds
        it up; `async`, whose thread nobody waits for, is how to leave one behind.
      - **`async` and `forkIO` inherit nothing,** as in Haskell. Had `async`, one started in an
        action that won its race would have been cancelled when the race ended.

      How a thread finds its context: in the goroutine's pointer for the profiler's labels, the
      only thing Go keeps for each goroutine and gives to the ones it starts. Reading it is 0.5 ns,
      through `go:linkname` to two functions that Go promises not to change, for the packages that
      do this already (go.dev/issue/67401); checked with Go 1.25, 1.26 and 1.27. Measured against
      it: a table by the goroutine's number, which only a stack trace says, 5.5 µs a look and 75 µs
      a thousand calls deep; a parameter of every action, 0 to 2% in loops of IO, within the noise,
      but another type for `IO` in every program and in the Go of every package.

      The contexts are a small tree of the runtime's (`rt_scope`), and Go's are made from it when
      Go code asks (`Control.Concurrent.Context`, and `withContext` for one that Go gives, as a
      request's). With Go's alone, a tree of a million `concurrently` took 2.7 times what it did;
      it takes 1.3 now (0.17 s → 0.22 s). `race` takes 26% less than before and `mapConcurrently`
      46%, which no longer make an MVar for each result. What a program pays: nothing without
      these functions (the compiler says so to the runtime, `rt_cancels`); with them, some 100 ns
      each time a thread that can be cancelled has to wait on a channel and 70 on an MVar, so two
      threads of `concurrently` that do nothing but pass a value to each other take half as much
      again; and `modifyMVar_` 10 ns more, to put the value back.

      A goroutine that Go starts takes the pointer of who started it, and may outlive it, as a
      pool's does: one is told from Hago's threads by what is at the bottom of its stack, looked at
      only in a program that gives Go functions to call, and nothing cancels it but a
      `withContext` of its own.
      (`examples/concurrent-cancel.hgo`, `concurrent-http.hgo`, `cancel-input.hgo`,
      `failing/concurrent-failure.hgo`.) Left out: files and pipes read through a `Handle`, which
      are not told; the rest of the async package (`waitEither`, `link`).
- [x] **Long tables of constants compile at once** (2026-12-16). A list of constants was a cell in
      a function called inside the one of the cell before it, and Go took a time that grew with the
      cube of the depth: 1 s for forty numbers, 8 s for eighty. Found while making
      `hago test`. A list of four values or more is made now from a slice of them (`rt_listOf`),
      and any other cell whose lazy fields are known already (a list of the program's own) by
      statements before the ones of the cell it is in (`genCellAs`): eighty numbers and five
      thousand both take the 0.16 s of any small program (`examples/constant-tables.hgo`).
- [x] **Small things found by the work above** (2026-12-16).

      *Local functions with a constraint of the function around them* are as general as their
      signature says: in `describe :: Show a => a -> ...`, a local `tag :: Show b => b -> String`
      that shows the `x :: a` too can be used at two types. They stayed monomorphic because the
      dictionary of `Show a` belongs to `describe`; now such a function is moved to the top as the
      others, with the dictionaries around it that it uses as parameters of its own (`withLifted`),
      which specialisation removes as any. Only with a signature: generalised without one too, the
      `count` of `examples/sieve.hgo`, over any `Num`, left the `cross` it calls as a closure and
      took five times as long. No other example's Go changed (`examples/local-constraints.hgo`).
      Found on the way: a local function with a signature defined by a `\case`, using a variable
      from outside, was Go that Go refused.

      *`forall` at the start of a signature*, at the top, local, of a method, in an instance and of
      a constructor. It stays in the syntax tree and gives the order of the type arguments, which
      `:type`, `hago doc` and `hago diff` show when it is not the one they would have; its
      variables are new, and it must name them all. Anywhere else it is refused as the rank-2 type
      it is, and `RankNTypes` and `ExistentialQuantification` say what there is instead. The
      signatures in an instance were read and ignored, even a wrong one: they are checked
      (`examples/explicit-forall.hgo`, `rejected/forall-*.hgo`, `instance-signature*.hgo`). Left
      out: a `forall` on an instance, in a foreign import and in an annotation.

      *Pattern guards whose type only the body fixes*, `| Just n <- read s = n`: a guard's
      qualifiers are in the condition and again around the body, each checked on its own, so one
      copy was ambiguous. The second is now joined to the first (`sameAsBefore`,
      `examples/pattern-guards-types.hgo`).

      *An infinite type* is a type mismatch as any other, with the unknown types named and a hint:
      "expected a, got (a, [b])", and that a pair was given where its first part goes. The hints,
      for an element and its list too, are there for known types as well.

      *The least integers* (`-9223372036854775808`, and at `Int64`) are one literal with their
      minus, when the number without it is too big for an `Int`; smaller ones are still negated,
      as a `Num` of one's own can tell. The upper half of `Word64` works, in patterns too, and what
      fits no type is refused with its range (`examples/integer-limits.hgo`).

      *`hago run` writes nothing in the Go module*, as the REPL and `hago test` did not: one
      `goBuild` with an overlay for the three, instead of a `.hago-run-PID` that a kill left.

      *The cache, read faster.* `hago check` of a program that imports `Data.Json` took 0.18 s,
      half of it parsing the library's sources to know what they import and most of the rest
      decoding the bodies of every definition. Only the sources' headers are parsed, and a body is
      decoded when it is looked at: 0.10 s, and for the rest `hago check` takes from 20 to 35%
      less and `hago build` from 10 to 20% (medians of ten, interleaved).

- [x] **An HTTP server** (2026-12-16), `Network.HTTP.Server`, over `net/http`
      ([HTTP servers](docs/guide/17-http-servers.md)). `main = serve ":8080" [route "GET
      /hello/{name}" hello]`, with a handler that is a function `Request -> IO Response`.
      - **Routes are Go's `ServeMux`**, asked which route takes a request (`rt_httpMux.pick`); the
        module runs the handler. So `routes`, which makes one handler of a list, is the same code
        without a server: middleware goes around all of them, 404s included, and tests are
        `answer`, with no network.
      - **One `Request` and one `Response` for the client, the server and the tests,** in
        `Network.HTTP`. The client gained `send`, for any method and headers, and the headers of
        what it gets. This breaks a program that builds a `Response` by hand or shows one: there
        are two more fields, `headers` and `source`. `source` is what a stream or a file puts there
        (`Written`), and is why `Show` and `Eq` are by hand. Two types were the other way: the
        server's abstract, with a function for each field, and two `Response`s in a test. `body ::
        Body` would have made every `r.body` a match.
      - **The body is read before the handler runs,** so a `Request` is a value: `r.body` is a
        `String`, `decode r.body` the JSON, `formValue` is pure, and 413, 408 and 400 are answered in
        one place. Go looks for a client that left only after the body was read, so a handler
        that did not read it would not have been cancelled. An upload must fit in memory, under
        `maxBody`.
      - **`pathValue` gives a `String`,** and fails if the route has no such name, where Go gives
        `""`: the route and the name are both the program's.
      - **A handler runs on `net/http`'s goroutine,** and `rt_startedByHago` knows it by the function
        at the bottom (`rt_httpHandle`), so a failure in a nested callback (`strings.Map`) is a 500
        too, without a thread for each request. It runs under the request's context. With part of
        the answer sent, the connection is cut, as Go does, for the client to know.
      - **Stopping.** `serve` ends on SIGINT and SIGTERM and returns, as a Go programmer writes with
        `signal.NotifyContext` and `Shutdown`; it does not exit, so that what is around it cleans
        up and two servers end side by side. `serveOn`, for tests and for a part of a program,
        leaves signals alone. Both stop when their thread is cancelled. Ten seconds for what is in
        progress, then it is cancelled, and a second more: unlike `race`, it does not wait for
        ever for a handler in a long computation, or a container could not be stopped.
      - **Limits by default,** and `WriteTimeout` is not Go's, which counts from the request and cuts
        a long download or a stream: the deadline is put off before each part is written
        (`extend`).
      - **Files** through `os.Root`, so no name leaves the directory; no listings, and nothing that
        starts with a dot, which Go's `FileServer` sends. `logged` writes its line after a file or
        a stream is sent, when its status is known.
      - **Cost:** with 64 connections, 564,000 requests a second for a text and 470,000 for ten
        records as JSON; Go's 615,000 and 519,000 with `GOGC=800`, about what Hago's runtime sets, and
        332,000 and 160,000 with its own (`bench/http.sh`). 40 allocations and 3.5 KB for the text,
        where Go makes 21 and 2.2 KB.
      - **A client that leaves, and threads that are not its request's.** A stream's `write` can be
        called from any thread, and at first it cancelled whichever called it, which ended the
        program if it was a `forkIO`'s; and a thread left behind by a handler went on writing in a
        buffer that `net/http` had given to another connection. Now an exchange is closed, under
        the lock that `write` and `flush` take, before the goroutine goes back to `net/http`
        (`finish`), whose wait for a write in progress is bounded by the client's time to read it;
        `write` cancels a thread only if it runs under the request's context (`rt_stopUnder`
        looks for it among the ones it is under), and is a failure on any other. That failure
        has a type in the runtime (`rt_left`), with whose client it was, so the handler of another
        request answers 500 and reports it, where comparing the message took it for its own. Where
        nothing stops it, it ends the thread and not the program, and is said on standard error:
        ending the thread in silence would leave a ticker dead with nobody to know, and dropping
        what is written to who left, with no failure, would leave a loop that writes for ever.
        `wait` keeps it as it was (`rt_rethrow`), and so does a cleanup that writes to the same
        client. The main thread still ends the program. The guide has the way without any of
        this, a channel for each client (`examples/http-chat.hgo`).
      - **Found on the way:** the place of a failure could be a line of the library, when no line of the
        program was below it: `rt_failedAt` looked for `<hago>` at the start of a path that Go
        makes absolute.
      - `examples/http-server.hgo`, which called `net/http` by hand, is `examples/net-http.hgo`.
      - **Left out:** a limit of the body for one route; uploads larger than the memory; names and
        numbers for events; CORS, sessions, templates, compression, WebSockets.

      (`examples/http-server.hgo`, `http-tasks.hgo` with `Tasks.hgo` and `TasksTest.hgo`,
      `http-chat.hgo`, `http-failures.hgo`, `http-leaving.hgo`, `failing/http-route.hgo`. Tried by hand: HTTPS with HTTP/2, clients that stop
      sending or reading, a second signal, a handler that never ends, and Go 1.25.)

- [x] **Programs with threads for WebAssembly** (2026-12-16). Every program with the concurrent
      runtime was refused by Go for `GOOS=js`: to silence the traces of a deadlock it starts
      itself again with `syscall.Exec`, which is not there. Nothing had shown it, since Hög's
      games use the sequential one. `hago build` leaves those lines out when `GOOS` is `js` or
      `wasip1` (`withoutExec`, `Driver.hs`). One Go for all targets would have been better, but
      Go has no name that exists everywhere for it, and a build tag would need a second file.
      With it, threads, channels, `async` and cancellation print in node what they do here, but
      for the count of goroutines at the end, where node's own is one more.
      Found by Vef (github.com/Ragnagrok/vef), web pages in Elm's style, the first Hago package
      of its own repository. What else it missed: `Data.Function` (`&`), `Data.Either`
      (`rights`), a `replace` in `Data.String`, and `.&&.` in `Test.QuickCheck`.

- [x] **What the library lacked, and no more** (2026-12-17). Asked to fill the gaps Vef found
      without names that say the same twice, it was looked at whole first: 1,156 names in 72
      modules, 116 of them in more than one, and all but one for different types. That one was
      a bug: `foldl'` was defined in `Data.List` and again in `Data.Foldable`, so importing
      both made it ambiguous. `check.sh` now fails if two modules define the same name with
      the same type. Added: `Data.Either` (`lefts`, `rights`, `partitionEithers`), `replace`,
      `splitOn`, `strip`, `isSuffixOf` and `isInfixOf` in `Data.String`, and `.&&.` in
      `Test.QuickCheck`. Not added: `Data.Function`, since its `&` was there as `|>`, which is
      what Vef had missed; importing it, `Data.Functor`, `Data.Traversable` or `Data.Text` now
      says where what they have is. The Prelude's `fromRight` is `rightToMaybe`, its name in
      Haskell: there `fromRight` takes a default. (`examples/either-and-text.hgo`,
      `rejected/haskell-module.hgo`.) Left as they are: the pairs of `Control.Lens` that are
      the same function (`preview` and `firstOf`, `views` and `foldMapOf`, `hasn't` and
      `nullOf`), which are lens's own.

### What Go could still give (2026-12-17, measured)

Asked whether Go is used well, each suspicion was tried on its own. What does not help:

- **A copy of every polymorphic function for each type,** and so no Go generics (one line in
  `Specialize.hs`: every type parameter in `hkParams`, but for the functions that
  `CodeGen.hs` knows by name). The examples print the same, and the times are the same or
  within 3%; `hago build` takes a third longer (0.29 s to 0.38 s for `json.hgo`). It would be
  the base of keeping functions and sums by their type.
- **The collector:** with `GOGC=off` none of eight programs is clearly faster, since Go
  collects on other processors. On one processor JSON takes 24% more.
- **`-B`, `GOAMD64=v3`, `-l=4`, `runtimefreegc`:** within the noise, but `nfib` 14% with `-l=4`.

What does:

- **One object for a lazy cell, not two** (done 2026-12-19): the code and what it needs in the
  cell, as GHC's thunks. By hand in Go, 41 to 22 ms for a million cells, and 72 to 32 MB; taken
  from blocks of 64 too, 16 ms. In the compiler, 21% less time and memory in a program of lists
  made by recursion (`bench/lazy-lists.hgo`, 0.66 to 0.52 s, 193 to 153 MB), and the same in the
  ones of the guide, whose lists are mostly loops. A thunk says how it is computed in the two low
  bits of its function's pointer (`runtime/thunk_sequential.go`), so it is two words and not
  three. Three bits were one too many: a function's is at a multiple of 4 in a 32-bit program.
- **A sum's tag in the low bits of its pointer,** which is a pointer inside the object and so
  one Go's collector takes: by hand, rewriting a tree 7.3 to 4.9 ms, in half the memory.
  Tried by hand in the Go of two real programs (2026-12-23), which printed the same and passed
  `-d=checkptr`: `bench/interp-value.hgo` 0.332 to 0.299 s, the same memory; `examples/json.hgo`
  on 3.7 MB the same time, 104 to 96 MB. Not worth the compiler's unsafe code for now: every
  place that makes, compares or passes as `any` a sum of several constructors would change.
- [x] **`unwords` and `unlines` of a list written out are its elements joined with `++`**
      (2026-12-23), each in a let of its own, checked as a `String` where it is written: no
      list, and no tail that waits. `unwords [show i, "ana", "placed", show (i * 3)]` three
      million times, 0.82 to 0.22 s, as written with `++`; the five sessions of the shop that
      Opus wrote, on 40,000 commands, 1.36 to 0.81 and 0.93 s, the same output. A third of its
      time was one `unwords` of four words for each order (`writtenList`, `joinedWith` in
      `Typecheck.hs`). Agents write `unwords [..]` and `unlines [..]` some 75 times in 34,000
      lines of the benchmarks.
- **Cells taken from blocks of 64,** over the cell of one object: tried by hand (2026-12-23) on
  every cell of the Go of two programs, which printed the same: `bench/lazy-lists.hgo` 0.454 to
  0.445 s and `examples/json.hgo` 0.222 to 0.210 s, the same memory. Not worth it: the
  allocator would have to be one per thread, or take a lock, not to be a race in a program
  with threads, and a cell that lives keeps its 64.
- **Functions of two arguments that are not curried:** 21.7 to 1.0 ns for a call to one that is
  not known.

### A profile for Go, made without running the program (2026-12-17)

- [x] **`Hago.Profile`.** Go inlines a function up to a cost of 80, and one a profile says is
      hot up to 2,000. hago writes a profile in which every call between the program's own
      functions is as hot as any other, from the Go it made, and gives it to the compiler for
      the program alone (`-gcflags=-pgoprofile`; with `-pgo`, Go compiles its libraries for it
      too, 2 s for each new profile). The form is the text of `go tool preprofile` (`GO
      PREPROFILE V1`: a caller, a function it calls, and the call's line from the caller's first
      with a weight), which is Go's own and may change: hago builds again without it then.
      `check.sh` fails if the Go it runs with does not take it.
- [x] **Which calls,** each measured: calls in what is copied into a function count as the
      function's, at their own lines, so a function is given its callees' calls too (`Data.Map`
      10% less without them, 32% with them; a third level adds nothing). Calls to the runtime,
      and from closures, add nothing. A smaller limit (800, 400) loses half of it.
- [x] **Copies of first-order polymorphic functions.** Go names the copies it makes of a generic
      function by the shape of their types, so a profile cannot name `Data.Map`'s `balance`.
      `Specialize` copies for each type the functions that neither take nor give functions, and
      all the type parameters of one it copies already for some, but for the list functions that
      code generation finds by name. Copying everything gave the same times and 40% more Go for
      the JSON program, whose parsers are closures; this, 1%.
- [x] **What it gave** (`bench/run.sh`, the median of nine): `Data.Map` and `Data.Set` 0.34 to
      0.23 s, `fib` with `map` 0.12 to 0.08 s, `nfib` 0.33 to 0.29 s, the sieve on a map 2.6 to
      2.3 s, frequencies on a map 0.20 to 0.17 s, the rest the same. `hago run` of the JSON
      program takes 0.60 s, from 0.56 s.
- [x] **`hago build -o NAME` makes an executable** when `NAME` does not end in `.go`, so that
      what `hago run` builds with can be had without running; `GOOS` and `GOARCH` work as for
      `go build`.
- [x] **A type hidden in functions without a constraint.** `wrap x = Any x` was refused, since
      each type hidden has to be known; now a function has a copy for each type it hides, itself
      or through what it calls (`examples/existentials-any.hgo`, refused before).

### Threads that are stopped, with TinyGo (2026-12-18)

- [x] **`HAGO_GO=tinygo`** writes Go for TinyGo: `Int` is `int64`, as `HAGO_INT=64` made it, which
      is now only how `check.sh` tries that without TinyGo; and what the runtime asks of the
      goroutine it is on is another (`runtime/goroutine_tinygo.go`). Go keeps the scope of a thread
      in the labels of its goroutine, which TinyGo does not have, and knows what is a thread by its
      stack, which TinyGo does not tell. TinyGo says which goroutine it is (`internal/task.Current`),
      so a table has both, of those of which there is something to know. A goroutine does not get
      its maker's scope there, which is what a thread of Hago's starts by leaving anyway.
- **With TinyGo** in Node, `timeout`, `race`, `withAsync`, `cancel` and the cleanups of what they
  stop now print what they do with Go. Of the examples with threads, those that still differ use a
  network or a process, and `memo-weak`, whose values TinyGo's collector had not taken yet.
- The Go of a program that is not for TinyGo is what it was.

### What Vef's addresses and a page left open needed (2026-12-18)

- [x] **`hago diff --calls OLD [NEW]`** (`Hago.Wire`): which calls (`Network.HTTP.Call`) stop
      working for a client of the old version when the server is the new one. What a call takes is
      written by the old side and read by the new, and what it gives the other way round, so each
      is compared in its own direction, by the forms `Data.Json`'s deriving gives, and not by
      whether the types are equal. It exits with 1 if one breaks, for a script that deploys, where
      `hago diff` only reports. Tried against a real server of `packages/calls/v2` and a client of
      `v1`: the calls that failed were those it said. Instances by hand are compared as they are
      written (with the positions taken out), and one that changed is for a person to look at.
      - Not seen, and said in the guide: who may make a call, since `Anyone` and `Signed` are in the
        server's values and not in the types.
- [x] **`percentEncode`, `percentDecode`** in `Data.Encoding`, and **`orPage`** in
      `Network.HTTP.Server`, which answers with a page where there is no file: for programs in a
      page with addresses of their own, as Vef's `pages`. `orPage` leaves a 404 for a name with a
      dot, or a missing script would come back as HTML.
- [x] **`read` at `Int` without `math/big`:** the lexer read `0xFF` with it, so each program that
      read a number had it, 40 KB compressed of a page with TinyGo. It now converts by hand, checked
      against `math/big` with 200,000 numbers of up to 80 digits.

### Pages built with TinyGo, and an Int of 64 bits there (2026-12-18)

- [x] **Why:** Vef's table of rows is 746 KB compressed with brotli, of which 636 are what any Go
      program has. `wasm-opt` takes 1% off. TinyGo 0.45 makes it 137 KB, as fast in the table's
      operations (the median of eleven: 1,000 rows made in 61 ms, from 60; 10,000 in 499, from
      521), and starts in half the time; a build takes some 5 s.
- [x] **`HAGO_INT=64`:** TinyGo's `int` has 32 bits in WebAssembly, so `Int` as `int` gave wrong
      answers without a word. Now `Int` can be Go's `int64`, and `Word` its `uint64`, which
      `CodeGen` writes and the runtime names `rt_Int`: an alias of `int` otherwise, so the Go of
      a program is what it was. What Go's standard library takes and gives is converted at the
      call, by the package of the symbol (`standardInt`); another package names Hago's `Int`, as
      Vef's does by build tags. Tried first and not kept: `rt_Int` for every `int` of the
      runtime, which moved the conversions to its insides, 1,600 of them.
- [x] **Checked without TinyGo:** every example is built with `HAGO_INT=64` for `GOARCH=386`,
      whose `int` has 32 bits too, and run, and prints the same (`examples/int-width.hgo` has
      Ints beyond them). It found `Word`, reading an `Int`, and an exponent of JSON's.
- **With TinyGo itself,** in Node, 105 of 130 examples print the same, and Vef's 28 pages pass
  their browser tests. The others: 7 use files or run
  other programs, 4 use the HTTP server (`os.OpenInRoot`), 3 recurse
  deeper than a browser lets any program; and 11 stop threads, which came after (above).

### Calls with types between a server and its clients (2026-12-17)

- [x] **`Network.HTTP.Call`:** a record over what each field is, `data Api f = Api {add :: f New
      Task}`, which a client and the server import. The server fills it with `Answer`s
      (`Anyone`, `Signed`, `Only`), so one it does not answer does not compile; `callRoutes`
      makes a `POST /calls/NAME` route of each, which reads JSON at the type the field says and
      refuses (415) a body that is not `application/json`, so that another site's form cannot
      make a call. `call` makes one with Go's client; Vef's `ask`, with the browser's. Option A
      of the analysis of 2026-12-17, after a prototype that ran in a browser.
- [x] **`deriving (Calls)`** names each call after its field and makes the list of routes, so no
      name is written twice and no route can be left out (`Hago.Derive`, by the class's internal
      name, as `Data.Json`'s). The record has to be of one constructor, over one parameter, every
      field that parameter of two types (`rejected/calls-not-a-record.hgo`).
- [x] **`()` is JSON:** `[]`, as an empty tuple, for a call that takes nothing.
- [x] **A program gets the parts of the runtime of the types it has, not of every type of the
      modules it imports.** A Vef page that imported the module of calls, whose `Response` can
      hold what a server writes to, got Go's whole HTTP server: 1.22 MB compressed instead of
      0.81. The Go of data types the program never has is left out too, but the Prelude's, which
      the runtime may name.

### Empty lists in a row (2026-12-17)

- [x] `concat`, `concatMap` and a comprehension whose last generator is a list called inside a
      call for each empty list in a row: some 700 ended a browser's stack, and ten million Go's.
      A fold whose step gives one list before its rest is now the loop a comprehension of
      elements already was (`fuseFoldrLazy`), so it goes on past the empty ones; a list with
      elements is followed by the rest, suspended. `concatMap` goes over `toList` for every
      container. Lists that are not empty take a fifth less time too
      (`examples/empty-lists.hgo`).

Rough edges found on the way, and fixed afterwards:

- [x] **Errors in type signatures have a location.** A signature keeps where it starts, as the
      other declarations do, so a context with the wrong number of types, an unknown class or an
      unknown type is reported at `file:line:column` and quoted, in a top-level, local or
      method signature (`rejected/signature-*.hgo`). Fixed on the way: a local signature's
      context was not checked at all, so an unknown class there compiled.
- [x] **The check for values defined in terms of each other counted every branch** of an `if` or
      `case` as evaluated, and every function a value mentions as called, so it rejected
      Haskell's memo idiom (`memo = map fib [0 ..]`, with `fib` reading `memo`) and cycles
      through a branch never taken. Now it rejects only what is certainly needed (not in a
      branch, a function only when called with all its arguments); the other values in such a
      group are each a cell (`rt_cell`, without a lock: they are all read at the end of `init`,
      on one goroutine), computed when first read, and a cycle the program does take fails at
      run time with its line (`examples/memo.hgo`, `failing/value-cycle-taken.hgo`). Values
      whose references are all under a lambda or in a lazy field (`ones = 1 : ones`) stay plain
      variables, and the Go of every other example is unchanged.
- [x] **A binding a later guard uses was computed before the first guard when an earlier guard
      shared a binding with it** (`| n == 0 = .. | avg > 10 = .. where avg = s `div` n` divided
      by zero). Code generation now computes each of a row's bindings just before the first
      guard that needs it, in the same Go block, so the guards after see it: once, and only
      after the guards before have failed (`examples/guards-where.hgo`). This replaced
      splitting the row in two, which matched its patterns again.
- [x] **A record update that changes a type parameter some other field fixes** names the field
      that keeps it (`rejected/update-kept-parameter.hgo`): each new value is checked as if every
      parameter could change, and then joined with the ones kept. When the record's type is not
      known yet (`let p = Pair 1 2 in p { first = "one" }`) the error is still the one the join
      causes later (`no instance for Num String`), as in GHC.
- [x] **A local function moved to the top is called through curried closures, and its self tail
      call is not a loop.** No longer so: since local functions that are only called are lifted
      with their arguments, a generalised `go` (the incremental sieve over `(Ord, Num)`, one used
      at two types, one capturing a variable) is a loop and counts to ten million. Fixed on the
      way: a generalised local function had no place in the source, so a Go failure in it was
      reported at `main` (`failing/lifted-local-failure.hgo`).

## Haskell 2010: what the audit found

Bugs, each reproduced, and fixed (2026-12-05):

- [x] **A numeric literal pattern at `Integer` or a `Num` of one's own crashed the compiler**
      (`codegen: unknown variable inst_Num_Integer_m_fromInteger`): the `(==)` and
      `fromInteger` such a pattern is compared with were not counted as used, so the copies
      made of them were dropped (`coreRefs` now looks in patterns; `examples/literal-patterns.hgo`).
- [x] **A local value defined in terms of itself read Go's zero value** (`let z = z + 1`
      printed 1). Refused now, as at the top level, and also when the cycle is only through a
      branch or a function it mentions (`memo = map fib ..`), since a local value has no cell
      to fail at run time; under a lambda, in a lazy field, and values that are functions
      (a `State` action) are fine (`examples/local-recursion.hgo`,
      `rejected/local-value-cycle*.hgo`).
- [x] **Local fixity declarations leaked or were lost:** one in a `where` held in the whole
      module, one in a `let` nowhere. They hold in their scope now, for reading operators and
      for the check of operators side by side, and a module's interface keeps only its
      top-level and class ones (`examples/fixity-scopes.hgo`, `rejected/fixity-local-conflict.hgo`).
- [x] **A fixity declaration in a `class` body was ignored:** the renamer left its operator
      unqualified.
- [x] An `Int` literal too big for an `Int` is Hago's error, at the literal, with a hint to
      make it an `Integer` (`rejected/literal-too-big.hgo`); Go refused the constant before.
- [x] Derived `Read` reads infix constructors, at their precedence (`readInfixes`, which reads
      each operand once, for those whose left field is the type itself; `readInfix` for the
      others), so `read (show e)` gives `e` back (`examples/read-infix.hgo`). Found on the
      way: copying a function for the function it is given (`Hago.Inline`) took a local
      function's own parameter for the copied one, since both were `_arg0` inside, and the Go
      did not compile; the body's names are made distinct first (`examples/inline-local-params.hgo`).
- [x] Sections the Report refuses are refused (`(+ 1 + 2)`, `(1 + 2 *)`), with what they are
      not; an operand in parentheses is one operand (`rejected/section-*.hgo`).

What was left, decided one by one (2026-12-05); what Hago leaves out is in
[docs/status.md](docs/status.md), under "Left out on purpose":

- [x] **Language, small** (done 2026-12-05): negative fractional literal patterns (`-1.5`);
      Unicode symbols and punctuation in operators (`⊕`, `∘`); `main :: IO t` for any `t`,
      its result dropped, and `main = pure ()` without a signature (its monad was ambiguous);
      `module Main (foo)` without `main` refused; clear messages for `~p`, a context in an
      expression's signature, `default (...)` and a context on a data type
      (`examples/haskell-2010-syntax.hgo`, `rejected/lazy-pattern.hgo` and the others).
- [x] **Prelude** (done 2026-12-05): the whole of `Floating`, with defaults in terms of the
      rest for an instance of one's own (which defines `asin` or `atan`), and `atan2`;
      `recip`, `properFraction`, `(^^)`, `asTypeOf`, `FilePath`; `seq` and `($!)`, which
      only pass their argument on; `foldl1` and `foldr1` with a `Maybe`; `putChar`, and
      `getChar` and `readLn` with a `Maybe`. The README says that `fromInteger` takes an `Int`
      and that `quotRem` and `divMod` are functions (`examples/prelude-numeric.hgo`).
- [x] **Library, small** (done 2026-12-05): `asum`, `msum`, `MonadPlus` (`mzero`, `mplus`),
      for which a class's variable takes its kind from its superclasses when no method
      mentions it; `mapAccumL`, `mapAccumR`, `unionBy`, `intersectBy`, `deleteFirstsBy`, and
      `Data.List` giving the Prelude's list functions (`L.map`); `isSeparator`, `isLatin1`,
      `isAsciiUpper`, `isAsciiLower`; `rotate`, `rotateL`, `rotateR` and `instance Bits
      Integer`; `Real` for the integers of fixed size; `RealFrac Rational`; `lookupEnv`;
      `exitWith`, `exitSuccess` and `exitFailure` at `IO a` (`examples/library-2010.hgo`).
      Found on the way: generalising a top-level group bound the variables as they were
      before solving, as local ones did (fixed for those before).
- [x] **Data.Char's `GeneralCategory`** and `generalCategory`, from Go's tables (2026-12-05).
- [x] **Data.Ix and Data.Array** (2026-12-05), with `deriving Ix` (enumerations, and products
      as the tuple of their fields, up to five). Each element of an array is computed when it
      is first read (a `Lazy` field in a vector), so an array defined in terms of itself works,
      made with `genArray bounds f` (as in the array package since 0.5.6), whose `f` is a
      `Lazy` parameter, so that a named local function that reads the table is not taken for a
      cycle. `listArray (0, n) [f i | i <- ...]` cannot be that table in Hago: a list's
      elements are computed as it is made. (`examples/arrays.hgo`.)
- [x] **Whole numbers of any size** (2026-12-19): `fromIntegral`, `truncate`, `floor`, `ceiling` and `round` went through an
      `Int`, so past 64 bits they gave another number and said nothing. They are exact, for a `Rational` too
      (`examples/whole-numbers.hgo`, which prints the same with GHC). An agent that wrote a program found it.
- [x] **For agents** (2026-12-19): a check says the errors of every definition, clause and alternative at once, and not
      only the first (`recovering`, in `TcMonad.hs`); `AGENTS.md`, what differs from Haskell and a program with its test,
      which `tools/agents.sh` keeps true; and the rest of the names of containers in `Data.Map` and `Data.Set`
      (`examples/containers-names.hgo`, which prints the same with GHC), so that what a model knows of them holds.
- [x] **For agents, from what stopped them** (2026-12-19). Of eight runs (`bench/agents`), four lost a turn to a name that
      was ambiguous, and all of them one for each module with errors, which were said one module at a time:
      - A name means the nearest thing that has it (`nearest`, in `Rename.hs`): what an import lists, then the program's
        modules, the library, and the Prelude (`examples/haskell-names.hgo`).
      - The errors of every module at once: one with errors still gives the modules that import it what is known of it
        (`compileUnits` and `compileWhatCan`, in `Driver.hs`; `ckBroken`), and one that cannot be read does not hide the others.
      - `hago verify` lays out, checks, tests and builds a directory, and says little; `hago api` says what a module exports, a
        line for each name, or where a name is (`signatures` and `lookUp`, in `Doc.hs`; `verify/`).
      - Taken out (2026-12-23): procedures (`procedure`, `var`, `:=`, `for`, `while`, `break`, `continue`, a `return` that
        ends), and a text between quotes that is a `[Char]` where a list is expected. Each saved agents a few percent, within
        what two runs tell apart, and each cost the language more: procedures a second style beside the functional one, which
        the agents took up in place of folds, and a `return` that ends a procedure and does not end a `do`; the texts, that
        ``c `elem` "aeiou"`` compiled and ``c `elem` vowels``, with `vowels = "aeiou"`, did not.
        And back to `fromInteger` from an `Int`, the decision of 2026-11 (e41baa1 and c84b8e3 made it `fromInt`, and
        `fromInteger` from an `Integer`, for one turn of an agent): an instance written as in Haskell compiles again.
      - From the long project (2026-12-20): `unlines`, `unwords` and `mconcat` of `String`s join in one pass; `foldl'` is in the
        Prelude; and a field is read where its type is known, if its module exports the constructors, though they are not
        imported (`stOpened`; `examples/fields-of-others.hgo`).
      - Haskell's modules `Text.Read`, `Data.Function`, `Data.Functor`, `Data.Tuple`, `Data.Bifunctor`, `Data.Traversable`
        and `Control.Concurrent.MVar`.
- [x] **The HTTP server compresses** (2026-12-23) with gzip what is text, for who takes it so, from 1 KB on
      (`Settings`' `compress`, which is on): where every answer goes to the client (`rt_httpExchange`), so for files
      and streams too. A range of a file is sent as it is, an ETag is a weak one, and an answer whose handler fails
      in the middle is cut and has no end that seems right. Level 5 makes a JSON of orders 17 % smaller than level 1 at
      two thirds of its speed, 300 MB/s. (`examples/http-compress.hgo`)
- [x] **`foreign export go`** (2026-12-23): `foreign export go "Total" total :: Int -> String -> Double` makes of a
      module that is not Main a Go package, whose functions take and give Go's types: slices for lists, `(a, bool)` for
      a `Maybe`, `(a, error)` for an `Either String`, several results for a tuple. A failure in one is a panic with an
      `error`, and a function may be called from any goroutine. With `GOOS=wasip1` the module is a WebAssembly one that
      exports them (`//go:wasmexport`, built as `c-shared`). The parser writes each one as a call of a function of Go's
      with the Hago one as its argument (`withExports`), in a list that takes the place of `main`, so that every pass
      treats them as it does a callback, and `genExport` makes the Go. What a goroutine is running is known now by the
      name of the package it is in, which was always `main`. Types of the Prelude keep their Go names (`Maybe`,
      `List`), so a function cannot be called so, but for `Sum`, `Product`, `All` and `Any`.
      (`examples/go-library`: a Go program, and a WebAssembly module in node.)
- [x] **Two habits compiled as Go would write them** (2026-12-23), found by profiling three shops that agents
      wrote (`bench/agents/long`), which all spent most of their time on what a customer owes. A fold of
      `Map.elems m`, `keys` or `toList`, a comprehension's too, is a loop over the tree, with the nodes above it
      in 32 places of Go's stack, and no list (`PTree` in `CodeGen.hs`); where the list is kept it is made as before,
      since a lazy one would read the map later. And `foldMap`, with a `<>` that looks at both its sides, keeps no
      suspension for each element: `strictStepOf` did not see through a case of two values. `mapAccumL` was
      written without two of its arguments, which made three closures for each call. 60,000 commands, with
      the same output, the median of five: 0.77 s to 0.53, 1.60 to 1.30, and 3.72 to 2.57.
      (`examples/map-loops.hgo`, which prints what GHC's does.)
- [x] **`Data.HashMap.Strict` and `Data.Hashable`** (2026-12-23), on the condition that it measured
      faster than `Data.Map`. A CHAMP trie in Go (`runtime/lib_hashmap.go`), with the names of
      unordered-containers. The first one copied its nodes on every `insert` and lost to a
      `Data.Map`, which a loop builds in place: 0.6 s against 0.2 for a million `String` keys by
      thirty thousand. The owner that the compiler gives to `Data.Map`'s operations is given to
      any function imported from Go that takes one, and with it (`bench/hash-map.hgo`, a million
      operations on keys in random order, milliseconds, one run each on a quiet machine):

      | keys | look up `Int` | look up `String` | insert `String` in a loop | `fromList`, `Int` |
      | --- | --- | --- | --- | --- |
      | 100 | 8, Map 14 | 13, Map 27 | 38, Map 52 | 55, Map 33 |
      | 1,000 | 12, Map 40 | 17, Map 58 | 44, Map 102 | 54, Map 65 |
      | 30,000 | 25, Map 88 | 27, Map 146 | 80, Map 251 | 94, Map 142 |
      | 1,000,000 | 92, Map 293 | 110, Map 649 | 181, Map 868 | 165, Map 384 |

      With `Int` keys that come nearly in order a `Data.Map` is as fast or faster (57 against 84
      to look up in a million), and so is an `insert` that is not in such a loop. The hash is Hago's own and
      has no seed, so that `toList` and `show` are the same in every run: for keys that come from
      strangers, `Data.Map`. `examples/HashMapTest.hgo` compares it with `Data.Map` on random
      steps, also with keys of three hashes only; it found that a node copied for an owner shared
      its other slice with the old one.
- [x] **`Data.PQueue.Prio.Min`, `System.Log`, HMAC, Ed25519 and `Iter.splitOn`** (2026-12-23).
      The queue is a pairing heap, with pqueue's names: as fast as a `Data.Set` of pairs when it
      keeps a hundred thousand (`bench/priority-queue.hgo`), so it is there for what it says and for
      `union`. `System.Log` is `log/slog`, with `Data.Json`'s `.=` for the fields.
      `Crypto.Hash` has HMAC and `sameHash`, which takes the same time wherever they differ, and
      `Crypto.Ed25519` signs; a private key has no `Show`. (`examples/priority-queue.hgo`,
      `log.hgo`, `signatures.hgo`, with the RFCs' examples.)
- [x] **What did not change is not compiled again** (2026-12-23). An executable is kept in the
      cache under a key of all that it is made from (`executableKey`): `hago run` of the same
      program goes from 1.25 s to 0.05, `hago test` from 1.2 to 0.07, and `hago verify` from 1.6
      to 0.35, in a program of a thousand lines. After a change it is about a tenth faster: the Go of an
      executable does not go through `gofmt` (Go is given the same calls in its profile, and what
      it makes runs as fast), and the tests are built with `-gcflags=-l`. Measured and not done:
      the runtime as a package of its own, which would save about 0.1 s of `go build` and lose the
      single Go file; more threads for Go's compiler, which change nothing. What a change costs is the
      specialisation of the whole program, 0.6 s of the 1.7, and `go build`. The cache, which only grew
      (3 GB on the machine this is written on), loses what nothing used in five days. `hago fmt` does not
      check what it did to a file when it did nothing: 0.28 s to 0.16 in fifteen files.
- [x] **`hago fmt` ends when a file's last line is a comment** (2026-12-23): it looked for the code
      after it without an end, and `hago verify` with it.
- [x] **The oldest Go is 1.27, and `Data.UUID`** (2026-12-23). Go keeps its last two versions, so
      1.25 had no more fixes. 1.26 has them until 1.28 is out, but Go gets the version that a `go.mod`
      asks for by itself, and 1.27 has `uuid`. When go refuses a program and it is older than that,
      hago says so. `Data.UUID` keeps one as its text, whose order is that of its bytes: `nextRandom`
      has the name of Haskell's `Data.UUID.V4`, and there is `nextV7`. (`examples/uuid.hgo`.)
      Checked with Go 1.28rc1 too: only `check.sh` had to change, which linked with Go what is made
      for TinyGo, and 1.28 refuses to.
- [x] **`Test.Model`** (2026-12-27): every state that a model reaches, the nearest first, so a rule
      that holds is proved for the model, and one that does not is broken by one of the shortest ways
      there. The idea is from comparing Hago with [Blood](https://blood-lang.org), whose `verify`
      package does it; in Hago it is a breadth-first search over a `Data.Set`, and `always` makes a
      property of it that `hago test` finds. A million states of an `Int` take 1.6 s and 290 MB, the
      most that `always` looks at. Not there: that something ends up happening (liveness), and states
      that are the same but for who is who. (`examples/model.hgo`, `examples/ModelTest.hgo`.)
- [x] **A disk and a clock for tests, in the guide** (2026-12-27): a class with what a module needs of
      the world, `IO` as one instance and a disk in memory as another. It is a way of writing, with
      nothing added to the library: what a fake has to copy depends on the program.
      (`examples/Journal.hgo`, `examples/JournalTest.hgo`.)
- [x] **Files through a `Handle`** (2026-12-05): `openFile` and `withFile` in `ReadMode`,
      `WriteMode` and `AppendMode` (no `ReadWriteMode`), over `*os.File` and `bufio`
      (`runtime/lib_files.go`); `hGetLine`, `hGetChar`, `hGetContents`, `hIsEOF`, `hPutStr`,
      `hPutChar`, `hFlush`, `hClose` work on a file. Opening gives the error as a value;
      `withFile` closes the file whatever happens and gives the error of reading or writing
      it inside as its value too; outside it such an error ends the program. A runtime part
      is now also taken when a data type of the program is one of its types (`Handle`), not
      only when one of its functions is called. Chapter 12 of the book reads a file a line at
      a time. (`examples/file-handles.hgo`.)
- [x] **Data.Complex** (2026-12-05), with Haskell's formulas (`examples/complex.hgo`);
      `magnitude` is scaled since 2026-12-23.
- [x] **`(<>) = f` in an instance** (2026-12-28): it was read as a pattern between parentheses, and was
      no method of the class. A pattern that is only a name defines it (`examples/syntax-instances.hgo`).
- [x] **A local `f = \case ...` is used at several types** (2026-12-28), as `f x = case x of ...` was:
      it was taken for a value, which stays at one. With a constraint and no signature it still does,
      as in Haskell (`examples/locals.hgo`).
- [x] **A name hidden inside a local function** (2026-12-28), found by the example of Líf: a local
      function used at several types is moved to the top with the variables it uses as parameters, and
      its calls to itself passed them by name, so under a pattern that binds the same name they passed
      that one: a wrong result, with no error. What hides one is renamed now
      (`examples/local-shadowing.hgo`).
- [x] **The commas of a guard inside brackets** (2026-12-28): in `map (\case [a] | Just x <- read a, x > 0 -> ...)`
      the first comma ended the block, as one of the brackets would (`examples/syntax-layout.hgo`).
- [x] **A guard in the column of the block before it** (2026-12-28): `| n < 99` under the statements of
      `n | n < 9 -> do` was an error, and now ends the block, as `where` did (`repl/layout.txt`). At the
      prompt, what follows a comment inside `:{` and `:}` is kept: it was all taken for the comment.
- [x] **`die`, `concurrently_` and `race_`** (2026-12-28), as `base` and `async` have them.
- [x] **`refuse`, in the settings of a server** (2026-12-28): how its own answers look, a 404, 405, 413 or 500,
      which were always text. `Settings` has a function now, and so no `Eq` or `Show`.
- [x] **What a module exports, when an import asks for what it does not** (2026-12-28): the closest name, or
      all of them if they are few. And `atomicModifyIORef`, which is `atomicModifyIORef'`. Agents reached for both.
- [x] **`>>` is a method of `Monad`** (2026-12-28), as in Haskell. A monad that has one of its own is told so
      when nobody reads a result: also by a line of `do` with no name, or `_`, and by `mapM_`, `when` and the rest
      (`examples/monad-then.hgo`). Líf sends those statements with the next one, and does not wait for them. The
      Go of who has none is the same.
      `IO`, `ST` and `Identity` have one: a sequence of `modifyIORef'` takes less than half the time, and one of `modifySTRef'` in
      `forM_` a tenth.
- [x] **Whether a goroutine is a thread, without naming its stack** (2026-12-28): `currentContext`, `timeout` and
      the rest looked at the name of each function that was running, a tenth of the time of a server that asks
      a database. The places where it was found are kept, and they are few: a third of that.
- [x] **`f a = \case ...` takes both arguments** (2026-12-28), also when what it gives is an action: a call with both makes no
      closure, and one in `IO` has a run form. A walk of a tree in `IO` takes less than half the time (`examples/lambda-arguments.hgo`).
      What is computed before the lambda, if it costs, is still computed once.
- [x] **A `let` without `in` inside another's brackets** (2026-12-28): in `let ys = [y | x <- xs, let y = x + 1] in sum ys` the `in`
      was taken for the inner one's, and was a syntax error. The same with the `let` of a guard (`examples/syntax-layout.hgo`).
- [x] **A parameter called as a function of the library** (2026-12-28): `later span xs = map (\x -> x + span) xs`, in a program that uses
      the Prelude's `span` too, gave Go that did not compile: the lambda was taken for one that uses nothing from around it
      (`examples/local-names.hgo`).
- [x] **`randomRIO` and `newStdGen` are seeded by the system** (2026-12-28), and not by the clock: two pages opened in the same
      millisecond had the same numbers. `HAGO_RANDOM_SEED` makes a run repeatable, as before.
- [x] **An `MVar` wakes one of those that wait** (2026-12-28), and all only if some of them read it: with 64 that take from one, 2.6 times as
      fast. A server with 300 workers used more than twice the processor when it had one client, for this.
- [x] **Whether a goroutine is Hago's is a mark on it** (2026-12-28), and not looked for in its stack at each wait: that was 4% of a server's time.
- [x] **The Go of a big program is made in less than half the time** (2026-12-28): the backend of Líf's gift
      cards, 10,000 lines with the libraries, took 9 s from its checked modules to its Go, and takes 3.9. The
      passes over the whole program looked for expressions with `Data`, which asks of every node which type it
      is, down to the characters of the names: `HasExprs`, in `Hago.Core`, goes straight to them. And the Go of
      each definition is made apart from the others', on up to eight processors if the program is big, with a counter of its own for
      the names it needs, and is bytes from there on. A small program takes the same.
- [x] **The modules of a program are checked side by side** (2026-12-28), each as soon as those that it imports
      are, and the errors are said in the order of before. Líf's gift cards, from nothing: 1.8 s and not 2.5.
      Two processors are used until the sources are of more than 400,000 characters, and then up to eight: with
      eight from the start `hago check` of a small program took 0.1 s more, as each has a memory of its own.
- [x] **`hago run` and `hago test` build a big program in parts** (2026-12-28), in `Hago.Parts`: a Go package for the
      runtime and the types, and one for each module, so that Go compiles again only what changed. None imports
      another, as Go compiles again whatever imports a package that changed: what a part uses of another is declared
      in it with `//go:linkname`, and a generic function is copied into each part that uses it. After a change of a
      module, the gift cards run in 4 to 10 s, for most modules, and not in 23; in 13 for `Access` and `Account`, whose
      generic queries are copied into all the others. `hago build` still makes one package, since Go copies no function of a
      part into another, which takes up to a fifth more time in most benchmarks, and 80% more in the worst. A program with less
      than 500,000 bytes of Go is built as before, and so is whatever Go does not take in parts. `HAGO_PARTS=always`
      and `never` say it by hand, and `check.sh` builds every example in parts. So that a change in a definition
      leaves the Go of the others as it was, names are numbered in each, and a constant moved to the top is named after
      the definition it was in.
- [x] **What an action does is written once** (2026-12-28). A function that returns an action was two Go functions with the
      same body, the one that makes the action and its run form; now the first makes an action that calls the second, where
      that cannot take more stack (`onlyRuns` in `Hago.CodeGen`): nothing that it refers to comes back to it, and no
      parameter holds an action, a function or a dictionary, which could. The Go of a box office with Líf has 19% less,
      and that of the gift cards 13%. `examples/io-loops-given.hgo` has the loops that come back by what is given.
- [x] **Go compiles fewer functions of a big program** (2026-12-28). The gift cards' Go has 90,000 functions inside others, and Go
      compiled 200,000, since it compiles again those inside a function that it copies into a caller. A call without all
      its arguments was a function for each, one inside another, with the arguments inside: now it is one, of those missing
      (`genApp`), with what is given written in it if it is a variable, a literal or a function (`atHand`). And of a program
      with more than a megabyte of Go, or in parts, Go copies no function that has others inside (`withoutClosures`), which
      takes nothing measurable from a server of Líf under load, and up to a quarter from a program that is all `Data.Map`:
      small ones still have it. `hago build` of the box office went from 8.8 s to 4.5, and of the gift cards from 33 to 19.
- [x] **A change inside a function checks only its module** (2026-12-29). The key of a module in the cache had the sources of
      all that it imports, so a change in the one that all the others use checked the whole program again. Now it has their
      interfaces (`interfaceOf` in `Hago.Cache`: all but the bodies of definitions and instances), and a module is checked with
      those and nothing else. After a change of `Domain`, which every module of the gift cards imports, `hago check` takes
      1.7 s and not 2.5, as after one of `Main`'s.
- [x] **The Go of a big program is made in less time** (2026-12-29), and is the same to the byte: `hago run` of the gift cards
      after a change went from 7.4 s to 5.6, and from 8.2 to 5.7 if it is of `Domain`. A third of the time was
      `++`: the Go of an expression was copied into that of the one around it, and that one into the next. A long one is kept
      apart, with a mark in its place, and put back once at the end (`keep` and `whole` in `Hago.CodeGen`). The lines are
      told apart in bytes and not in a String, and newtypes are erased from each definition on whichever processor is free.
- [x] **Go does not make what only a debugger needs** (2026-12-29): the linker left it out already, and a failure says its line
      without it. `-dwarf=false` takes an eighth of the time from Go with a big program, and a quarter of what it keeps in its
      cache: `hago build` of the gift cards went from 20 s to 17.
- [x] **The cache is read in a fraction of the time** (2026-12-29). Three quarters of what `hago check` did with nothing
      changed was to read the interfaces of the modules, where each name and each type was written whole wherever it
      was said. `Hago.Store` writes each one once, in a table, and a number where it is said: the Prelude's is 228 KB and not
      1,582, and what is read shares them. The package `binary` is not needed any more. What is damaged is known by a sum of
      its bytes. Of a module that the cache has, only the header is parsed; instances are compared only with those of
      their class and type; and the names to separate, the types used and the instances are found in each definition on
      whichever processor is free. The Go is the same to the byte. `hago check` of the gift cards after a change went
      from 1.65 s to 0.65, `hago run` from 5.5 to 4.15 after one of `Domain`, and from 7.7 to 6.1 after one of `Server`. A program of
      five lines is checked in 0.02 s and 39 MB, and not in 0.08 and 160.
- [x] **A function used at few types has no type parameters** (2026-12-29), in `Hago.Concrete`. Go compiles a generic function
      again in each package that uses it, and of the 421 that the gift cards had, 222 were used at one type in the whole
      program: a query in a transaction of any failure, say. Those are written at that type, and one used at up to three is a
      function for each. What `hago run` builds of the library for one module alone is a package apart from that
      module's too, so a change in it leaves it as it was. After one of `Server`, which was 2.1 MB of Go to compile again and
      is now 0.4, `hago run` went from 6.1 s to 4.3, and Go's part of it from 3.0 to 1.2. `hago build` takes the same,
      and programs run as fast.
- [x] **What a pass looks up for each name of a program is found by a number** (2026-12-29), in `Hago.Names`. A fifth of the
      compiler's time was to compare names, which are strings and mostly begin alike, and in the passes over the whole program,
      which are done on one processor, up to 60%: a `Data.Map` of 8,000 definitions compares each name with thirteen. Those
      that are only looked up are a table by a number made of the name's characters, and the groups of functions that call each
      other are found with numbers, in the same order as before. What is asked of a function each time that it is used
      (which of its type parameters have copies) is found once. `hago check` of the gift cards after a change of `Domain` takes
      0.59 s and not 0.69, and `hago run` 3.8 and not 4.1; after one of `Server`, 0.56 and not 0.62, and 4.0 and not 4.4.
      The Go is the same to the byte. Another type for names, with its number inside, was estimated and not made: what
      names still take is an eighth of `hago run` and a fifth of `hago check`, which it could cut to a third at best, for a
      change in every file.
- [x] **The passes over a whole program use the processors that are free** (2026-12-29), and the Go is the same to the byte.
      A profile by time said that `hago run` of the gift cards waited for passes done on one processor, and that half of what
      it took to write the Go was to put the kept pieces back as Strings. Now a long piece is a `Text` from where it is kept,
      and what is joined is bytes. A definition is inlined and lifted apart from the others: `inlineSmall` waits for another
      only for what it needs to know of it, or for the copies made before (`Made`), and `Hago.Specialize` has a queue that
      does not copy itself. The packages are really written side by side, which they were not, as only a pair was
      computed; and the cache is written while the compiler goes on (`writesDone`). After a change of `Domain`, `hago run`
      takes 2.8 s and not 3.9, 3.2 and not 4.15 with four processors, and 1.0 GB at most and not 1.4; `hago check`, 0.47 and
      not 0.62. After one of `Server`, 3.1 and not 4.0, and 0.48 and not 0.54. Other flags for GHC's runtime gained 4% at
      best, some of them for a third more memory, and are as they were. What is left on one processor is `Hago.Specialize`, and
      in `Hago.Inline` the definitions that need a copy of a function, each of which waits for those before it.
- [x] **Who waits for an MVar gets it** (2026-12-30), as GHC promises. A thread that put back what it took and took it again
      did so before the one that it had woken, hundreds and up to nineteen thousand times in a row; found by a flow of Líf whose
      parts take turns. To hand it over each time would cost a change of thread for each turn, so it is as Go's Mutex: who comes
      first has it, and when one has waited for more than a millisecond the others let it go first. A turn of 1, 2 or 8 threads
      costs the same, and with 64 some 15% more.
- [x] **A field may say its module between braces** (2026-12-30), `Http.defaultSettings {Http.maxBody = 5}`, as in Haskell: an agent
      that had never seen Líf wrote it so, and was told that Settings had no field Http.maxBody.
- [x] **`withMaxSuccess`, and four values at once, in `Test.QuickCheck`** (2026-12-30): a property over a database makes one for each
      test, and a hundred are too many. How many are enough goes with what the test gives (`Times`, in `Rose`), so it may be inside of
      `forAll`. And an import of a name that is in another module of the library says which, as one that is in no import does.
- [x] **A server that stops goes on for a while, if it is asked to** (2026-12-30, `stopDelay`): with two servers of Líf behind a proxy, one was
      stopped and begun again after the other while 30 people bought, and of some 7,400 requests from 4 to 12 were lost: the proxy sent them by a
      connection that was being closed, and what was a POST cannot be sent again. After SIGTERM it goes on
      for so long, each answer says that its connection ends, and `isStopping` is for the route by which the proxy sees that it is leaving.
- [x] **A file of the disk is known by its content** (2026-12-30): `directory`'s files had only their date to say whether they had changed,
      and Vercel gave one of 2018 to those of an image, whatever the version: a browser would be told that it has the last one. They have an
      ETag now, as those that go inside the program, and no date, up to 64 MB: `examples/http-files.hgo`.
- [x] **`sendOutside`, for a url that somebody else wrote** (2026-12-30): a merchant of the gift cards writes where their shop is, and the
      server asked there whatever it was, itself included. It is looked at where the connection is made, as a name may lead elsewhere the
      second time and an answer may send to another place. `examples/http-outside.hgo`.
- [x] **`hago test` does not wait for ever for a program that dies** (2026-12-30): of Go's trace it read up to the first place in the program,
      and who had more to say than its pipe holds waited for somebody to read it. It was seen once in the whole check, with many pipes open:
      Linux gives then small ones. `overflows`, in `hago-test/EndsTest.hgo`, has a trace that fits in none.
- [x] **Hago is installed with one command** (2026-12-30), without GHC: a tag makes a release with a binary for Linux (static, so for any),
      macOS and Windows, and `install.sh` and `install.ps1` leave it in `~/.hago`, with a Go of its own if the machine has none, or an old
      one. `tools/smoke.sh` goes through the commands in each system before the release, and `tools/tryinstall.sh` through the
      installer. On the way: in the locale C, which containers have, hago failed at the first letter that was not ASCII
      of a source, and with no Go it showed an exception of GHC's; `hago version` is new.
- [x] **`OrPatterns`, the other half of `LambdaCase` and of `ScopedTypeVariables`, and `??`** (2026-12-30), out of an analysis of GHC's 145
      extensions: `Sat; Sun -> True`, `\cases`, `\(n :: Int) -> ...`, all as in GHC (`examples/or-patterns.hgo` is a program of its too, and prints
      the same), and ten more names that a pragma may have, of what Hago did already. An or-pattern is one of Core's (`CPOr`), so its branch is in the
      Go once. `??` is `fromMaybe` with an other that waits, and `note` of `Data.Either` makes a `Maybe` an `Either`, which 37 of
      38 programs that agents wrote do by hand. On the way: a literal inside a constructor that hides a type (`Number 0`) did not see its context.
- [x] **`hago lsp`, its first part** (2027-01-02): what an editor asks, by the Language Server Protocol, with no dependency more. A change
      is checked when nothing comes for 0.1 s, with the text that is not saved in place of the disk's (`spUnsaved`): it is `hago check`,
      0.05 s for a small program and 0.17 s for the gift cards, so nothing is kept in memory for it. Errors, layout and outline; the VS Code
      extension is a client of it, without dependencies. Errors of a file with a drive of Windows's in its path had no place.
- [x] **`hago lsp`, its second part** (2027-01-02): the type and the comment of a name, where it is defined (the library's sources are written beside the
      cache), completion, missing imports, names and signatures. The checker notes the type of each name only when an editor looks (`spLook`, `Seen`),
      and keeps what it saw before an error. To complete, the file is checked with a hole where the word is, whose type says what goes
      first. In the gift cards' largest file (1,100 lines), 0.3 s for a change or a completion and 0.01 s for a question; 500 MB,
      since it uses two processors and not all, each of which takes its memory. 9,800 names of the examples were asked about: none stopped it.
- [x] **A big module is several parts** (2027-01-02): over 200,000 bytes of Go, a part is cut at a definition whose name says so, and not at a
      size, so that a change leaves the others as they were. After a change in the gift cards' largest module (1,100 lines), `hago run` went from 4.5 s
      to 3.9, and to 4.2 if it adds a line, which moves those below; a small module's is the same, 3.7. Of those 3.9 s, 2 are Hago's: checking 0.3,
      specialising 0.25, the passes and the Go 1.2, of which 5 processors are busy, and writing the parts 0.25; the linker takes 0.7. More memory for
      the collector, or less, gains nothing. What is left on one processor are passes of 0.1 to 0.2 s each.
- [x] **What a comparison with Odin found** (2027-01-02). `f <$> a <*> b` in IO and ST made a function at each step: an action that ends giving
      one is bound by the laws of a monad to what applies it, so there is none to make, and the n bodies go from 2.15 s to 0.49 (Go 0.27,
      Odin 0.16). The lexer went to the end of the file for the width of each number, which made a module of 2,000 functions take a
      minute, and now 6 s, in proportion to its length; `check.sh` checks one of 4,000.
      A field is read with Go's dot, and not with a function called on the spot: half the Go of a program full of records, which compiles
      in a sixth less. `modify` of a mutable vector is written in place, as `read` and `write` are: a million records go in half the time.
- [x] **An `Either` is not lost** (2027-01-02), as Odin has it: a line of a `do` that gives one, and an action given to `mapM_`, `>>` and
      their kind (`droppers`, in Hago.Typecheck), is an error, which says how to look at it and how to leave it out on purpose. It found
      nineteen lines in the examples and the library, and four in Líf.
- [x] Go that did not parse, for a loop over a map written in its header (`Map.mapKeysWith … (Map.singleton …)`): it goes in parentheses.
- [x] **A vector read in a loop, `v !? i ?? 0`, makes nothing** (2027-01-02, from comparing with Julia): the product of two matrices of a
      thousand took 25.5 s and takes 0.8 s. `!?` went through an `Either` made from a Go error and two functions, and the second of `??`
      was a suspension at each step. A small function given a suspension is copied in the middle of an expression too (Hago.Inline),
      where its branch computes it, so no `m ?? x` makes one.
- [x] **A `case` of a choice between two constructors makes neither** (2027-01-02, from reading a CSV in Sáld): `case v !? i of` is the
  `if` inside `!?`, with a row in each branch (`choice`, in `Inline.hs`). Going through bytes takes a fifth to a quarter less.
- [ ] `MV.modify v (\p -> p {x = …}) i` copies the whole record there and back, which Go does in memory where it has more than four fields: 2.3 s for
      200 million where writing the field takes 0.8.
- [x] **`hago bench`** (2027-01-02, from Julia's `@time`): the time and the memory of what a file named as WordsBench.hgo exports
      (`Test.Bench`, `runtime/lib_bench.go`), found and built as `hago test` does with tests.
- [x] **Rún** (2027-01-02, github.com/Ragnagrok/run): programs of the whole terminal, in Vef's way, and a git client. Writing it
      added `unsnoc` and `readProcessWithExitCode`. To read what a program writes bit by bit was not needed.
- [ ] `hago lsp`: to rename a name, and to find where it is used.

## How to check

`./check.sh` builds the compiler, compiles and runs every example program (each `examples/*.hgo`
with an `.out` next to it; the rest are modules) comparing its output with that `.out`, replays
the REPL sessions in `repl/`, and checks that every program in `rejected/` fails with the error on its
`-- expects:` line. It compiles with an empty cache, then compiles every example again with the
cache full and checks the Go is the same. `hago check` must pass every example and module of the
library, and fail every program in `rejected/` with its error. `hago test` must say of the files
in `hago-test/` what `hago-test/all.out` has, and `hago verify` and `hago api` what is in `verify/`. The pages in `docs/library` must be
what `hago doc` makes, and `hago fmt`, run on a copy of every `.hgo` but `rejected/`'s, must change
nothing but whitespace and give the same file when run again.
CI runs the same script on every push.

The programs of each part run `JOBS` at a time (the processors there are, by default), and what
each printed is shown in the same order as when they ran one by one. `CHECK_FUZZ=no ./check.sh`
leaves out the sixty random programs of `fuzz/`, and `CHECK_FUZZ=only ./check.sh` builds the
compiler and runs only them: CI runs the two halves as jobs of their own, side by side, the
random programs on the newest Go only.
