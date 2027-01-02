# Failures and cleanup

Hago does as Go, Rust and Gleam do: an error that is expected is a value, a failure is a bug,
and cleanups always run.

- **An error that is expected is a value** of a type: `Maybe`, `Either`, `ExceptT` with a type
  of your own. A file that is not there, input that does not parse and a key that is not in a
  map are expected.
- **It cannot be lost by accident:** a line of a `do` that gives an `Either` and leaves it there
  does not compile, nor does `mapM_`, `forM_` or `>>` with such an action. `writeFile path text`
  alone would go on as if the file were written. What is to be ignored says so:
  `_ <- removeFile path`, or `void`, of `Control.Monad`.
- **A failure is a bug:** `error`, a division by zero, an index out of range in a mutable
  vector, a value defined in terms of itself, a send on a closed channel. It ends the program
  with `error:` and the reason, and status 1, and says where: the line and column of an
  `error`, and otherwise the line of the statement of a `do` block, or of the clause, guard
  or `case` alternative, it happened in:

  ```
  error: no price for pie
    at shop.hgo:12:5
  ```

  A failure has no type, as a panic in Go has none that matters: a bug is not handled by its
  kind, it is reported.
- **Where the line is.** When whether something holds depends on the data, the function gives
  a `Maybe`: a list may be empty, so `head` gives one, and whoever calls it has something to do
  when there is nothing. When it is a precondition the program itself guarantees, breaking it
  is a failure, with a total version for when the value comes from outside: an index into a
  vector comes from the loop around it (`readMaybe` is for one that does not), a divisor is
  rarely computed to be 0 (`divMaybe`, `modMaybe`, `quotMaybe`, `remMaybe` are for one that may
  be), and only the thread that sends on a channel closes it, so receiving from a closed one
  gives `Nothing` but sending to one is a failure. A `Maybe` on every division or every read of
  a loop would only be matched to stop, and `div` could not be a method of `Integral`. Rust
  draws the same line.

`Control.Exception` has the cleanups, and `try` for the edges of a program:

```haskell
import Control.Exception

main = do
  r <- try (bracket (openLog "run.log") closeLog (\l -> serve l))
  case r of
    Left msg -> putStrLn ("stopped: " ++ msg)
    Right () -> pure ()
```

- **`bracket`, `bracket_`, `finally` and `onException`** run their cleanup whether the action
  ends, fails or exits, innermost first, as Go's `defer` does; `onException` only when it fails
  or exits, as Zig's `errdefer`, to undo what is half done. A cleanup that fails while a failure
  passes reports both: `error: the first (and then, while cleaning up: the second)`.
- **`try` stops a failure** and gives its message, as Go's `recover`: for a game, around each
  frame, and for a server, around each request, which [the library's](17-http-servers.md) does. A loop whose every round is inside one `try`
  grows the stack, as a recursion that is not a tail call does, so the `try` goes around each
  round. `evaluate` computes a pure value when the action runs, inside the `try`.
- **The actions are `Lazy`,** so in `try (print (div 1 0))` the division happens inside the
  `try`, not before it is called, as the strict argument of any other function would.
- **`exitWith` runs the cleanups** on the way out and then exits with its status, from any
  thread. `try` does not stop it, so a `try` around everything cannot swallow the program's end,
  as a catch of every exception does in Haskell.
- **A value whose computation failed is computed again** if it is needed again, and fails again;
  it is not left as a value defined in terms of itself. The cost of this, a `defer` in each
  thunk's computation, was 1% in a program that forces millions of them, within the noise.
- **A thread that is cancelled** (it lost a `race`, or took longer than its `timeout`: see
  [Cancellation](14-concurrency.md#cancellation)) runs its cleanups on the way out as if it had
  failed, and as with `exitWith`, `try` does not stop it: a loop around a `try` would otherwise
  go on for ever, failing each time it waits. **Nothing cancels a cleanup,** so it can wait, to
  close a connection or put back what it took; one that may wait for long can have a `timeout`
  of its own. This is Go's `context.WithoutCancel`, and takes the place of GHC's `mask`, which
  Hago does not need: a thread is cancelled only where it waits, so never between acquiring a
  resource and the `bracket` that releases it.
- **There are no types of exceptions, no `throwIO` and no exceptions from other threads.** Go
  cannot stop a goroutine from outside, so there is no `killThread`: a thread is told to stop,
  and does where it waits. A failure is raised with `error`, and an error with a type is a
  value.
