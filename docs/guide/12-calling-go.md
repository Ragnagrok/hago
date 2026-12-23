# Calling Go, and what the Go looks like

## Calling Go

```haskell
foreign import go "strings.Repeat" repeatString :: String -> Int -> String
foreign import go "strconv.Atoi"   parseInt     :: String -> Either String Int
foreign import go "fmt.Println"    goPrintln    :: String -> IO ()
foreign import go "math.MaxInt32"  maxInt32     :: Int
```

- `Int`, `Bool`, `Char` and `String` are Go's `int`, `bool`, `rune` and `string`, so values cross
  the boundary unchanged. `Integer` is a `*big.Int` that is never modified.
- A Go slice is a `Data.Vector`, and `[]byte` is `Data.ByteString`'s `ByteString` too. Hago code
  never changes one, so a Go function that writes on the slice it is given must be given a copy.
- A Go function that returns `(T, error)` is declared as returning `Either String T`, or
  `IO (Either String T)` if it has effects. One that returns only an `error` is an
  `Either String ()`. Declared with `IOError` instead of `String`, the error comes as the
  Prelude's `IOError`, whose kind `errors.Is` tells (`fs.ErrNotExist` is `NotFound`), as for a
  function of `os`: `foreign import go "os.Remove" remove :: String -> IO (Either IOError ())`.
- `IO ()` means the Go function is called for its effects and its results are ignored.
- The package is imported from the path before the last dot: `"path/filepath.Join"` imports
  `path/filepath`.
- A function declared without `IO` is a promise you make that it is pure.
- A Hago function given to Go and called back by it fails as Hago code does: a failure or an
  `exitWith` in it goes on, through the Go code in between, to the Hago code that called Go,
  whose `try` can stop it and whose cleanups run
  ([`examples/callback-failures.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/callback-failures.hgo)),
  when that is below it on the same goroutine. On a goroutine Go started (a
  `time.AfterFunc`'s, or a handler's given to `net/http` by hand) there is none, and the program ends, as when a thread fails.
  The Go in between is left as the failure left it, as in Go when a panic goes through a
  library.
- A polymorphic one is a generic Go function, whose type parameters are the Hago type variables
  in the order they first appear in the signature.

A Go type that Hago code only passes around is declared with `foreign import go type`:

```haskell
foreign import go type "*net/url.URL" URL
foreign import go "net/url.Parse" parseURL :: String -> Either String URL
foreign import go type "*rt_MVar" MVar a       -- the runtime's, generic: *rt_MVar[T]
```

It has no constructors, so Hago code cannot look inside it or make one; Go functions do that, and
so do its fields and methods. A symbol that starts with a dot is a selector on the first
argument, followed by the other arguments if there are any:

```haskell
foreign import go ".Scheme"          scheme     :: URL -> String            -- u.Scheme
foreign import go ".Hostname()"      hostname   :: URL -> String            -- u.Hostname()
foreign import go ".Query().Get"     queryParam :: URL -> String -> String  -- u.Query().Get(k)
```

A Hago function or action given to a Go function becomes the Go function it expects, taking all
its arguments at once and running the action it makes:

```haskell
foreign import go "strings.Map" mapRunes :: (Char -> Char) -> String -> String
foreign import go ".HandleFunc" handleFunc
  :: ServeMux -> String -> (ResponseWriter -> Request -> IO ()) -> IO ()
```

Go may call it from any goroutine, so a program that gives Go a function gets the concurrent
runtime (see [Concurrency](14-concurrency.md)). A Go function that calls the functions it is
given one at a time, never from two goroutines at once, as `strings.Map` does on its own
goroutine or a game library its update and draw, is declared `foreign import go sequential
"strings.Map" ...`, and the program keeps the runtime for one goroutine, whose thunks take no
lock.
[`examples/net-http.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/net-http.hgo)
serves pages with `net/http`, called by hand, and asks itself for several at once. The library has
[a server](17-http-servers.md) that does it.

### Contexts

Go code that waits for long (a query, a request, a subprocess) takes a `context.Context`, whose
end tells it to stop. `Control.Concurrent.Context` has the one the thread runs under, to give it,
so that a `race` or a `timeout` around it stops it too:

```haskell
foreign import go ".QueryContext" query :: DB -> Context -> String -> IO (Either String Rows)

rows <- timeout 2000000 (currentContext >>= \context -> query db context "select ...")
```

In the other direction, `withContext` runs an action under a context Go gives. A handler's
request has one, which ends when who asked is gone:

```haskell
foreign import go ".Context()" requestContext :: Request -> Context

handle w r = try (withContext (requestContext r) (answer w r)) >>= ...
```

When the context ends, `withContext` is a failure with the reason (`context canceled`). A function
that Go calls on a goroutine Go started is under no other context: what cancels the thread that
started the server does not cancel its handlers
([`examples/concurrent-http.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/concurrent-http.hgo)).

A Go function that waits and takes no context cannot be told, so a `race` it loses waits for it.

### Go packages and `go.mod`

A package from outside Go's standard library (`github.com/...`) needs a `go.mod` that says which
version to use. `hago run` looks for one next to the program and in the directories above it,
and builds the program in that Go module, so what it requires and replaces holds, and the
program can import the module's own Go packages
([`search-path/`](https://github.com/Ragnagrok/hago/tree/main/search-path) does). Without one,
it names the packages and refuses, as `hago build` does when it makes an executable; when it
writes Go, building it is up to you. A [package](08-modules-and-packages.md#packages) of Hago modules can have Go code of its
own, which its modules import by the package's module path (`hago.test/shapes/glue.Distance` in
[`packages/shapes/`](https://github.com/Ragnagrok/hago/tree/main/packages/shapes)).

## A Go package written in Hago

A module can give functions to Go, and is then a Go package:

```haskell
module Shop where

import qualified Data.Map as Map

foreign export go "Total" total :: Int -> String -> Double
foreign export go "Price" price :: String -> Maybe Int
foreign export go "Parse" parse :: String -> Either String [Int]

prices :: Map.Map String Int
prices = Map.fromList [("apple", 3), ("pear", 5)]

price :: String -> Maybe Int
price what = Map.lookup what prices

total :: Int -> String -> Double
total n what = fromIntegral (n * Map.findWithDefault 0 what prices)

parse :: String -> Either String [Int]
parse line = case mapM read (words line) of
  Nothing -> Left ("not numbers: " ++ line)
  Just ns -> Right ns
```

`hago build Shop.hgo -o shop/shop.go` writes `package shop`, the module's name in small letters, with
what it uses of Hago's library inside, and a Go program imports it as any other package of its module:

```go
fmt.Println(shop.Total(3, "pear")) // 15
price, ok := shop.Price("fig")     // 0 false
ns, err := shop.Parse("1 2 x")     // [] not numbers: 1 2 x
```

The function's type in Go comes from the one it is given there, which may be less general than its own:

| Hago | Go |
| --- | --- |
| `Int`, `Double`, `Bool`, `Char`, `String` | `int`, `float64`, `bool`, `rune`, `string` |
| `Integer`, `Word8`, `Int64`, `ByteString`… | `*big.Int`, `uint8`, `int64`, `[]byte`…; and a type of `foreign import go type` |
| `[a]` | `[]a`, which is copied |
| `(a, b)`, as a result | two results |
| `Maybe a`, as a result | `(a, bool)` |
| `Either String a`, as a result | `(a, error)`, or an `error` for `Either String ()` |
| `IO a`, as a result | what the action gives, when it is called |

Other types stay in Hago: a `String` with `Data.Json` takes a record from one side to the other.
Without a name between quotes, it is the function's with a capital: `foreign export go total` is
`Total`. A failure is a panic whose value is an `error`, with the place in the `.hgo`. The functions
can be called from several goroutines, and may start threads. Two packages made so are two programs'
worth of Hago, which share nothing: to export from several modules, import them in one that does.

`//go:generate hago build Shop.hgo -o shop/shop.go` in the Go program keeps the package up to date
with `go generate`.

### A WebAssembly module

The same module, compiled for `wasip1`, is a WebAssembly module whose exports are those functions
(Go's `//go:wasmexport`), for a program in any language that runs one, as a plugin:

```sh
GOOS=wasip1 GOARCH=wasm hago build Shop.hgo -o shop.wasm
```

It is a reactor: the host calls `_initialize` once and then what it likes. WebAssembly knows only
numbers, so a function takes and gives an `Int` (64 bits), a `Double`, a `Bool`, a `Char` or a number of
32 or 64 bits, and can also take a `String`, which is two for the host: where it is in the memory, and
how many bytes it has.

## Files inside the program

`foreign import go embed` puts a file in the program when it is compiled, as Go's `//go:embed`
does, so that what runs is one file that does not look for others:

```haskell
foreign import go embed "templates/page.html" page   :: String
foreign import go embed "logo.png"            logo   :: ByteString
foreign import go embed "static"              static :: [(FilePath, ByteString)]
```

- The path is from the directory of the `.hgo` file that declares it, with `/` on every system,
  and the file is in that directory or below it: a path with `..`, an absolute one and a
  symbolic link are refused, as in Go. So a module of a
  [package](08-modules-and-packages.md#packages) has its own files, which come with the package.
- One file is a `String` or `Data.ByteString`'s `ByteString`. A `String` has the file's bytes as
  they are, as `readFile`'s does.
- Several are a list of each one's path, as written from that directory
  (`"static/css/site.css"`), and its contents, a `String` or a `ByteString`, in the order of the
  paths. They are those of a directory and the ones in it, or those that match a pattern, as in
  Go: `"static/*.css"`, where `*` and `?` stop at a `/` and `[a-z]` is one character of those.
  In a directory, names that start with `.` or `_` are left out, unless the path says
  `"all:static"`; a pattern takes those it matches. `Map.fromList static` finds a file by its
  path, as Go's `embed.FS` does.
- The file is read each time the program is compiled, not when it runs. `hago check` says if it
  is not there.
- At the prompt, the path is from the current directory.

The contents go in the generated Go as a string, not as a `//go:embed`, which would need the
files next to the Go: what `hago build` writes is still one file that `go build` takes anywhere.
The binary is the same size, and the program reads the contents from it as it needs them, with
no copy on the heap. Go compiles the string fast enough for tens of megabytes (a file of 20 MB
that is not text adds 0.8 s to `hago run`, and one of 1 MB nothing that shows), but with Go's
`//go:embed` it would take 0.2 s, so hundreds of megabytes are better beside the program, read
with `readFile`. A `ByteString` from a file is memory that nothing can write on: a Go function
that writes on the bytes it is given ends the program, unless it is given a `copy`.
([`examples/embed-files.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/embed-files.hgo).)

## In a browser

Go compiles for WebAssembly, and so do Hago's programs. `GOOS` and `GOARCH`
say so to `hago build`:

```sh
GOOS=js GOARCH=wasm hago build Main.hgo -o page.wasm
```

The Go of a program with threads is another there, so `hago build -o main.go` needs
`GOOS` too.

[Vef](https://hago.ragnagrok.com/en/vef) makes web pages this way, in the style of Elm, and
[Hög](https://hago.ragnagrok.com/en/hog) games: each has a command that does this and makes the
page that starts the program. What calls the browser is Go's `syscall/js`.

### With TinyGo

[TinyGo](https://tinygo.org) compiles the same Go to a page a fifth of the size: Vef's table of
rows is 137 KB compressed, and 746 with Go, as fast. It takes some seconds, so it is for
publishing:

```sh
HAGO_GO=tinygo GOOS=js hago build Main.hgo -o main.go
tinygo build -target=wasm -no-debug -opt=2 -stack-size=1MB -o page.wasm main.go
```

`HAGO_GO=tinygo` asks for Go that is for TinyGo, whose `int` has 32 bits in WebAssembly: Hago's
`Int` has 64 wherever a program runs, so it is Go's `int64` there, and `Word` its `uint64`. A function of Go's standard
library that a program [imports](#calling-go) with an `Int` is given an `int`, converted. One of
another package has to take an `int64` there, which an alias in two files with build tags says
(`type Int = int`, and `type Int = int64` with `//go:build tinygo`).

Threads work as with Go, those that are stopped too (`timeout`, `race`, `withAsync`, `cancel`). What
TinyGo does not have is an HTTP server; and a program that fails in deep recursion may say less
than with Go.

## What the Go looks like

A list is a pointer to its first cell, `nil` when it is empty, and a `Lazy` value is a pointer to a
thunk. A cell, the thunk of its tail and what the tail uses are one allocation: `from a b = if a >
b then [] else a : from (a + 1) b` compiles to

```go
func Main_from(a int, b int) List[int] {
	if a > b {
		return List[int](nil)
	}
	hg_c := &struct {
		c  Cons[int]
		t1 struct { t rt_thunk[List[int]]; e0, e1 int }
	}{c: Cons[int]{F0: a}, t1: ...{t: rt_own(func(hg_t *rt_thunk[List[int]]) List[int] {
		hg_e := (*struct { t rt_thunk[List[int]]; e0, e1 int })(rt_unsafe.Pointer(hg_t))
		a, b := hg_e.e0, hg_e.e1
		return Main_from((a + 1), b)
	}), e0: a, e1: b}}
	hg_c.c.F1 = &hg_c.t1.t
	return &hg_c.c
}
```

A closure would be a second object for each cell. It is still one in a function with type parameters,
which needs to keep its types, and when the tail uses more than four variables, or one that is a large
struct.

- **Data types** are kept the cheapest way their shape allows. One with one constructor and one
  strict field is the type it wraps (see [Newtypes are
  free](10-newtypes-synonyms-and-deriving.md#newtypes-are-free-and-so-is-data-with-one-field)).
  One with a single constructor is that constructor's struct, passed by value; if it is too big
  for that (more than eight words) or contains itself, a pointer to the struct, whose fields are
  read through it. A small sum that does not contain itself (`Maybe`, `Either`, `Ordering`) is
  one struct with a tag, also by value. One with two constructors, one without fields (a list,
  `Data.Map`'s trees), is a pointer, `nil` for the empty one. Anything else is a Go interface
  with a struct per constructor. A field of a type that contains itself counts as the pointer or
  interface it is, so a record with a `Map` in it is still kept by value.

- **Every line of the Go says which definition of the source it comes from,** with Go's line
  directives (`/*line shop.hgo:12:1*/`), so a trace, a profile (`pprof`) and the place a failure
  is reported in are in the `.hgo` files, the Prelude's and the library's under `<hago>/`. Each
  statement of a `do` block in IO, and in pure code each clause, guard and `case` alternative,
  has the line it is written on (where its body starts), through a mark in front of it that
  makes no code; what is between them has the line of the one before, as the core the
  optimisations work on keeps no other positions inside expressions, and an `error` has its own
  line and column. A failure names the innermost place in the program's own files that it went
  through. The directives make the Go a third bigger and `go build` 6% slower, and cost nothing
  when the program runs.
- **Polymorphism** becomes Go generics.
- **Calls** to known functions are direct Go calls. Partial application and function values use
  curried closures.
- **Self tail calls** become a `for` loop, so `filter` skips elements and accumulator loops run
  in constant stack. Functions that end calling each other in a circle (a state machine,
  `isEven` and `isOdd`) are one `for` loop over which of them is running, at the top level or
  local
  ([`examples/loops.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/loops.hgo)). A
  call is at the end also on the right of `&&` and `||`, in the function given to `maybe` or
  `either`, in a `Lazy` argument forced at the end, and at the end of a `do` block in `Maybe` or
  `Either`
  ([`examples/tail-calls.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/tail-calls.hgo)).
