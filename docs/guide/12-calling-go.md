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
  when that is below it on the same goroutine. On a goroutine Go started (a `net/http`
  handler's, a `time.AfterFunc`'s) there is none, and the program ends, as when a thread fails.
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
[`examples/http-server.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/http-server.hgo)
serves pages with `net/http`, and asks itself for several at once.

A package from outside Go's standard library (`github.com/...`) needs a `go.mod` that says which
version to use. `hago run` looks for one next to the program and in the directories above it,
and builds the program in that Go module, so what it requires and replaces holds, and the
program can import the module's own Go packages
([`search-path/`](https://github.com/Ragnagrok/hago/tree/main/search-path) does). Without one,
it names the packages and refuses. `hago build` only writes the Go file; building it is up to
you. A [package](08-modules-and-packages.md#packages) of Hago modules can have Go code of its
own, which its modules import by the package's module path (`hago.test/shapes/glue.Distance` in
[`packages/shapes/`](https://github.com/Ragnagrok/hago/tree/main/packages/shapes)).

## What the Go looks like

`map` compiles to a generic Go function. A list is a pointer to its first cell, `nil` when it is
empty, and a `Lazy` value is a pointer to a thunk. A cell and the thunk of its tail are one
allocation (the closure that computes the tail is another):

```go
func map_[T_a any, T_b any](_arg0 func(T_a) T_b, _arg1 List[T_a]) List[T_b] {
	...
		if _arg1 != nil {
			x := _arg1.F0
			xs := _arg1.F1
			return func() List[T_b] {
				hg_c := &struct {
					c  Cons[T_b]
					t1 rt_thunk[List[T_b]]
				}{c: Cons[T_b]{F0: g(x)}, t1: rt_thunk[List[T_b]]{f: func() List[T_b] {
					return map_[T_a, T_b](g, xs.force())
				}}}
				hg_c.c.F1 = &hg_c.t1
				return &hg_c.c
			}()
		}
	...
}
```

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
