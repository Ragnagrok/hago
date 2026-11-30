# Debug.Trace

Messages from pure code, to see what a program does while it runs: each
is written on standard error when the value it is attached to is
computed. Hago is strict, so they come out in the order of the code,
the message before what its value computes. And todo, for what is not
written yet: it type checks as anything, and fails, saying where, if it
is reached. Neither is meant to stay in a finished program.

Its source is [`lib/Debug/Trace.hgo`](../../lib/Debug/Trace.hgo).

```haskell
trace :: String -> Lazy a -> a
```

The message, then the value.

```haskell
traceShow :: Show s => s -> Lazy a -> a
```

What show gives for the first, then the second.

```haskell
traceId :: String -> String
```

The string, which is the message too.

```haskell
traceShowId :: Show a => a -> a
```

The value, shown as the message.

```haskell
traceM :: Applicative f => String -> f ()
```

A message as a step of a do block.

```haskell
traceShowM :: (Show s, Applicative f) => s -> f ()
```

```haskell
todo :: String -> a
```

What is not written yet: a failure, TODO: and the message, at the
place it is written (as error, see the type checker).
