# Debug.Profile

Profiles: where a program spends its time, as Go's pprof reads it.

  main = withCPUProfile "default.pgo" $ do
    ...

go tool pprof -top default.pgo then says which functions took the time,
and with -list NAME which lines, in the .hgo files. And a default.pgo
next to the program is what hago run gives to go build, which optimises
for what that run did most (profile-guided optimisation).

A top-level value that is not a function is computed when the program
starts, before main, so it is in no profile.

Its source is [`lib/Debug/Profile.hgo`](../../lib/Debug/Profile.hgo).

```haskell
withCPUProfile :: String -> Lazy (IO a) -> IO a
```

Runs the action and writes to the file what the processor did meanwhile,
in every thread: a hundred samples for each second of work. The action is
Lazy, so what computes it is in the profile too. The file is complete when
the action ends, also if it fails or exits. A file that cannot be written,
or a profile inside another, is a failure.
