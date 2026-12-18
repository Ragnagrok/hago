# Network.HTTP.Call

Calls from a client to a server, with types: a record of them, which both
sides import, is the whole list of what the server answers.

  data Api f = Api
    { tasks :: f Everything [Task]
    , add   :: f New (Either String Task)
    } deriving (Calls)

The server gives an answer for each, and says who may call it:

  server :: MVar [Task] -> Api (Answer User)
  server box = Api
    { tasks = Anyone (\Everything -> readMVar box)
    , add   = Only (.admin) (\user new -> create box user new)
    }

  main = serve ":8080" (callRoutes signedIn (server box))

and a client calls them by name, as a field of calls:

  call "http://localhost:8080" calls.add (New "Learn Hago")

A record without an answer for one of them does not compile, and deriving
(Calls) names each call after its field, and makes the route of each, so no
name is written twice. What a call takes and gives travel as JSON
(Data.Json), read at the type the record says: what a client sends can only
be such a value.

Each call is a POST to /calls/NAME, whose body is JSON: a page of another
site cannot make one (a form cannot say application/json, and a script of
another site asks first, which the server does not allow).

Its source is [`lib/Network/HTTP/Call.hgo`](../../lib/Network/HTTP/Call.hgo).

```haskell
newtype Call a b
```

A call, by its name: it takes an a, and gives a b.

```haskell
named :: String -> Call a b
callName :: Call a b -> String
```

```haskell
callPath :: Call a b -> String
```

Where a call is asked, from the server's root.

```haskell
class Calls api where
  calls :: api Call
  answers :: api (Answer user) -> [Endpoint user]
```

A record of calls, over what each field is: a Call for a client, an Answer
for the server. deriving (Calls) writes the instance of a record whose
every field is f of what it takes and what it gives.

```haskell
data Answer user a b
  = Anyone (a -> IO b)
  | Signed (user -> a -> IO b)
  | Only (user -> Bool) (user -> a -> IO b)
```

What the server answers a call with, and who may make it: anyone, anyone
signed in, or those signed in that the test lets.

```haskell
data Endpoint user
```

A call's answer as a route: its name, and how a body is answered, by whom.

```haskell
endpoint :: (FromJson a, ToJson b) => String -> Answer user a b -> Endpoint user
```

```haskell
callRoutes :: Calls api => (Request -> IO (Maybe user)) -> api (Answer user) -> [Route]
```

The routes of a server's answers, given who signed in a request, if
anyone.

```haskell
data Failure = Unreachable String | Refused Int String | Unreadable String

instance Eq Failure
instance Show Failure
```

Why a call has no answer: the server could not be reached, it refused (with
the status and what it said), or its answer was not what the call gives.

```haskell
call :: (ToJson a, FromJson b) => String -> Call a b -> a -> IO (Either Failure b)
```

Makes a call to the server at a URL ("https://example.com"), with Go's
client. In a browser, Vef's ask makes it with the browser's.
