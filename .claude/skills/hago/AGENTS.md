# Hago, for who writes a program in it

Hago looks like Haskell, is strict as Go is, and compiles to Go. This page is what an agent needs to write
a program that compiles at the first try. `hago api` says the rest; programs that work are in [`examples`](examples).

To work on the compiler itself, read [README.md](README.md) and `progress.md`, and run `./check.sh`.

## The commands

```sh
hago verify -o program           # after each change: lays out, checks, tests and builds what is in this directory
hago api Text.Parser Data.Map.alter   # what a module exports, a line for each name, or all that is said of a name
hago run Main.hgo ARGS           # compiles and runs
```

`verify` says the errors of every file at once, up to twelve, each with its place, what is wrong, and often what to
write instead: believe its hint. Write the whole program and its tests, and then run it. Its parts are commands too:
`hago fmt FILE...`, `hago check FILE`, `hago test` and `hago build FILE -o OUT`. To make something faster, `hago bench` says the time and
the memory of each `Benchmark` (`sorting = bench sort xs`, of `Test.Bench`) that a `...Bench.hgo` exports.

## What is not as in Haskell

- **A `String` is not a list.** Use `Data.String` (`import qualified Data.String as S`), which has the names of
  `Data.List` and `Data.Text` for it: `uncons`, `null`, `length`, `elem`, `isPrefixOf`, `isSuffixOf`, `isInfixOf`,
  `stripPrefix`, `stripSuffix`, `strip`, `stripStart`, `stripEnd`, `reverse`, `concat`, `intercalate`, `replicate`,
  `replace`, `splitOn`, `breakOn`, `span`, `break`, `takeWhile`, `dropWhile`, `takeWhileEnd`, `dropWhileEnd`, `take`,
  `drop`, `takeEnd`, `dropEnd`, `justifyLeft`, `justifyRight`, `count`, `map`, `filter`, `any`, `all`, `toLower`,
  `toUpper`, and `pack` and `unpack`, which go to `[Char]` and back. `++`, `<>`, `words`, `lines`, `unwords` and `unlines` work on it, and
  a text between quotes is a `String` too: ``S.elem c "aeiou"``.
- **What may fail on the disk is an `Either IOError`:** `readFile`, `writeFile` and `appendFile`, and in
  `System.Directory` `listDirectory`, `createDirectoryIfMissing`, `removeFile` and the others that change or read it;
  `doesFileExist` is a `Bool`. A file that is not there is a `Left`, which `show` writes. A line of a `do` that gives an
  `Either` and leaves it there does not compile, nor does `mapM_` with such an action: look at it, or write `_ <- writeFile f s`.
- **What may not be there is a `Maybe`:** `head`, `last`, `(!!)`, `lookup`, `maximum`, `minimum`, `foldr1`,
  `read` and `digitToInt`. `readMaybe` is in `Text.Read`.
- **An argument is computed before the call.** `fromMaybe (error "none") x` fails always: write `x ?? error "none"`.
  `if`, `case`, `&&`, `||`, `??`, guards and the tail of a list wait, and so does what has the type `Lazy a`.
- **A field is read with a dot,** `point.x`, and is not a function: `map (.x) points`. Several records may have
  a field of the same name. `point {x = 1}` changes it, and `Point {x, y}` is `Point {x = x, y = y}`, also in
  a pattern. To read a field or change it there is nothing to import.
- **A `case` covers every constructor,** or it does not compile.
- **A name is the nearest thing that has it:** what the module defines, then what an import lists, then what the program's
  own modules give, then the library, then the Prelude. A type of yours may have a constructor `Sum`, with nothing to hide.
- **The library's names and types are those of `base`, `containers`, `mtl`, `parsec`, `directory`, `filepath` and
  `bytestring`,** with no package to
  install, so there is no need to read its pages for them. As there, `sortOn`, `nub`, `partition` and `intercalate`
  are in `Data.List`, `isJust`, `mapMaybe` and `catMaybes` in `Data.Maybe`, `isDigit`, `ord` and `toUpper` in
  `Data.Char`. An error for a name that is missing says the import. What is different:
  - `Prelude`: `fromMaybe`, `find`, `forM_`, `for_`, `when`, `unless`, `forever`, `foldl'`, `(|>)` (`x |> f` is
    `f x`) and `(??)` (`Map.lookup k m ?? 0`) are there too. `note` of `Data.Either` makes a `Maybe` an `Either`.
  - `Data.Map`, `Data.Set`, `Data.IntMap`: all but what may fail: no `(!)`, `findMin`, `deleteFindMin` or `elemAt`, but `(!?)`,
    `lookupMin`, `minView` and `lookupIndex`.
  - `Text.Parser` is Parsec's, for a `Parser a` with no state of one's own: `parse p input` is an `Either ParseError a`, which
    `showError` writes. `takeWhileP` and `takeWhile1P` are fast. There is no `Text.Parsec.Expr`: use `chainl1` and `chainr1`.
  - `Control.Exception`: `try` gives an `Either String a`; `evaluate`, `finally`, `onException`, `bracket` and `bracket_`. There is
    no `catch`, `throwIO` or type of exceptions.
  - `Control.Concurrent`: `forkIO` gives nothing back; what can be stopped is in `Control.Concurrent.Async`, as in `async`'s.
  - Others that Haskell does not have so: `Data.Json` (`deriving (ToJson, FromJson)`, `encode`, `decode`), `Network.HTTP.Server`,
    `Network.HTTP.Call`, `Data.Time`, `Text.Regex`, `System.Process`. Ask `hago api` for these.
- `Int` has 64 bits; `Integer` has no limit. An instance of `Num` defines `fromInteger`, which takes an
  `Int`, as a literal is one. `showFFloat` is in `Numeric`. `round` takes a half to the even one, as in Haskell; away from zero is
  `floor (abs x + 0.5)`, with the sign.
- **It runs as fast as the same algorithm in TypeScript,** two or three times slower than in Go: a shop of a thousand
  lines answers 140,000 commands in a second. `Data.Map` and `Data.Set` take a logarithm, `Data.String` slices without
  copying, and `unlines`, `concat`, `foldl` and `mapAccumL` take one pass. A list is linked: `xs ++ [x]`, `length xs` and
  `xs !! n` walk it, and `Data.Sequence` or a `Data.Map` keeps many in order.
- **What comes from Go is the fast way, where it fits:**
  - JSON: `Data.Json` (`decode`, `encode`, `deriving (FromJson, ToJson)`) is Go's `encoding/json`, seven times as fast as a
    parser of one's own.
  - An array read by its index: `Data.Vector` (`generate`, `!?`); one changed in place, an `STVector` in `runST` or an
    `IOVector` (`Data.Vector.Mutable`: `replicate`, `read`, `write`, `modify`, `freeze`). The primes up to ten million take
    0.03 s so, as in Go, and 2.3 s in a `Data.Map`.
  - Counting, or a table that only IO or ST changes: `Data.HashTable` (`new`, `insertWith`, `lookup`, `toList`), a Go map,
    for keys `Int`, `Char`, `String`, `Bool` and tuples of them.
  - A long loop that keeps nothing: `Data.Iter` (`range 1 n`, `map`, `filter`, `foldl`, `sum`) makes no list.
  - `Data.Map` and `Data.Set` are for what stays sorted, or is a value from one step to the next, as the state of a program.
    With thousands of keys and no order needed, `Data.HashMap.Strict` looks up two to five times as fast.
- `\case`, `\cases`, or-patterns (`Sat; Sun -> True`), tuple sections, `forall` and existentials, with the syntax of GADTs,
  are on, with no pragma. There are no GADTs that refine types, no type families, no Template Haskell, no `Data.Text`:
  `String` is as compact.
- `div`, `mod` and `(/)` by zero: an integer's fails the program (`divMaybe` gives a `Maybe`), and a `Double`'s is
  infinity.
- A failure is a value where it can be, an `Either`. `error` is for what cannot happen; `try`, in
  `Control.Exception`, takes it back.

## A program

It reads sums from its input, a line each, and keeps names for their results. What can go wrong is in the
types, and `main` is the only part that does anything:

```haskell
module Main where

import Calc
import qualified Data.Map as Map

main :: IO ()
main = interact (\input -> unlines (run Map.empty (lines input)))
```

```haskell
module Calc where

import Data.Char (isAlpha, isDigit)
import Data.Either (note)
import qualified Data.Map as Map
import Data.Map (Map)
import Text.Parser

data Expr
  = Num Int
  | Var String
  | Op Char Expr Expr
  deriving (Eq, Show)

data Line = Let String Expr | Print Expr
  deriving (Eq, Show)

data Problem = Unknown String | DividedByZero | Unreadable String
  deriving (Eq, Show)

-- A parser that has taken something does not let <|> try the next: try goes back.
line :: Parser Line
line = spaces *> (try (Let <$> name <* symbol '=') <*> expr <|> Print <$> expr) <* eof

expr, term, factor :: Parser Expr
expr = chainl1 term (Op <$> (symbol '+' <|> symbol '-'))
term = chainl1 factor (Op <$> (symbol '*' <|> symbol '/'))
factor = Num <$> number <|> Var <$> name <|> symbol '(' *> expr <* symbol ')'

number :: Parser Int
number = do
  digits <- takeWhile1P (Just "a number") isDigit <* spaces
  maybe empty pure (read digits)

name :: Parser String
name = takeWhile1P (Just "a name") isAlpha <* spaces

symbol :: Char -> Parser Char
symbol c = char c <* spaces

eval :: Map String Int -> Expr -> Either Problem Int
eval names = \case
  Num n -> Right n
  Var v -> note (Unknown v) (Map.lookup v names)
  Op o a b -> do
    x <- eval names a
    y <- eval names b
    case o of
      '+' -> Right (x + y)
      '-' -> Right (x - y)
      '*' -> Right (x * y)
      _ | y == 0 -> Left DividedByZero
        | otherwise -> Right (div x y)

-- What each line says, with the names that those before it left.
run :: Map String Int -> [String] -> [String]
run _ [] = []
run names (l : rest) = case parse line l of
  Left e -> say (Unreadable (showError e)) : run names rest
  Right (Print e) -> either say show (eval names e) : run names rest
  Right (Let v e) -> case eval names e of
    Left why -> say why : run names rest
    Right n -> (v ++ " = " ++ show n) : run (Map.insert v n names) rest

say :: Problem -> String
say = \case
  Unknown v -> "there is no " ++ v
  DividedByZero -> "divided by zero"
  Unreadable why -> why
```

## The test

A test is a `Property`, or a function to one, which is tried with a hundred random values. Each one that the
module exports is run, so the module has a list of what it exports, without its helpers. A test cannot import `Main`, so what is tested is in a module of its own.
`Test.QuickCheck` is Haskell's, with `Positive`, `NonNegative`, `NonZero` and `NonEmptyList`, and without labels or coverage.
Where what may go wrong is the order of things (threads, a protocol, the states of a purchase), `always` of `Test.Model` tries
every one.

```haskell
module CalcTest (calculates, saysWhatIsWrong, addsAsInt) where

import Calc
import qualified Data.Map as Map
import Test.QuickCheck

calculates :: Property
calculates = run Map.empty ["n = 2 * (3 + 4)", "n / 5", "n - 4 - 3"] === ["n = 14", "2", "7"]

saysWhatIsWrong :: Property
saysWhatIsWrong = run Map.empty ["x", "1 / 0"] === ["there is no x", "divided by zero"]

addsAsInt :: Int -> Int -> Property
addsAsInt a b = eval Map.empty (Op '+' (Num a) (Num b)) === Right (a + b)
```
