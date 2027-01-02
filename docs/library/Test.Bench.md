# Test.Bench

How long a function takes, and how much memory it asks for. hago bench
measures each Benchmark that a module whose name ends in Bench exports:

  module WordsBench (counting, reading) where

  import Test.Bench
  import Words (count)

  counting, reading :: Benchmark
  counting = bench count (unwords (replicate 1000 "the cat sat"))
  reading = benchIO (readFile "words.txt")

says, a line for each, the time of one run, how much it changed from one
round of runs to another, and what it asked memory for:

  counting    61.2 µs  ±1%    24.1 KB in 312 allocations
  reading     8.45 µs  ±2%    1.2 KB in 7 allocations

Memory asked for at each step of a loop is most often what makes it slow,
and less of it is less for the garbage collector to do later.

Its source is [`lib/Test/Bench.hgo`](../../lib/Test/Bench.hgo).

```haskell
foreign import go type "rt_Benchmark" Benchmark
```

Something to measure.

```haskell
bench :: (a -> b) -> a -> Benchmark
```

A function given an argument, which is computed before, and is not
measured. Of what it gives, a list is gone through to its end, also one in
a record, a tuple or a Maybe. One of two arguments is given the first, as in
bench (Map.lookup 7) m, or both, as in bench (uncurry add) (1, 2).

```haskell
benchIO :: IO a -> Benchmark
```

An action, run each time.

```haskell
data Measured
  = Measured { nanoseconds :: Double, spread :: Double, bytes :: Int, allocations :: Int }

instance Eq Measured
instance Show Measured
```

What one run took: its time in nanoseconds, how far from it the middle
half of the rounds goes, as a part of it (0.02 is ±2%), and the bytes of
memory it asked for, in how many allocations.

```haskell
measure :: Benchmark -> IO Measured
```

Measures it, in a second or so; more, if one run takes more than half of
one.
