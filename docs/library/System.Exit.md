# System.Exit

Ending the program with a status: 0 for success, anything else for a
failure, which the shell sees in $?. The cleanups of Control.Exception's
bracket and finally around the call run first, and try does not stop it.

Its source is [`lib/System/Exit.hgo`](../../lib/System/Exit.hgo).

```haskell
data ExitCode = ExitSuccess | ExitFailure Int

instance Eq ExitCode
instance Show ExitCode
```

```haskell
exitWith :: ExitCode -> IO a
exitSuccess :: IO a
exitFailure :: IO a
```

```haskell
die :: String -> IO a
```

Says why to standard error, and ends with status 1.
