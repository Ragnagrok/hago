# The idea

Hago is a prototype compiler for a language that looks like Haskell but evaluates like Go:
strict by default, compiled to plain Go source, and able to call Go functions directly. It began
with Haskell 98 and went on to what came after it, the 2010 Report, GHC2021 and GHC2024, taking
what belongs in a strict language and [saying why](../compare.md) where it does not. The compiler
is written in Haskell.

```haskell
fibs :: [Int]
fibs = 0 : 1 : zipWith (+) fibs (drop 1 fibs)

foreign import go "strings.ToUpper" toUpper :: String -> String

main :: IO ()
main = do
  print (take 5 (repeat 1))      -- [1,1,1,1,1]
  print (take 10 fibs)           -- [0,1,1,2,3,5,8,13,21,34]
  putStrLn (toUpper "hello")     -- HELLO
```

Haskell is slow and hard to mix with other languages mostly because of laziness, not because of
its syntax. Hago keeps the syntax and drops the default: every expression is evaluated when it
is bound, like in Go. Laziness only exists where a type asks for it, as
[Laziness, loops and the stack](06-laziness-loops-and-the-stack.md) shows.

## Design principles

Hago is for people who know Haskell and for people who are starting with functional
programming, and it takes Go's ecosystem for its practicality. Each difference from Haskell has
a cost: code is ported by hand or by a model, what people know comes from Haskell's books and
answers, and a surprise is a surprise. So every choice goes through the same three questions:

1. **Does the difference fix a real problem?** A kind of bug, the speed, how well it fits Go,
   or what a beginner has to learn. If not, Hago does what Haskell does: `0xFF`, `'\SOH'`, a
   type with no constructors and a gap in a string are there because nothing better exists.
2. **Does the compiler say so?** A difference is refused when the program is compiled, with a
   message that says what to do ("a String is not a list: unpack turns it into a [Char]"),
   never a program that compiles and does something else. That is why `head` returns a `Maybe`
   (a crash becomes a type error), why a match must cover every value, and why a
   `{-# LANGUAGE #-}` pragma that names an extension Hago does not have is refused rather than
   ignored.
3. **Is porting still mechanical?** A change in one place, which the compiler leads you to.

An error is written for whoever reads it, as Elm's are. Its first line is the place and what is
wrong, `file:line:column: in f: ...`, as Go's tools and editors expect; then the line it is in,
marked; then, after a blank line, what helps: which argument of which function, with its type
(also for a missing instance, found once the argument is checked: `map (+ 1) 5`), the whole
types when they differ deep inside, the name meant when one is misspelt, the module of the
library that has one that is not imported, and a hint for the
mixes that are common, the differences from Haskell first. On a terminal the place, the marks
and the hints are in colour, unless `NO_COLOR` is set:

```
total.hgo:2:20: in total: type mismatch: expected Int, got Maybe Int
  |
2 | total xs = head xs + 1
  |                    ^

Hint: a Maybe Int is not an Int: in Hago head, last, (!!), lookup, read, maximum and
digitToInt give a Maybe, which is Nothing when there is no value. Match it with case, or
give a default with fromMaybe.
```

A check says all of it at once: an error in each definition, and in each clause and alternative of a
`case`, in the order of the source, up to twelve. What only follows from another error is not said:
a function whose signature is wrong makes no errors where it is used. So whoever mends them, a person
or an agent, does it in one go.

A hole, `_` or a name that starts with `_` and is not defined, written where an expression
goes, is an error that says what type goes there, what is in scope, and what fits: a local
variable or a definition of the module or the Prelude with that type, as general as it.
Every hole of the module is reported, each on its own, in the order of the source:

```
average.hgo:2:38: in average: hole: _ :: Double
  |
2 | average xs = fromIntegral (sum xs) / _
  |                                      ^

In scope here:

    xs :: [Int]

What fits:

    pi
```

Where today's Haskell has improved on the Report, Hago follows today's Haskell (GHC2021 and
GHC2024): `1_000_000`, `0b1010`, `0x1.8p3` (12, a floating-point number in hexadecimal with an
exponent of 2, which says exactly which `Double` it is), `read @Int`, strings over several
lines in `"""`, a `case` with no alternatives, and `f !x = ...`, which GHC reads as a bang
pattern and the Report as a definition of `!`. Hago is strict, so a bang pattern changes
nothing, and it is accepted so that code written for GHC compiles.

## Where the syntax parts from the Haskell 2010 Report

The parser follows chapter 10 of the Report (the context-free grammar and the layout algorithm
L); `examples/syntax-*.hgo` hold the tricky cases. Where it differs:

- **The layout rule's parse-error(t) is approximated** by the tokens that cannot continue an
  implicit block: a closing bracket or a comma of an enclosing bracket, an `in` whose `let` is
  outside the block (`let y = let x = 1 in x + 1`), a `then` or `else` whose `if` is outside it
  (`if c then case x of ... else e`), and a `where` after `do` or in the block's column. A block
  that some other token could only close by a parse error needs explicit braces or a new line.
- **`f.g` is not composition:** `.` with no spaces is a record field (`p.name`), so composition
  is written `f . g`.
- **A string literal is a `String`, or a `[Char]` where a list is expected,** in an expression
  (``c `elem` "aeiou"``, `"0." ++ digits`) and in a pattern. It is those two and nothing else: there
  is no `IsString`, whose literals are ambiguous in `length "abc"`. What is expected is what is
  known by then, from a signature, the other arguments or the result; when nothing says, it is a
  `String`. A variable of type `String` is never a list: `unpack` is written.
- **No `n+k` patterns, no `(x <+> y) = e` pattern binding of an operator,** as in Haskell 2010.
- **A `!` after a space and touching what follows is a bang pattern,** as in GHC 9 (proposal
  229), not the definition of an operator `!` the Report reads in `f !x = e`; `a ! b` and `a!b`
  are the operator, and so is `v !i` in an expression.
- **A minus after an operator of precedence 6 or more is negation:** `a - - b` is `a - (-b)` and
  `a * - b` is `a * (-b)`, which the Report refuses; everything the Report accepts means the same.
