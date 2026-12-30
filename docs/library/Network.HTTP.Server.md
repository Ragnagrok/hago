# Network.HTTP.Server

An HTTP server, over Go's net/http.

  main :: IO ()
  main = serve ":8080"
    [ route "GET /hello/{name}" (\r -> pure (text ("Hello, " ++ pathValue "name" r)))
    , route "POST /tasks"       (createTask db)
    , files "/static/"          (directory "static")
    ]

A handler is a function from the Request to the Response, and middleware
one from a Handler to another. Each request is answered on a thread of its
own, so what handlers share is in an MVar.

The patterns are those of Go's ServeMux. {name} is one part of the path,
and {name...} at the end the rest of it; a pattern that ends in / takes
every path below it, unless it ends in {$}; GET takes HEAD too, and a
pattern without a method takes any; "example.com/" is only for that host.
When two take a request, the more specific one has it, whatever their
order, and if neither is, the program fails when it starts. A path that no
pattern has is answered 404, and one that only has it with other methods
405, unless "/" takes everything.

A handler is given a request that has arrived whole, with its body, which
is why it is not an action to read it. A body over the limit (Settings) is
answered 413, and does not get to the handler.

A handler that fails answers 500, the reason goes to standard error and not
to the client, and the server goes on. When the client goes away, the
handler goes on, as in Go: what it does may be for others too, as a call
that other requests wait for. A stream or events, which are only for that
client, are cancelled then, as what loses a race of Control.Concurrent.Async
is: they stop where they wait, and their cleanups run; and so is a handler
wrapped in stopsWhenGone.

What the server answers by itself, those 404, 405, 413 and 500, is a line of
text, and what an API wants if the settings say it:

  defaultSettings {refuse = \status why -> withStatus status (json (object ["error" .= why]))}

Request, Response, request, withBody, header, withHeader and bodyBytes are
Network.HTTP's, and come with this module too.

Its source is [`lib/Network/HTTP/Server.hgo`](../../lib/Network/HTTP/Server.hgo).

## Serving

```haskell
data Settings
  = Settings { maxBody :: Int, maxHeaders :: Int, readTimeout :: Int, writeTimeout :: Int, idleTimeout :: Int, stopTimeout :: Int, stopDelay :: Int, compress :: Bool, certificate :: Maybe (String, String), refuse :: Int -> String -> Response }
```

What a server does with every client. The most bytes that a body may have,
and the headers; how long the headers may take to arrive, and then the body;
how long the client may take to read each part of the answer; how long a
connection is kept for its next request; how long those in progress have
when the server stops, and how long it goes on as before when the system asks it to (SIGTERM), for a proxy that
shares out the requests to give it no more of them; whether answers are compressed; for HTTPS, the files with the certificate and its
key; and what is answered to a request that has no handler, or whose handler failed, with its status and what
that is called ("page not found", "internal server error"). Times are in microseconds, as threadDelay's.

```haskell
defaultSettings :: Settings
```

10 MB for a body and 64 KB for the headers; a minute to read and to write,
two between requests and ten seconds to stop; compressed; and HTTP. There is no limit to
what a handler takes: System.Timeout's timeout puts one.

```haskell
serve :: String -> [Route] -> IO ()
```

serve address routes. ":8080" is that port on every address the computer
has, and "127.0.0.1:8080" only for programs on it. If it cannot listen
there, because the port is in use, it is a failure that says so: listen
gives it as a value.

It serves until Ctrl-C, or until the system asks the program to end
(SIGTERM), or until its thread is cancelled. Then it takes no more
requests, lets those in progress end, for up to ten seconds, and returns. A
second Ctrl-C ends the program at once.

```haskell
serveWith :: Settings -> String -> [Route] -> IO ()
```

serve, with other settings: defaultSettings {maxBody = 100000000}.

```haskell
foreign import go type "net.Listener" Listener
```

Where a server listens.

```haskell
listen :: String -> IO (Either String Listener)
```

Listens on an address, for serveOn. Port 0 is any that is free, as tests
need, and address says which.

```haskell
address :: Listener -> String
```

The host and the port: "127.0.0.1:40213".

```haskell
serveOn :: Settings -> Listener -> [Route] -> IO ()
```

Serves until its thread is cancelled, and closes the listener. It leaves
signals to the program.

  listen "127.0.0.1:0" >>= either error (\l ->
    withAsync (serveOn defaultSettings l rs) (\_ -> HTTP.get ("http://" ++ address l ++ "/hello/Ana")))

```haskell
stopsWhenGone :: (Request -> IO Response) -> Request -> IO Response
```

A handler that is cancelled when its client goes away, as a stream is: for
work that is only for that client, and costs too much to finish for no one.
It stops where it waits, and its cleanups run.

## Routes

```haskell
type Handler = Request -> IO Response
```

```haskell
data Route
```

A pattern, and the handler of the requests it takes.

```haskell
route :: String -> (Request -> IO Response) -> Route
```

```haskell
files :: String -> Files -> Route
```

The files below a path, with their content types, for GET and HEAD. A
browser asks for a part of one, or whether it changed, as Go's
ServeContent lets it: by the content, in an ETag, and not by the date, that
in an image of a container may be the same for every version. A directory is
its index.html, and its files are not listed. See file for what is never sent.

  files "/static/" (directory "static")

```haskell
routes :: [Route] -> Request -> IO Response
```

The handler that gives each request to the route that takes it, for what
goes around them all, a 404 included:

  serve ":8080" [route "/" (logged (routes pages))]

```haskell
logged :: (Request -> IO Response) -> Request -> IO Response
```

Writes a line to standard error for each request that is answered: when it
came, what was asked, the status, and how long the handler took, with the
time to send it for a stream or a file.

  2026-12-16 16:20:01 GET /hello/Ana 200 0.3 ms

A handler that fails has no line here: the server says why it did.

```haskell
answer :: [Route] -> Request -> IO Response
```

What a client would be answered, without a server or a network: for tests.

  hello :: Property
  hello = ioProperty $ do
    r <- answer pages (request "GET" "/hello/Ana")
    pure (r.body === "Hello, Ana")

A handler that fails is a failure here, as it is for a test. A stream or
a file is whole in the body.

## What is asked

```haskell
pathValue :: String -> Request -> String
```

What {name} took of the path, decoded. The name is one of the route's: if
it has no {name}, it is a mistake in the program, and a failure that says so.

```haskell
path :: Request -> String
```

The path, decoded, without the query.

```haskell
queryParam :: String -> Request -> Maybe String
```

A parameter of the query, the first with that name: queryParam "page" of
"/tasks?page=2" is Just "2".

```haskell
queryParams :: Request -> [(String, String)]
```

All of them, in their order. [v | ("tag", v) <- queryParams r] are those
with one name.

```haskell
formValue :: String -> Request -> Maybe String
```

A field of the form that the body is, as a browser sends it (urlencoded,
or multipart if it has files).

```haskell
formFile :: String -> Request -> Maybe (String, ByteString)
```

A file of the form: the name it had, and its contents.

```haskell
cookie :: String -> Request -> Maybe String
```

The value of a cookie that withCookie gave the client before.

```haskell
remoteAddress :: Request -> Maybe String
```

The address and the port of who is connected, which is the proxy's when
there is one (then X-Forwarded-For says the client's), and Nothing for a
request that the program made.

```haskell
isStopping :: Request -> IO Bool
```

Whether the server was asked to stop, and goes on for a while (stopDelay). It is for the route that a proxy looks at to know who can
take requests, so that it gives no more of them to who is leaving:

  route "GET /ready" (\r -> isStopping r >>= \leaving -> pure (if leaving then withStatus 503 (text "leaving") else text "ready"))

## What is answered

```haskell
text :: String -> Response
```

Text as it is.

```haskell
html :: String -> Response
```

A page. What comes from elsewhere goes in it through escapeHtml, or it
could be a script.

```haskell
json :: ToJson a => a -> Response
```

A value as JSON (Data.Json).

```haskell
bytes :: String -> ByteString -> Response
```

bytes contentType content

```haskell
redirect :: String -> Response
```

Sends the browser to another address, to ask for it with GET (303), as
after a form. withStatus 301 says that it is for ever. An address that
comes from the client can send it to any site.

```haskell
noContent :: Response
```

Done, with nothing to say: 204.

```haskell
notFound :: Response
withStatus :: Int -> Response -> Response
```

```haskell
stream :: String -> ((String -> IO ()) -> IO () -> IO ()) -> Response
```

stream contentType (\write flush -> ...): an answer written as it is made,
which need not fit in memory. What is written is sent when there are some
kilobytes, or when flush says. If the client goes away, write stops the
handler. Other threads can write too: see events.

  stream "text/csv" (\write _ -> forM_ rows (\row -> write (Csv.encode [row])))

```haskell
events :: ((String -> IO ()) -> IO ()) -> Response
```

Server-sent events, which a page reads with JavaScript's EventSource: each
String sent is the data of one. The answer lasts as long as the action,
which is cancelled when the server begins to stop: the browser connects
again by itself.

  events (\send -> forever (threadDelay 1000000 >> getCurrentTime >>= send . show))

To send something to everyone, give each client a channel of its own, which
its handler receives from, and put what is said in all of them, as
examples/http-chat.hgo does:

  events (\send -> bracket (enter room) (leave room) (\mine -> forever (receive mine >>= mapM_ send)))

A client that goes away cancels its own handler, and leave runs. Keeping
every send in a list, for another thread to call, looks shorter, but there
a client that went away is a failure of that thread ("the client is gone"),
which keeps the ones after it from being sent anything unless each send is
in a try of its own, and one that reads slowly makes the rest wait. The
failure ends that thread if nothing stops it, and not the program, unless
it is the main one. Once the handler has ended it is "the answer has ended".

## Cookies

```haskell
withCookie :: String -> String -> Response -> Response
```

Gives the browser a cookie, a name and a text that it sends back with each
request, where cookie finds it, until it is closed. It is for the whole
site, and has defaultCookie's safe answers to the rest.

```haskell
setCookie :: CookieSettings -> String -> String -> Response -> Response
```

withCookie, with other settings. One that lasts for a day:

  setCookie (defaultCookie {maxAge = Just 86400}) "theme" "dark" (redirect "/")

```haskell
data CookieSettings
  = CookieSettings { cookiePath :: String, maxAge :: Maybe Int, secure :: Bool, httpOnly :: Bool, sameSite :: SameSite }

instance Eq CookieSettings
instance Show CookieSettings
```

```haskell
data SameSite = Lax | Strict | None

instance Eq SameSite
instance Show SameSite
```

Whether it goes with the requests that come from other sites: only when a
link brings the user here (Lax), never (Strict), or always (None).

```haskell
defaultCookie :: CookieSettings
```

The whole site, until the browser is closed, secure, httpOnly and Lax. A
site without HTTPS needs {secure = False}.

## Files

```haskell
foreign import go type "*rt_httpFiles" Files
```

Where files come from.

```haskell
directory :: String -> Files
```

Those of a directory of the disk, as they are when they are asked for.

```haskell
embedded :: String -> [(String, ByteString)] -> Files
```

Those that foreign import go embed put in the program, below a directory of
them. It is for the top of a module, to be made once.

  foreign import go embed "static" static :: [(FilePath, ByteString)]

  assets :: Files
  assets = embedded "static" static

```haskell
orPage :: String -> Files -> Files
```

The same files, and a page of them for each address that has no file, for a
program in the page that has addresses of its own (Vef's pages): so a link
to one of them, or the page loaded again there, finds the program.

  files "/" (orPage "index.html" (directory "web"))

One whose last part has a dot, as /logo.png, is a file that is not there,
and is still a 404.

```haskell
file :: Files -> String -> Response
```

One file, for a handler that decides whether to send it. The name can come
from the client: a file outside the directory, or whose path has a name
that starts with a dot (.env, .git), is not found.

  file (directory "reports") (pathValue "name" r)

## Re-exported

- From [Data.Encoding](Data.Encoding.md): `escapeHtml`.
- From [Network.HTTP](Network.HTTP.md): `bodyBytes`, `header`, `request`, `withBody`, `withHeader`.
