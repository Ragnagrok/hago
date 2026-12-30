# HTTP servers

`Network.HTTP.Server` is a server over Go's `net/http`:

```haskell
import Network.HTTP.Server

main :: IO ()
main = serve ":8080"
  [ route "GET /hello/{name}" (\r -> pure (text ("Hello, " ++ pathValue "name" r)))
  , files "/static/" (directory "static")
  ]
```

A handler is a function, `Request -> IO Response`, with no monad of its own. Each request is
answered on a thread of its own, so what the handlers share is in an `MVar`
([Concurrency](14-concurrency.md)).

[`examples/http-tasks.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/http-tasks.hgo)
serves a small service, whole
([`Tasks.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/Tasks.hgo)), with
[its tests](https://github.com/Ragnagrok/hago/blob/main/examples/TasksTest.hgo), and
[`examples/http-server.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/http-server.hgo)
goes through most of what is here. [The module's page](../library/Network.HTTP.Server.md) has every
function.

## Routes

The patterns are those of Go's `ServeMux`:

| Pattern | What it takes |
| --- | --- |
| `GET /tasks` | that path, with `GET` or `HEAD` |
| `/tasks` | that path, with any method |
| `GET /tasks/{id}` | one more part, which `pathValue "id"` gives, decoded |
| `GET /files/{path...}` | everything below, as one value |
| `GET /admin/` | everything below |
| `GET /{$}` | only `/` |
| `example.com/` | everything, for that host |

When two take a request, the more specific one has it, whatever their order in the list, and if
neither is more specific the program fails when it starts, and says why. A path that no route has
is answered 404, and one that a route has with another method, 405.

`pathValue` gives a `String` and not a `Maybe`: the route and the name are in the same program, so a
name the route does not have is a bug, and fails as one:
`pathValue "nam": the route "GET /hello/{name}" has no {nam}`. Everything that depends on the client
is a `Maybe`.

## The request and the response

Both are records, the same that the client, `Network.HTTP`, sends and gets:

```haskell
create :: MVar [Task] -> Handler
create box r = case decode r.body of
  Left why -> pure (withStatus 400 (text why))
  Right task -> do
    modifyMVar_ box (\tasks -> pure ((task :: Task) : tasks))
    pure (withStatus 201 (json task))
```

| Of the request | |
| --- | --- |
| `r.method`, `r.url`, `r.body` | as they were sent; `path r` is the path, decoded, and `bodyBytes r` the body in bytes |
| `pathValue "id" r` | what `{id}` took |
| `queryParam "page" r`, `queryParams r` | one parameter of the query, and all of them |
| `header "Accept" r`, `cookie "session" r` | a header, in capitals or not, and a cookie |
| `formValue "name" r`, `formFile "photo" r` | a field of a form, and a file with its name |
| `decode r.body` | JSON ([`Data.Json`](09-the-standard-library.md#json)), or why it is not what was expected |

| A response | |
| --- | --- |
| `text s`, `html s`, `json x`, `bytes contentType b` | 200, with its content type |
| `redirect "/tasks"`, `noContent`, `notFound` | 303, 204 and 404 |
| `file files name` | a file (below) |
| `stream contentType run`, `events run` | one that is written as it is made (below) |

`withStatus`, `withHeader` and `withCookie` change one, as a record update does:
`withStatus 201 (json task)`.

**The handler gets a request that has arrived whole.** Go gives a reader to read the body from; here
the server reads it first, and `r.body` is a `String`. A body over the limit is answered 413 before
the handler, whose code has no error of reading to think of; and a client that goes away is always
noticed, where Go only notices once the body has been read. The price is that an upload must fit in
memory.

## Files

`files "/static/" (directory "static")` serves a directory, and `embedded` the files that are
[inside the program](12-calling-go.md#files-inside-the-program):

```haskell
foreign import go embed "static" static :: [(FilePath, ByteString)]

assets :: Files
assets = embedded "static" static

pages = [files "/static/" assets]
```

Go's `ServeContent` sends them: with the content type of the name, a part if the browser asks for
one, and nothing if it has it already (by the date, or for an embedded file by a hash). A
directory is its `index.html`; its files are never listed. `file` sends one, from a handler that
decides whether to: `file (directory "reports") (pathValue "name" r)`. The name can come from the
client: nothing outside the directory is sent, neither through `..` nor through a symbolic link,
nor anything whose name starts with a dot, as `.env` and `.git`.

A page whose program has addresses of its own, as [Vef](https://hago.ragnagrok.com/en/vef)'s can,
has to be what the server answers at any of them: `files "/" (orPage "index.html" (directory
"web"))` sends it where there is no file, but for a name with a dot, as `/logo.png`.

## Around the handlers

Middleware is a function from a `Handler` to another. `logged` writes a line for each request, and
this one asks for a key:

```haskell
withKey :: String -> Handler -> Handler
withKey key next r
  | header "Authorization" r == Just ("Bearer " ++ key) = next r
  | otherwise = pure (withStatus 401 (text "a key is needed"))
```

It goes around one handler, `route "POST /tasks" (withKey key (create box))`, or around all of them,
the 404s included, since `routes` makes one handler of a list:

```haskell
main = serve ":8080" [route "/" (logged (routes pages))]
```

## When something goes wrong

- **A handler that fails answers 500,** and the server goes on. The client is told nothing else; the
  reason and the place go to standard error:

  ```
  error: GET /price/pie: no price for pie
    at shop.hgo:12:5
  ```

  `exitWith` in a handler still ends the program.
- **What the server answers by itself,** a 404, a 405, a 413 or that 500, is a line of text. An API
  that has its errors in JSON says so in the settings (below):

  ```haskell
  serveWith (defaultSettings {refuse = \status why -> withStatus status (json (object ["error" .= why]))}) ":8080" api
  ```

  `why` is the name of the status, as `"page not found"`, and never what the handler failed with.
- **A client that goes away does not stop its handler,** as in Go: what the handler does may be for
  others too, as a call to another service that other requests wait for, and the answer is
  thrown away. What is only for that client stops: a `stream` or `events` is cancelled, as a
  `race` does what loses it, where it waits, its cleanups run, and what it was waiting for (a query
  given the thread's [context](12-calling-go.md#contexts), another request) stops too. So is a
  handler wrapped in `stopsWhenGone`, for work too dear to finish for no one.
- **`serve` ends with the program.** With Ctrl-C or `SIGTERM`, what a container is sent, it takes no
  more requests, lets those in progress end for up to ten seconds, and returns, so the cleanups
  around it run; a second Ctrl-C ends the program at once. It does the same when its thread is
  cancelled, as by a `race`. After the ten seconds the handlers left are cancelled, and have one
  more to clean up.
- **A port in use is a failure that says so.** `listen` gives it as a value, and `serveOn` serves on
  what it gave; with port 0 it is any that is free, and `address` says which.

  ```haskell
  listen "127.0.0.1:0" >>= either putStrLn (\l ->
    withAsync (serveOn defaultSettings l pages) (\_ -> work ("http://" ++ address l)))
  ```

`serveWith` takes `Settings`: the limits, which Go's server does not have unless it is told, the
server's own answers, and the certificate, for HTTPS (`defaultSettings {certificate = Just ("cert.pem", "key.pem")}`).

| | By default |
| --- | --- |
| `maxBody`, `maxHeaders` | 10 MB, 64 KB |
| `readTimeout`, for the headers and then for the body | 60 s |
| `writeTimeout`, for the client to read each part of the answer | 60 s |
| `idleTimeout`, between two requests of a connection | 120 s |
| `stopTimeout`, for the requests in progress when the server stops | 10 s |
| `stopDelay`, how long it goes on taking requests after SIGTERM | 0 s |

None of them limits how long a handler takes: `timeout` (`System.Timeout`) does.

Behind a proxy that shares out the requests among several servers, one can be stopped, and another version of it begun, with
no request lost. The proxy looks every second at a route that says whether the server takes more, and `stopDelay`, of a few
seconds, is the time that it has to see that it does not:

```haskell
ready r = isStopping r >>= \leaving -> pure (if leaving then withStatus 503 (text "leaving") else text "ready")
```

## Streams

An answer that does not fit in memory, or that is not known yet, is written as it is made:

```haskell
export r = pure (stream "text/csv" (\write _ -> forM_ rows (\row -> write (Csv.encode [row]))))

clock r = pure (events (\send -> forever (threadDelay 1000000 >> getCurrentTime >>= send . show)))
```

`stream` gives the function `write`, and `flush`, which sends what was written so far. `events`
sends server-sent events, which a page reads with `new EventSource("/clock")`: each `String` is the
data of one. An `events` is cancelled as soon as the server begins to stop, since it has no end of
its own, and the browser connects again by itself.

### Telling everyone

A chat, or anything that tells each client what another did, gives each one a channel of its own,
which its handler receives from:

```haskell
type Room = MVar (Int, Map Int (Channel String))   -- the next number, and who is listening

chat room =
  [ route "GET /room" (\_ -> pure (events (\send ->
      bracket (enter room) (leave room) (\mine -> forever (receive mine >>= mapM_ send)))))
  , route "POST /say" (\r -> tell room r.body >> pure noContent)
  ]

tell room line = do
  (_, listeners) <- readMVar room
  forM_ (Map.elems listeners) (\c -> select [onSend c line (pure ()), after 10000 (pure ())])
```

`enter` makes a channel with a buffer and puts it in the map, and `leave` takes it out. When a client
goes away its stream is cancelled, and `leave` runs. `tell` does not wait for who reads
slowly: one whose buffer stays full for 10 ms misses the line
([`examples/http-chat.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/http-chat.hgo),
whole).

What looks shorter is to keep each client's `send` in a list, and `mapM_ (\send -> send line)` from
another thread. It works until a client leaves:

- **There, a client that went away is a failure,** "the client is gone", since it is not that
  thread's request that has to stop. The clients after it in the list are sent nothing, unless each
  `send` has its own `try`; and one that reads slowly makes the rest wait, for up to `writeTimeout`.
- **If nothing stops that failure, it ends that thread and not the program,** unlike
  [any other](14-concurrency.md), and standard error says so: a client must not be able to end a
  server by leaving. The main thread is the exception, as the program ends with it: a loop there that
  writes to clients needs the `try`. In the handler of another request it is a 500, as any failure.
- **After a handler ends, its `write` and `send` only fail** ("the answer has ended"), so a thread
  that it left behind cannot write in the answer to someone else
  ([`examples/http-leaving.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/http-leaving.hgo)).

## Calls with types

`Network.HTTP.Call` is for a server and its clients written in Hago, as a page in
[Vef](https://hago.ragnagrok.com/en/vef) and its server. A record that both import lists the
calls, with what each takes and gives:

```haskell
data Api f = Api
  { tasks :: f () [Task]
  , add   :: f String (Either String Task)
  }
  deriving (Calls)
```

The server gives an answer for each, and says who may make it: `Anyone`, anyone `Signed` in, or
`Only` those the test lets. A record without an answer for one of them does not compile.

```haskell
server :: MVar [Task] -> Api (Answer User)
server box = Api
  { tasks = Anyone (\() -> readMVar box)
  , add   = Only (.admin) (\user title -> create box user title)
  }

main = serve ":8080" (callRoutes signedIn (server box))
```

`signedIn :: Request -> IO (Maybe User)` says who a request is from, from its cookie. A client
calls them by name, as fields of `calls`, which `deriving (Calls)` makes, with each call named
after its field: `call "https://example.com" calls.add "Learn Hago"` gives the `Either String
Task`, or why there is none (`Unreachable`, `Refused` with the status, `Unreadable`). In a
browser, Vef's `ask calls.add title` makes the same call. Where another record has a field of
the same name, a value with its type says which: `api :: Api Call`, `api = calls`, and then
`api.add`.

What travels is JSON ([`Data.Json`](09-the-standard-library.md#json)), read at the type the record
says, so what a client sends can only be such a value. (React's server functions read from the
client more than data, and in December 2025 [that let it run code in the
server](https://react.dev/blog/2025/12/03/critical-security-vulnerability-in-react-server-components).)
Each call is a `POST` to `/calls/NAME` whose body is `application/json`, which a form of another
site cannot send, and a script of another site has to ask the server first, which it does not
allow. A body that is not what the call takes is a 400, a call without a user a 401, and one the
test refuses a 403
([`examples/http-calls.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/http-calls.hgo)).

### Pages left open

When the server is replaced, the pages that were open go on with the old types. `hago diff
--calls` says which of their calls stop working, before that happens. In the project's directory,
with a git tag of what is running now:

```sh
$ hago diff --calls v1.2.0
server/Api.hgo, Api:
  breaks  clear is not answered any more
  breaks  tasks can give Blocked in [].state now, which an old client does not know
  breaks  add takes .due, which is needed now, and an old client does not send it
  fine    tasks gives [].due now
  fine    add takes .urgent now, which can be left out

A client of v1.2.0, as a page left open, fails at 3 calls of this server. To change a call
that is in use, add another one, and remove the old one when nobody has it open.
```

It exits with 1 if one breaks, so a script can stop there before it deploys. It compares what one
side writes with what the other reads, by the rules of `Data.Json`, and not the types themselves: a
field more in what a call gives is fine, and so is a `Maybe` more in what it takes, a list that is a
`Vector` now, or a type with another name. A type whose instance is written by hand is compared as
it is written, and one that changed is to `look` at.

It does not see what is not in the types: who may make a call (`Anyone` that is `Signed` now), nor a
call that means something else with the same type.

## Tests

`answer` gives what a client would get, without a server or a network, so
[`hago test`](02-using-it.md#tests) tests handlers as it does anything else:

```haskell
-- TasksTest.hgo
created :: String -> Property
created title = title /= "" ==> ioProperty $ do
  store <- newStore
  r <- answer (tasks store) (withBody "application/json" (encode (object ["title" .= title])) (request "POST" "/tasks"))
  pure (r.status === 201)
```

A handler that fails is a failure there, and the test says why. `send`, of `Network.HTTP`, takes the
same `Request`, with a whole URL, to a server that is running.

## Compression

Text, JSON, scripts and drawings of SVG go compressed with gzip, from 1 KB on, to a client that says it
takes them so, which every browser does: files, streams and what a handler gives. A stream is
compressed whatever its length, which is not known when it begins, and is still sent when it is
flushed. What is compressed already, as a picture, goes as it is, and so do `events`,
which would keep 800 KB of memory each while a page is open. It takes 0.2 ms for the 60 KB of a list
of orders, which become 10. `defaultSettings {compress = False}` is for who has something in front that
does it better, and an answer with `Cache-Control: no-transform` is left alone.

## What is safe already, and what is not

- A header's value cannot begin another header: a line end in it is a space.
- A file cannot be outside its directory (above).
- A cookie of `withCookie` goes only over HTTPS (and to `localhost`), JavaScript cannot read it, and
  other sites' forms do not send it. `setCookie` changes that, and how long it lasts. Its value can
  be any text.
- A slow client, or one that sends without end, meets the limits above.
- **In `html`, what comes from a client goes through `escapeHtml`,** or it can be a script:
  `html ("<p>" ++ escapeHtml name ++ "</p>")`.
- **A `redirect` to an address the client gave** can go to any site.

What is not here: WebSockets, and HTTP/2 without HTTPS. Go's
`net/http` can still be called by hand, as
[`examples/net-http.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/net-http.hgo) does.

## What it costs

Requests a second over the loopback, with 64 connections, on an i7-12700K with Go 1.27, 2026-12-16
([`bench/http.sh`](https://github.com/Ragnagrok/hago/blob/main/bench/http.sh), the median of five
runs of two seconds, interleaved; the client uses the same processors):

| | Hago | Go | Go, `GOGC=800` |
| --- | --- | --- | --- |
| a text | 564,000 | 332,000 | 615,000 |
| ten records as JSON | 470,000 | 160,000 | 519,000 |

Hago is not faster than Go at this. Its programs let the heap grow to 32 MB before they collect it
([Performance](16-performance.md)), where Go begins at 4 MB, and with so little alive that decides the
figure. With about the same setting (the last column), the module costs 8 to 10%: a request makes 40
objects (3.5 KB) where Go's makes 21 (2.2 KB).
