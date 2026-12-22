# Mutable state

## Procedures

A `procedure` is a block of steps that changes local variables, and it is a pure function all the same:

```haskell
placeWaiting :: Map Int Int -> [Int] -> ([Int], [Int])
placeWaiting stock waiting = procedure
  var placed = []
  var others = []
  for n in waiting do
    case Map.lookup n stock of
      Just have | have > 0 -> placed := placed ++ [n]
      _ -> others := others ++ [n]
  return (placed, others)

collatz :: Int -> Int
collatz start = procedure
  var n = start
  var steps = 0
  while n /= 1 do
    if even n then n := div n 2 else n := 3 * n + 1
    steps := steps + 1
  steps
```

- **`var x = e` makes a variable, and `x := e` changes it.** Only the block that made it changes it: a function inside
  the block sees the value the variable had when the function was made, and cannot change it. Nothing outside sees it,
  so the type of `placeWaiting` says all that it does.
- **`for p in xs do`** goes over a list or any `Foldable` (`Map.toList m`, `[1 .. n]`); an element that does not match `p`
  is skipped. **`while c do`** goes on while `c` holds. Inside either, `break` ends the loop and `continue` goes on to the
  next turn. **`if c then ...`** needs no `else` among the steps, and several steps after a `then`, an `else` or a `->`
  go in a `do`, as in Haskell: `if c then do`, and the steps below it.
- **`return e` ends the procedure with `e`,** from wherever it is; its last line, if no `return` comes first, is its
  value. A line whose value nothing uses, as `x + 1` alone, is refused.
- **The same steps go in a `do`,** where `<-` also gives a variable the result of an action: `var count = 0`, `for line in
  ls do` with `putStrLn line` and `count := count + 1` in it. There `return` is Haskell's, which ends nothing, as in
  `Just _ -> return ()`. A `do` that has none of them is as it was.
- **It costs nothing:** the compiler writes the block as pure code before checking it, each `:=` a new binding and each
  loop a local function that calls itself, which becomes a Go loop. A `while` of a hundred million turns takes 0.2 s.
  [`examples/procedures.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/procedures.hgo) has them all.

The rest of this page is about state that is shared, or too big to copy: references, mutable vectors and hash tables.

```haskell
import Control.Monad.ST
import Data.STRef
import Data.IORef

sumST :: [Int] -> Int           -- a pure function that mutates inside
sumST xs = runST $ do
  total <- newSTRef 0
  mapM_ (\x -> modifySTRef' total (+ x)) xs
  readSTRef total

main = do
  counter <- newIORef 0
  mapM_ (\x -> modifyIORef' counter (+ x)) [1 .. 10]
  readIORef counter >>= print   -- 55
  print (sumST [1 .. 10])       -- 55
```

- **Most code does not need it:** a fold, a `Data.Map` or the `State` monad say the same without
  changing anything. Mutation pays when the algorithm is written in terms of it, reaching and
  changing elements by position or by key: a sieve, a dynamic programming table, the visited set
  of a graph search, counts in buckets.
  [`examples/sieve.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/sieve.hgo) is
  eighty times faster on a mutable vector than with a `Data.Map`, and
  [`examples/frequencies.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/frequencies.hgo)
  twice as fast on a hash table (see [Performance](16-performance.md)).
- **In IO:** `Data.IORef`, `Data.Vector.Mutable` (`IOVector a`) and `Data.HashTable`
  (`IOHashTable k v`).
- **In ST, pure from outside.** An `ST s a` is a computation on structures of its own, of
  state `s`: `STRef s a`, `STVector s a`, `HashTable s k v`. `runST` runs it and gives its result,
  and is pure because nothing made inside it is used outside. The type checker gives each
  `runST` a state of its own, a rigid `s` that may appear neither in its result
  (`runST (newSTRef 0)` is rejected: the reference would outlive the computation) nor in the
  types of the variables it uses from outside (a structure of one `runST` cannot be used by
  another). The same arguments give the same result. Haskell writes `runST`'s type as
  `(forall s. ST s a) -> a`; Hago has no such types, and checks `runST` with a rule of its own,
  as GHC once did, so it must be applied to its argument (`runST (do ...)`, `runST $ do ...`)
  rather than passed around.
- **The same functions in both.** A vector is an `MVector s a` and a table a `HashTable s k v`,
  as in Haskell's vector (`IOVector = MVector RealWorld`), and their operations run in any
  `PrimMonad s m`: IO, whose state is `RealWorld`, `ST s`, and `StateT`, `ReaderT`, `ExceptT`
  and `WriterT` over either, with its state, so that no `lift` is needed
  ([`examples/mutable-transformers.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/mutable-transformers.hgo)).
  A function written once runs in all of them (`histogram` in
  [`examples/mutable.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/mutable.hgo)).
  References have a type each, as in Haskell, because an `IORef` is atomic and an `STRef` does
  not need to be. At run time an ST action is an IO action (newtypes are free), which `runST`
  runs.
- **An index out of range ends the program,** with `error: index out of range: 10, in a vector of
  length 10`, as in Go. Pure code has no partial functions, but here the index comes from the
  algorithm: one out of bounds is a bug in it, which no result could repair, and a `Maybe` at
  every read in a loop would only be matched to stop. A division by zero ends the program for
  the same reason. `readMaybe` is for an index that comes from outside. There is no `new` with
  elements still undefined: `replicate` and `generate` give each one its value.
- **The keys of a hash table are the types Go compares by value:** `Int`, `Char`, `String`,
  `Bool`, `()`, `Symbol`, and tuples of keys, the instances of the class `Key`, which only
  `Data.HashTable` can give, and the types that wrap a key: a module may write `instance Key
  UserId` for its `newtype UserId = UserId Int`, or `instance Key a => Key (Wrap a)` for its `data
  Wrap a = Wrap a`, since a newtype, and a `data` of one constructor with one field that is not
  `Lazy`, is erased and compared as what it wraps (one that contains itself is not erased, and
  is refused).
  A Go map compares keys with `==`, which for a list or a tree, kept
  as a pointer, is identity, and so it is for an `Integer`; a `Double` can be NaN, which is not
  equal to itself. Other keys go in a `Data.Map`. Generated generic functions take their types
  as `any`, and a Go map needs `comparable`, so the table keeps its map as an `any`: its
  operations are only called from code specialised to a key type, which `Key k` ensures.
- **Symbols.** `Data.Symbol`'s `intern` gives the one `Symbol` of a string, a pointer (Go's
  `unique`), so `==` and the hash of a key take the same time however long the string is. The
  order (`compare`, `sort`, a `Data.Map`'s) is the strings', since the pointers' would change
  from run to run, so it compares characters; a hash table is where symbols pay. And they pay
  for names used many times: Go hashes strings fast, and a lookup by a symbol takes 22 ns where
  one by its string takes 27 to 30, while `intern` takes 35 to 45
  ([`examples/symbols.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/symbols.hgo)).
- **Results remembered while they are in use.** `memoWeak f` (`Data.Memo`) gives `f`
  remembering each result for as long as something holds it, and no longer: asked again, it gives
  the same one, and once nothing holds it the garbage collector frees it, and it is computed
  again if it is asked for. It is for big things that parts of a program ask for by name and
  should share (a parsed file, an image). It gives a `Shared a`, read with `getShared`, and what
  keeps a result is its `Shared`: Go's weak pointers point at an allocation, and many Hago
  values have none of their own (an `Int`, a small record, a `Maybe` are copied, an empty list is
  `nil`, and adding a field to a type can change how it is kept), so a table that watched the
  value itself would forget some results at once, or never, without saying so. It is not the
  table that makes a recursive function fast, whose results nothing holds
  ([`examples/memo-weak.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/memo-weak.hgo)).
- **Threads.** An `IORef` is an atomic pointer to its value, and `modifyIORef'` and
  `atomicModifyIORef'` try again when another thread wrote in between, so no change is lost. A
  vector or table made in IO, in a program that has threads, has a lock that each operation
  takes, so no thread sees half of a value another is writing, and a Go map is never written by
  two at once: each operation is atomic (`insertWith` and `alter` too), a sequence of them is
  not. A program without threads, and anything made in ST, has no lock; nor has a vector or
  table that no other thread can reach: one that the action that made it only gives to the
  operations of its module, in its own statements, the folds that run there and the functions it
  calls that do the same (the compiler checks it, across functions;
  [`examples/concurrent-escapes.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/concurrent-escapes.hgo)
  has the ways one escapes, under the race detector).
- **Each operation is a call to Go.** `read` and `write` are small functions of the library,
  copied into the code that calls them, and an action run as soon as it is made is not made (see
  [Loops and the stack](06-laziness-loops-and-the-stack.md#loops-and-the-stack)), so a loop over
  a vector, in ST or in IO, is a Go loop. A read or a write run at once is written out where it
  is, the index checked and the vector indexed in one test, with the runtime's function only for
  the lock and the error: the sieve up to ten million takes 0.03 s, as Go's loop does.
