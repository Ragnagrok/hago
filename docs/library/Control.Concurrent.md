# Control.Concurrent

Threads, and MVars to pass values between them. A thread is a goroutine:
starting one is cheap, and thousands can run at once.

Differences from Haskell's Control.Concurrent:
- forkIO gives no ThreadId, and there is no killThread: Go cannot stop a
  goroutine from outside. A thread that should stop early is told, and
  stops where it waits: see race, withAsync and cancel, of
  Control.Concurrent.Async, and System.Timeout. Here, what waits is
  threadDelay, takeMVar, readMVar, a putMVar that finds the box full, and
  yield, which a long loop can call to be stopped there.
- A failure in any thread (error, a division by zero) ends the program,
  as it does in the main one.
- When the main thread finishes, the program ends, whatever the others
  are doing.

Its source is [`lib/Control/Concurrent.hgo`](../../lib/Control/Concurrent.hgo).

```haskell
forkIO :: IO () -> IO ()
```

The thread goes on by itself: what cancels the one that starts it does not
cancel it, and nothing else does.

```haskell
threadDelay :: Int -> IO ()
```

Waits at least this many microseconds.

```haskell
yield :: IO ()
```

Lets other threads run.

```haskell
getNumCapabilities :: IO Int
```

How many threads can run at the same time: the processors Go uses.

```haskell
foreign import go type "*rt_MVar" MVar a
```

A box that is either empty or holds one value. takeMVar waits until it is
full and empties it; putMVar waits until it is empty and fills it.

```haskell
newMVar :: a -> IO (MVar a)
newEmptyMVar :: IO (MVar a)
takeMVar :: MVar a -> IO a
putMVar :: MVar a -> a -> IO ()
```

```haskell
readMVar :: MVar a -> IO a
```

The value, leaving it in the box: waits until there is one.

```haskell
tryTakeMVar :: MVar a -> IO (Maybe a)
```

Like takeMVar and readMVar, but Nothing at once if the box is empty.

```haskell
tryReadMVar :: MVar a -> IO (Maybe a)
```

```haskell
tryPutMVar :: MVar a -> a -> IO Bool
```

Fills the box if it is empty, and says whether it did.

```haskell
modifyMVar_ :: MVar a -> (a -> IO a) -> IO ()
```

Takes the value, puts back what the action makes of it. Other threads
that use the box only this way wait for each other, so the change is
never lost. If the action fails or is cancelled, the value goes back as it
was.

```haskell
modifyMVar :: MVar a -> (a -> IO (a, b)) -> IO b
```

The same, with a result besides the new value.

```haskell
withMVar :: MVar a -> (a -> IO b) -> IO b
```

Uses the value while no other thread can take it.
