# Lists, iterators and vectors

Hago has three kinds of sequence, each for its own job:

| | `[a]` | `Iter a` (`Data.Iter`) | `Vector a` (`Data.Vector`) |
|---|---|---|---|
| What it is | cells with a lazy tail | Go's `iter.Seq` | a Go slice |
| Patterns (`x : xs`) and recursion | yes | no | no |
| Adding in front, sharing the rest | O(1) | no | copies |
| Consumed twice | computed once, shared | computed twice | stored |
| Infinite | yes | yes | no |
| A pipeline over millions of values | one allocation per cell, none when folded where it is made | no allocation per value | stores them all |
| Reaching the n-th element | O(n) | O(n) | O(1) |

- **A list is a data structure:** for recursion and patterns, for building a result one element
  at a time, and for values that share parts (a zipper, a stack). Its tail is lazy, so it can be
  infinite, and what has been computed of it is kept for whoever reads it next.
- **An `Iter` is a computation:** a pipeline of `map`, `filter` and `takeWhile` over something
  big or endless, consumed once. It cannot be taken apart with a pattern, because it has no
  "rest" to give: a `uncons` would have to run it again from the start, or keep what it computed,
  which is what a list is.
- **A `Vector` is data already computed,** reached by position, and the type Go functions give
  and take for slices: `foreign import go "strings.Split" split :: String -> String -> Vector
  String`.

**A list made only to be folded is never made.** When `sum`, `length`, `foldl`, `maximum`,
`any`, `all`, `elem`, `find`, `and`, `or`, `mapM_`, `forM_` or `traverse_` is given a list built
right there from ranges, `map`, `filter`, `take`, `takeWhile`, `repeat`, `iterate`, `replicate`,
`++`, `concatMap`, `if`, `let` and literals, or a comprehension of them, the compiler generates
the Go loops that visit its elements, nested for a comprehension, and no cell is allocated:
`length [(a, b, c) | c <- [1 .. 400], b <- [1 .. c], a <- [1 .. b], a * a + b * b == c * c]` is
three `for` loops. What is computed is what the list would hold, in the same order: every
element (a cell's head is strict, so `length (map f xs)` still computes each `f x`), and no more
than the fold asks for (`take 5 (iterate f x)` calls `f` four times, `any p [1 ..]` stops).
`zip` and `zipWith` are loops too: one list is visited by its loops and the other a step at a
time, the first one's cell reached before the second's, as `zip` does. So is `mapM_` in a monad
that passes a state, as `StateT s IO` does: the state is a variable of the loop. `drop`,
`dropWhile`, `zip3`, `zipWith3`, and a `foldr` whose step drops its rest (it ends the list
there) make lists the same way. A `foldr` whose step needs the rest to compute its own value
(`foldr (+) 0 xs`, `foldr max 0 xs`, ``foldr (\x acc -> f x `div` acc) 1 xs``) is recursion, not
a loop. When the step forces the rest outside lambdas, and in every branch of an `if` or a
`case` if it forces it in one (`if x > 0 then x + rest else rest - 1`), what it computes before
the rest is computed on the way forward, with the elements, and kept with each one (what cannot
fail is left for later), and the rest of the step is taken from the last element back:
everything in the recursion's order, so ten million elements need neither the Go stack nor a
suspension each. The elements are kept in blocks that are never copied, and not at all when they
are a range: it is visited from its end. A list in a variable, or given to a function, is a list
as before
([`examples/fusion.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/fusion.hgo)).
`foldl` written with `foldr` (`foldr (\x k acc -> k (acc + x)) id xs 0`) is `foldl`, a loop,
instead of a closure per element called nested. A definition without its arguments (`total =
foldr step 0`, `squaresOf = sum . map sq`) is given them, so it fuses as the one with them does.

A function given to a Go function, as `map`, `filter` and `foldl` give theirs, is generated as a
Go function of all its arguments, so a pipeline over an `Iter` runs like the Go loop it stands
for (see [Performance](16-performance.md)).

`Iter` is a `Monad`, an `Alternative` and a `Monoid`, as lists are, so `do` over iterators is a
comprehension that builds no list:

```haskell
triples :: Int -> Iter (Int, Int, Int)
triples n = do
  c <- Iter.range 1 n
  b <- Iter.range 1 c
  a <- Iter.range 1 b
  guard (a * a + b * b == c * c)
  pure (a, b, c)
```

It is a value that can be passed around and consumed later. A `do` made of `Data.Iter`'s
functions, as this one, compiles to one Go function with the three loops, which gives each
triple to whoever consumes it and allocates nothing per value; a fold (`length`, `sum`,
`foldl`, `find`, `any`, `all`, `elem`) or a `mapM_` of an `Iter` made where it is consumed is
the loops themselves.
Comprehensions and ranges
(`[x | x <- xs]`, `[1 ..]`) are always lists: making them `Iter`s when the type asks for one
would make their type a choice that most uses (`length`, `sum`, `mapM_`) leave open.
