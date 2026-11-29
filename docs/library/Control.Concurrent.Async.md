# Control.Concurrent.Async

Running actions at the same time and waiting for their results, without
handling threads: async starts one, wait gives its result.

If the action fails, the thread that waits for it fails, with the same
message, instead of the program ending from the action's thread: so the
cleanups of the one that waits run (see Control.Exception), and its try
can stop the failure.

Unlike Haskell's async, a thread cannot be stopped from outside (see
Control.Concurrent), so race does not cancel the action that loses: it
runs to the end, and its result is dropped.

Its source is [`lib/Control/Concurrent/Async.hgo`](../../lib/Control/Concurrent/Async.hgo).

```haskell
newtype Async a
```

An action running on its own thread, and the box its result goes to, or
the message of its failure.

```haskell
async :: Lazy (IO a) -> IO (Async a)
```

The action is made on its thread, so a failure making it is the action's.

```haskell
wait :: Async a -> IO a
```

Waits for the result; fails if the action failed.

```haskell
poll :: Async a -> IO (Maybe a)
```

The result, if the action has finished; fails if it failed.

```haskell
concurrently :: IO a -> IO b -> IO (a, b)
```

Both actions at the same time; both results.

```haskell
race :: IO a -> IO b -> IO (Either a b)
```

Both actions at the same time; the result of the first to finish, or its
failure.

```haskell
mapConcurrently :: (a -> IO b) -> [a] -> IO [b]
```

The action on every element, all at the same time; the results in order.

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
gives the side that finishes first (race), so traverse over it is
mapConcurrently, and

  runConcurrently ((,) <$> Concurrently (getURL a) <*> Concurrently (getURL b))

fetches both at once. empty never finishes, so x <|> empty is x.

```haskell
runConcurrently :: Concurrently a -> IO a
```
