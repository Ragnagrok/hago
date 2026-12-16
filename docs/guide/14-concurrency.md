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
  other threads': Go does the same. (One ends only its thread: writing to [a client of an HTTP
  server](17-http-servers.md#telling-everyone) that went away.) A failure in an action of `Control.Concurrent.Async` is
  instead the failure of the thread that waits for it (`wait`, `concurrently`, `race`,
  `mapConcurrently`), with the same message, and a failure in `parMap`'s function is the one of
  the thread that calls it, so that their cleanups run and `try` can stop it.
- **What is no longer of use is cancelled:** what loses a `race`, what takes longer than its
  `timeout`, the rest when one fails. See [Cancellation](#cancellation).
- **When every thread is waiting for another,** Go stops the program with `fatal error: all
  goroutines are asleep - deadlock!`. Go would add the trace of every goroutine, unless
  `GOTRACEBACK=none` is set when the program starts, so a program that uses concurrency starts
  itself again with it.
- **Only programs that use concurrency pay for it.** A program gets the concurrent runtime when
  it calls a function from these modules, or a Go function that is given a Hago function or
  action, which Go could call from another goroutine, unless it is declared `sequential` (see
  [Calling Go](12-calling-go.md)).

## Cancellation

```haskell
race (threadDelay 10000 >> pure "fast") slow   -- slow stops where it waits
page <- timeout 2000000 (HTTP.get url)         -- Nothing after 2 s, and the request is cancelled
withAsync (forever (beat >> threadDelay 1000000)) (\_ -> work)   -- beats while there is work
```

Go cannot stop a goroutine from outside, so a thread is told to stop, through a Go `context`
that it runs under, and stops by itself the next time it waits.

- **Who cancels.** `race` cancels the action that loses; `concurrently`, `mapConcurrently` and
  the applicative of `Concurrently`, the others when one fails; `withAsync`, its thread when the
  body ends; `cancel`, the thread of an `async`; and `timeout` (`System.Timeout`), as Haskell's
  in microseconds, its action. A thread that is cancelled while it is in one of these cancels
  those that work for it, however deep.
- **Where it stops.** Where it waits: `threadDelay`, an MVar, a channel, `select`, `wait`,
  reading standard input, `readProcess` (the program is killed), a request of `Network.HTTP`. It
  stops there even if it had not to wait, so a loop that always finds something to receive is
  cancelled too; the exception is `putMVar` in an empty box, so that a value taken can always be
  put back. `yield` is such a place as well, for a long loop to call.
- **What waits for nothing goes on to its end:** a pure computation, reading a file, and a Go
  function that is given no context ([Calling Go](12-calling-go.md#contexts)).
  `timeout 1000 (evaluate (fib 40))` takes what `fib 40` takes, and gives a `Just`.
- **What the thread sees** is a failure that `try` does not stop: its cleanups run, and they can
  wait ([Failures and cleanup](13-failures-and-cleanup.md)). `modifyMVar_`, `modifyMVar` and
  `withMVar` put the value back.
- **They all wait for what they cancel.** When `race` ends, the other action has ended too, with
  its cleanups: no thread is left behind, to write in a file that is closed already. The price is
  that a loser deep in a pure computation holds `race` up. To leave one behind, give it a thread
  of its own, and race the wait for it:

  ```haskell
  a <- async (evaluate (fib 45))
  timeout 1000000 (wait a)         -- Nothing after a second; fib 45 goes on
  ```
- **`forkIO` and `async` start threads that go on by themselves,** as Go's `go` and as in
  Haskell: cancelling who started one does not cancel it. `withAsync` is for one that should not
  outlast who started it.
- **What it costs.** Nothing in a program that uses none of these functions. In a thread that can
  be cancelled, having to wait on a channel costs about 100 ns more, the price of Go's `select`
  on `ctx.Done()`, and on an MVar about 70.
