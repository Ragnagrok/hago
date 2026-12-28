# Control.Concurrent.Async

Running actions at the same time and waiting for their results, without
handling threads: async starts one, wait gives its result.

If the action fails, the thread that waits for it fails, with the same
message, instead of the program ending from the action's thread: so the
cleanups of the one that waits run (see Control.Exception), and its try
can stop the failure.

The threads of race, concurrently, mapConcurrently and withAsync never
outlive the call: they are cancelled when their result is of no use, and
when the thread that called is, and waited for. A thread that is cancelled
stops where it waits: in threadDelay, an MVar, a channel, wait, getLine,
readProcess, a request of Network.HTTP. If it is not waiting, it goes on
until it does, and then stops at once. Its cleanups run, and try does not
stop it.

What waits for nothing goes on to its end, as a long pure computation
does, and so does a Go function that cannot be told (see
Control.Concurrent.Context), and race waits for them. To leave one behind
instead, give it a thread of its own, with async:

  a <- async (evaluate (slow n))
  timeout 1000000 (wait a)

Its source is [`lib/Control/Concurrent/Async.hgo`](../../lib/Control/Concurrent/Async.hgo).

```haskell
data Async a
```

An action running on its own thread: the box its result goes to, or the
reason of its failure, and the context that cancels it.

```haskell
async :: Lazy (IO a) -> IO (Async a)
```

The thread goes on by itself until it ends or cancel stops it, whatever
happens to this one: withAsync, if it should not.

The action is made on its thread, so a failure making it is the action's.

```haskell
withAsync :: Lazy (IO a) -> (Async a -> IO b) -> IO b
```

The action on a thread that lasts as long as the body: when the body
ends, fails or is cancelled, the thread is cancelled.

  withAsync (forever (beat >> threadDelay 1000000)) (\_ -> work)

```haskell
wait :: Async a -> IO a
```

Waits for the result; fails if the action failed, or was cancelled.

```haskell
poll :: Async a -> IO (Maybe a)
```

The result, if the action has finished; fails if it failed.

```haskell
cancel :: Async a -> IO ()
```

Tells the action to stop, and waits until it has, its cleanups done.
Nothing happens if it had finished.

```haskell
concurrently :: IO a -> IO b -> IO (a, b)
```

Both actions at the same time; both results. If one fails, the other is
cancelled.

```haskell
concurrently_ :: IO a -> IO b -> IO ()
```

```haskell
race :: IO a -> IO b -> IO (Either a b)
```

Both actions at the same time; the result of the first to finish, or its
failure. The other is cancelled, and has stopped when race ends.

```haskell
race_ :: IO a -> IO b -> IO ()
```

```haskell
mapConcurrently :: (a -> IO b) -> [a] -> IO [b]
```

The action on every element, all at the same time; the results in order.
If one fails, the others are cancelled.

```haskell
mapConcurrently_ :: (a -> IO b) -> [a] -> IO ()
forConcurrently :: [a] -> (a -> IO b) -> IO [b]
forConcurrently_ :: [a] -> (a -> IO b) -> IO ()
```

## Concurrently

```haskell
newtype Concurrently a = Concurrently (IO a)

instance Alternative Concurrently
instance Applicative Concurrently
instance Functor Concurrently
instance Monoid a => Monoid (Concurrently a)
instance Semigroup a => Semigroup (Concurrently a)
```

An action that runs at the same time as those it is combined with: its
<*> runs both sides at once and waits for both (concurrently), its <|>
gives the side that finishes first and cancels the other (race), so traverse over it is
mapConcurrently, and

  runConcurrently ((,) <$> Concurrently (getURL a) <*> Concurrently (getURL b))

fetches both at once. empty never finishes, so x <|> empty is x.

```haskell
runConcurrently :: Concurrently a -> IO a
```
