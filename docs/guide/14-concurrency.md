# Concurrency

A Hago thread is a goroutine: starting one is cheap, and thousands can run at once.

```haskell
import Control.Concurrent
import Control.Concurrent.Async

main = do
  counter <- newMVar 0
  mapConcurrently (\_ -> modifyMVar_ counter (pure . (+ 1))) [1 .. 1000]
  readMVar counter >>= print                       -- 1000
  race (threadDelay 100000) (pure "fast") >>= print  -- Right "fast"
```

- **MVars** (`Control.Concurrent`) are boxes that are empty or hold one value: `takeMVar` waits
  until there is one, `putMVar` until there is room. **Channels**
  (`Control.Concurrent.Channel`) are Go's, buffer, `close` and `select` included.
  **`Control.Concurrent.Async`** runs actions at the same time and waits for their results,
  without handling threads; through its `Concurrently` applicative, `traverse` does too.
  **`parMap`** (`Control.Parallel`) is a pure `map` computed on every processor, with the same
  result as `map`.
- **Values are immutable, so threads share them freely.** The only state they share and change
  is in MVars and channels. A lazy list can be shared too: its cells are computed once, by
  whichever thread forces them first. The examples run under Go's race detector in `check.sh`.
- **A failure in a thread ends the program,** with `error:` and the reason, as in the main one,
  after that thread's cleanups (see [Failures and cleanup](13-failures-and-cleanup.md)), but not the
  other threads': Go does the same. A failure in an action of `Control.Concurrent.Async` is
  instead the failure of the thread that waits for it (`wait`, `concurrently`, `race`,
  `mapConcurrently`), with the same message, and a failure in `parMap`'s function is the one of
  the thread that calls it, so that their cleanups run and `try` can stop it.
- **Go cannot stop a goroutine from outside,** so there is no `killThread`, and `race` does not
  cancel the action that loses: it runs to the end, and its result is dropped. A thread that
  should stop early has to be told, through an MVar or a channel.
- **When every thread is waiting for another,** Go stops the program with `fatal error: all
  goroutines are asleep - deadlock!`. Go would add the trace of every goroutine, unless
  `GOTRACEBACK=none` is set when the program starts, so a program that uses concurrency starts
  itself again with it.
- **Only programs that use concurrency pay for it.** A program gets the concurrent runtime when
  it calls a function from these modules, or a Go function that is given a Hago function or
  action, which Go could call from another goroutine, unless it is declared `sequential` (see
  [Calling Go](12-calling-go.md)).
