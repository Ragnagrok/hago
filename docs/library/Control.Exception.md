# Control.Exception

Failures and cleanup. An error that is expected (a file that is not
there, input that does not parse) is a value: Maybe, Either, ExceptT. A
failure is a bug: error, a division by zero, an index out of range, a
send on a closed channel. It ends the program with "error:" and the
reason, but first the cleanups of bracket, finally and onException run,
innermost first, as Go's defer does; exitWith runs them too.

try stops a failure and gives its message, for the edges of a program
that must go on: a server, for each request; a game, for each frame. It
does not stop exitWith, nor the end of a thread that was cancelled (see
Control.Concurrent.Async): the cleanups of that thread run, and it ends.
Nothing cancels a cleanup, so it can wait: for a lock, or to close a
connection.

The actions are Lazy: in try (print (div 1 0)), the division happens
inside try, not before it. A loop whose every round is inside one try
grows the stack, as a recursion that is not a tail call does; the try
goes around each round instead.

Its source is [`lib/Control/Exception.hgo`](../../lib/Control/Exception.hgo).

```haskell
try :: Lazy (IO a) -> IO (Either String a)
```

The result of the action, or the message of its failure.

  try (evaluate (div 1 0))   -- Left "runtime error: integer divide by zero"

```haskell
evaluate :: Lazy a -> IO a
```

The value, computed when the action runs: inside try, if it is in one.

```haskell
finally :: Lazy (IO a) -> Lazy (IO b) -> IO a
```

The action, then the cleanup, whether the action ends, fails or exits.

```haskell
onException :: Lazy (IO a) -> Lazy (IO b) -> IO a
```

The action, and the cleanup only if it fails or exits (Zig's errdefer):
to undo what is half done.

```haskell
bracket :: IO a -> (a -> IO b) -> (a -> IO c) -> IO c
```

Acquires a resource, uses it, and releases it, whether the use ends,
fails or exits. If acquiring fails, there is nothing to release. A thread
is cancelled only where it waits, so never between the two.

  bracket (openConnection host) close (\c -> send c request)

```haskell
bracket_ :: IO a -> IO b -> Lazy (IO c) -> IO c
```

bracket, when the action does not need what the first gives.
