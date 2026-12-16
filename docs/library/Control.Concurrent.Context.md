# Control.Concurrent.Context

Go's context.Context, which tells Go code to stop: the one a thread runs
under, to give a Go function that takes one, and running an action under
one that Go gives, as net/http does with each request.

  foreign import go ".QueryContext" query :: DB -> Context -> String -> IO (Either String Rows)

  rows <- currentContext >>= \context -> query db context "select ..."

Then cancelling the thread stops the function too, which gives its error
as any other, and the thread stops when it next waits.

Its source is [`lib/Control/Concurrent/Context.hgo`](../../lib/Control/Concurrent/Context.hgo).

```haskell
foreign import go type "context.Context" Context
```

```haskell
currentContext :: IO Context
```

What cancels this thread ends it: race, withAsync or timeout, and
withContext. In a thread that nothing cancels, and in a cleanup, it never
ends.

```haskell
withContext :: Context -> Lazy (IO a) -> IO a
```

The action, which stops when the context ends, as if its thread were
cancelled. Then it is a failure, with the reason, which a try outside
stops. What cancels the thread still does.
