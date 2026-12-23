# System.Log

The log of a program that goes on for long, as a server, over Go's
log/slog: a line on standard error for each thing worth saying, with its
time, its level, and what it is about as fields and not inside the
message, so that another program can look for them:

  logInfo "order placed" ["order" .= 17, "total" .= 12.5]

  time=2026-12-23T12:00:00.000-03:00 level=INFO msg="order placed" order=17 total=12.5

A field is a name and anything that Data.Json writes. With
setLogging logging {format = JsonLines} each line is a JSON object, which
is what most of the places where logs are kept read.

A line is written whole, whatever thread it comes from. To see what pure
code does while it is being written, there is Debug.Trace.

Its source is [`lib/System/Log.hgo`](../../lib/System/Log.hgo).

```haskell
data Level = Debug | Info | Warn | Error

instance Bounded Level
instance Enum Level
instance Eq Level
instance Ord Level
instance Read Level
instance Show Level
```

How much a line matters.

```haskell
data Format = Text | JsonLines

instance Eq Format
instance Show Format
```

name=value, or a JSON object.

```haskell
data Logging = Logging { format :: Format, level :: Level, time :: Bool }

instance Eq Logging
instance Show Logging
```

What is written: how, the least level that is, and whether each line has
its time, which systemd and Docker put by themselves.

```haskell
logging :: Logging
```

As it is until setLogging: text, from Info on, with the time.

```haskell
setLogging :: Logging -> IO ()
```

From then on, in every thread.

```haskell
logDebug :: String -> [(String, Json)] -> IO ()
logInfo :: String -> [(String, Json)] -> IO ()
logWarn :: String -> [(String, Json)] -> IO ()
logError :: String -> [(String, Json)] -> IO ()
logAt :: Level -> String -> [(String, Json)] -> IO ()
```

## Re-exported

- From [Data.Json](Data.Json.md): `(.=)`.
