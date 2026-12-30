# Network.HTTP

Asking web servers for pages, with Go's net/http: get and post, and send
for any other request, with the whole answer read. An error is a failure
to reach the server; an answer with any status, 404 included, is a
Response. Import it qualified: import qualified Network.HTTP as HTTP.

  HTTP.get "https://example.com" >>= either putStrLn (\r -> putStr r.body)

  HTTP.send (HTTP.withHeader "Authorization" ("Bearer " ++ token)
    (HTTP.withBody "application/json" (encode task) (HTTP.request "PUT" url)))

There is no limit of time: System.Timeout's timeout, around any of them,
puts one. Network.HTTP.Server has the server, with these same Request and
Response.

Its source is [`lib/Network/HTTP.hgo`](../../lib/Network/HTTP.hgo).

```haskell
data Request
  = Request { method :: String, url :: String, headers :: Lazy [(String, String)], body :: String, origin :: Origin }

instance Eq Request
instance Show Request
```

What is asked for: request makes one. The url is a whole one for send, and
for a server what comes after the host, "/tasks?done=yes". The names of
headers are the same in capitals or not. The origin is what a server knows
besides, as the route that took the request, for Network.HTTP.Server's
functions.

```haskell
data Response
  = Response { status :: Int, headers :: [(String, String)], body :: String, source :: Source }

instance Eq Response
instance Show Response
```

What is answered. The source is Body, except for the streams and files a
server sends, which have an empty body: see Network.HTTP.Server.

```haskell
data Source = Body | Written (Int -> [(String, String)] -> Exchange -> IO ())
```

Where what a server sends comes from: the body, or what writes it, given
the status and the headers.

```haskell
foreign import go type "*rt_httpOrigin" Origin
```

```haskell
foreign import go type "*rt_httpExchange" Exchange
```

A connection with a client that waits for its answer.

```haskell
request :: String -> String -> Request
```

request method url, with no headers and no body. A field changes it, as in
(request "DELETE" url) {body = "all"}.

```haskell
withBody :: String -> String -> Request -> Request
```

withBody contentType content

```haskell
send :: Request -> IO (Either String Response)
```

Makes the request, and gives the answer. One that sends somewhere else
(301, 302, 303, 307, 308) is followed, as Go and browsers do, up to ten.

```haskell
sendOutside :: Request -> IO (Either String Response)
```

send, for a url that somebody else wrote, as where to tell of a sale: a
server is where they are not, and would ask for them what only it may ask.
It goes to the internet, and not to an address of the machine itself or of
its network (localhost, 10.0.0.1, 169.254.169.254), whatever the name leads
to and wherever the answer sends; and an answer of more than 10 MB is a
failure. It takes as long as they want: put a timeout around it. Do not
show them why it failed, which says what there is inside.

```haskell
get :: String -> IO (Either String Response)
```

```haskell
post :: String -> String -> String -> IO (Either String Response)
```

post url contentType body

```haskell
postBytes :: String -> String -> ByteString -> IO (Either String Response)
```

post, with a body in bytes.

```haskell
header :: { headers :: [(String, String)] } r => String -> r -> Maybe String
```

The header with that name, of a Request or a Response, or the first of
them if there are several.

```haskell
withHeader :: { headers :: [(String, String)] } r => String -> String -> r -> r
```

With the header, instead of what it had under that name.

```haskell
bodyBytes :: { body :: String } r => r -> ByteString
```

The body in bytes, as it was sent: an image, a compressed file. It is not
a copy.
