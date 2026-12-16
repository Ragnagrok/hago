# System.Timeout

A limit of time for an action.

Its source is [`lib/System/Timeout.hgo`](../../lib/System/Timeout.hgo).

```haskell
timeout :: Int -> Lazy (IO a) -> IO (Maybe a)
```

The result of the action, or Nothing if it takes longer than so many
microseconds: then it is cancelled, as what loses a race of
Control.Concurrent.Async is, and its cleanups have run when timeout ends.

  timeout 2000000 (HTTP.get url)

An action is cancelled where it waits. One that waits for nothing, as a
long computation, goes on to its end, and gives its result, late.

As in Haskell, a negative time is no limit, and with 0 the action does not
start.
