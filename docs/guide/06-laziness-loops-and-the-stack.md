# Laziness, loops and the stack

Every expression is evaluated when it is bound, like in Go. Laziness only exists where a type
asks for it:

- **Lazy fields.** In `data [a] = [] | a : Lazy [a]`, the tail is lazy. When you build a list,
  the compiler suspends whatever goes into that field, so `repeat x = x : repeat x` works, and
  reading the field forces it. Your own types can have `Lazy` fields too.
- **Lazy parameters.** `(&&) :: Bool -> Lazy Bool -> Bool` makes `&&` short-circuit as a plain
  library function. The caller writes `a && b` as usual, and the compiler suspends `b` because
  of the type.
- **Type-directed insertion.** You never write delay or force yourself. If an expression is
  checked against `Lazy t`, the compiler suspends it. If a variable of type `Lazy t` is used
  where a `t` is expected, the compiler forces it. A strict function passed where one with
  `Lazy` parameters is expected (`foldr insert Leaf xs`) is wrapped automatically. The other
  way round too: a type variable never stands for `Lazy t`, so a function with `Lazy`
  parameters passed where a plain function is expected (`liftA2 (:)`, `map (False &&)`) takes
  plain arguments there. `f $ x` is `f x`, so `x` stays lazy when `f` asks for it.

Suspensions are memoised thunks, evaluated at most once. A program that runs on one goroutine
gets thunks that take no lock. One that starts goroutines (see [Concurrency](14-concurrency.md))
gets thunks that any goroutine can force: the first computes the value holding the thunk's
lock, and once it is computed, forcing it is one atomic load. The lazy list benchmark of
[Performance](16-performance.md) runs 2% slower with them.

Top-level values are computed when the program starts, in order. Values whose computations need
each other (`x = y + 1`, `y = x + 1`) cannot be, and are rejected. Values that are functions can
refer to each other, as parsers built from combinators do: each starts as a function that
computes the value on its first call. Values that may need each other only through a branch or a
function (`memo = map fib [0 ..]`, with `fib` reading `memo` for smaller numbers, as in
[`examples/memo.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/memo.hgo)) are
computed as they are first needed, still when the program starts; if the program does take the
cycle, it fails there with `a value is defined in terms of itself`.

Local bindings, in a `let` or a `where`, are computed where they are needed: one that only some
branches use (of an `if`, a `case` or guards) is computed in those branches, and one that nothing
uses is not computed at all. So `safeDiv a b | b == 0 = Nothing | otherwise = Just q where
q = a `div` b` does not divide by zero, as it would if `q` were computed before the guards. The
code is pure, so computing a binding on fewer paths can only avoid failures, never change a
result. What a guard, a condition or a scrutinee uses is computed before it, and what only a
later guard uses, after the guards before it fail (unless an earlier guard needs some of the
same bindings, which would then be computed twice).

## `Lazy` is a real type

Laziness only reaches where the types carry it. For example, `foldr` takes `a -> Lazy b -> b` so
it can stop early, and `++` and `<>` suspend their second argument. Since a type variable never
stands for `Lazy t`, a polymorphic function passed to `foldr` is strict in the accumulator:
`foldr const 0 [1 ..]` never ends, and `foldr (\x _ -> x) 0 [1 ..]` is `1`, because a lambda
takes the type it is checked against.

## Loops and the stack

A strict language cannot rely on laziness to keep monadic recursion flat, and Go has no tail
calls. Hago handles this in three ways, following PureScript and Scala's Cats:

- **IO is trampolined.** Running an action yields its result or the next action, and the runtime
  loops over them. A `do` block that ends in another action, `>>=` and `*>` therefore use no
  stack: `loop n = do { ...; loop (n + 1) }` runs forever, and `mapM_` over a million elements
  runs in constant memory, in IO and in transformers over IO such as `StateT s IO`. An action
  that is run as soon as it is made (a statement of a `do` block, or what a function returns
  when the action of its call is run) is not made at all: a function that returns an action also
  has a Go function that does what the action would, and its call to itself at the end is a
  `for` loop, through `when` or `if` too. Functions that end calling each other are one `for`
  loop over which of them is running, and `main` runs its body instead of making its action, so
  `main = loop 0` is that loop. A call at the end to an action passed as an argument still goes
  through the trampoline, and stays flat
  ([`examples/io-loops.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/io-loops.hgo)).
- **So is `Identity`,** the library's pure monad, and with it every transformer over it: the
  library's `State s` is `StateT s Identity`, as are `Reader` and `Except`. Ten million steps of
  `loop n = do { modify (+ n); loop (n - 1) }` run in 10 MB, and a million run faster than in a
  hand-written `s -> (a, s)` monad, which grows the Go stack by a frame per step and dies near
  ten million, at Go's 1 GB limit.
- **`MonadRec` and `tailRecM`** run loops in constant stack in a monad of your own. `IO`,
  `Maybe`, `Either e` and the library's transformers have instances, you can write one (see
  [`examples/monads.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/monads.hgo)), and
  `forever` is built on it.

**Recursion that is not a tail call uses Go's stack,** which ends at 1 GB: ten million calls
deep is fine for a small function, a hundred million is not, and `try` does not catch it. (Lists
made from one another and not read yet, as `map`s that a loop leaves nested, are no such
recursion: they are computed in a loop, as
[`examples/nested-lists.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/nested-lists.hgo)
shows; nor are the empty lists in a row of a `concatMap` or a comprehension, which are gone past
in one ([`examples/empty-lists.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/empty-lists.hgo)).
In a browser the stack is much smaller: some tens of thousands of calls.) So do
continuations, and `mapM` in `Maybe` or `Either` over millions of elements. And **a monad you
write as a function, like `newtype State s a = State (s -> (a, s))`, uses a Go stack frame per
`>>=`,** because Go has no tail calls. Write long loops in it with `tailRecM`, or build it on
the library's transformers, whose loops are flat.
