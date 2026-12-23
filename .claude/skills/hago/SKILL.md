---
name: hago
description: Write, change or test a program in Hago (.hgo files, hago verify). The steps that take the fewest turns, a project of several modules and its tests to copy from, and the mistakes that cost agents a turn.
---

# Writing Hago in few turns

Each turn reads again all that came before it, so what a program costs is mostly its number of turns. A program in Go is
written in three: read, write and test, report. These steps keep Hago there. What Hago is, and how it differs from Haskell,
is in AGENTS.md, at the root of the Hago repository: read it in the first turn, with the rest.

1. **Read everything in one command:** the task, the spec, AGENTS.md and every file of the program and of its tests. With the
   project below, that is all: do not read `examples/` or ask `hago api` for what these say.
2. **Write every file in one command:** each new module with `cat > File.hgo <<'EOF'`, each change to an old one in a single
   `python3` script of replacements, and `hago verify -o NAME` at the end. Write the tests in the same command.
3. **Mend in one command** all that `verify` says: it gives the errors of every file at once, with a hint. Believe the hint.
4. **Try it once by hand,** with a script of commands through the program, and report.

The tests are the check. A property with random arguments is how to try many inputs: there is no need for a model of the program
in another language, nor to measure its speed when the task does not ask for it. Hago runs as fast as TypeScript.

## A project to copy from

Four modules that read commands and answer them, with what such a program needs: commands read into a type, a state that each
line changes, problems as values, records, `Data.Map`, a `procedure`, and tests by example and with random values. They are also
in `project/`, where `hago verify -o loans` passes: there is no need to read them again.

### Main.hgo

```haskell
module Main where

import Loans (run)

main :: IO ()
main = interact run
```

### Command.hgo

```haskell
-- A line of the input, read into a command, or why it cannot be.
module Command (Command (..), readCommand) where

import qualified Data.String as S
import Text.Read (readMaybe)

data Command
  = AddBook Int String
  | Lend Int String
  | Return Int
  | List
  deriving (Eq, Show)

-- Nothing for a line that is not a command; blank lines are left out before.
readCommand :: String -> Maybe Command
readCommand line = case words line of
  ["book", n, title] -> AddBook <$> number n <*> Just title
  ["lend", n, person] -> Lend <$> number n <*> Just person
  ["return", n] -> Return <$> number n
  ["list"] -> Just List
  _ -> Nothing

-- A positive number of at most six digits.
number :: String -> Maybe Int
number s
  | S.length s <= 6, S.all (`elem` "0123456789") s = readMaybe s >>= \n -> if n > 0 then Just n else Nothing
  | otherwise = Nothing
```

### Loans.hgo

```haskell
-- The books, who has each, and what each command answers.
module Loans (Library, Book (..), Problem (..), empty, perform, run, say) where

import Command
import qualified Data.Map as Map
import Data.Map (Map)
import qualified Data.String as S

data Book = Book {title :: String, lentTo :: Maybe String}
  deriving (Eq, Show)

data Library = Library {books :: Map Int Book}
  deriving (Eq, Show)

-- What can go wrong is a value, which say writes.
data Problem = BadCommand | NoBook Int | Exists Int | Lent Int | NotLent Int
  deriving (Eq, Show)

empty :: Library
empty = Library {books = Map.empty}

-- All the input at once: each line answers with the library that those before it left.
-- A procedure changes its vars step by step, and is a pure function all the same.
run :: String -> String
run input = procedure
  var library = empty
  var answers = []
  for line in lines input do
    if S.null (S.strip line) then continue
    let (after, said) = step library line
    library := after
    answers := reverse said ++ answers
  unlines (reverse answers)

-- A line that fails leaves the library as it was.
step :: Library -> String -> (Library, [String])
step library line = case maybe (Left BadCommand) (perform library) (readCommand line) of
  Left problem -> (library, ["error: " ++ say problem])
  Right done -> done

perform :: Library -> Command -> Either Problem (Library, [String])
perform library = \case
  AddBook n title
    | Map.member n library.books -> Left (Exists n)
    | otherwise -> Right (library {books = Map.insert n (Book {title, lentTo = Nothing}) library.books}, [])
  Lend n person -> do
    book <- find n
    case book.lentTo of
      Just _ -> Left (Lent n)
      Nothing -> Right (put n book {lentTo = Just person}, [])
  Return n -> do
    book <- find n
    case book.lentTo of
      Nothing -> Left (NotLent n)
      Just _ -> Right (put n book {lentTo = Nothing}, [])
  List -> Right (library, [show n ++ " " ++ b.title ++ maybe "" (" lent to " ++) b.lentTo | (n, b) <- Map.toList library.books])
  where
    find n = maybe (Left (NoBook n)) Right (Map.lookup n library.books)
    put n book = library {books = Map.insert n book library.books}

say :: Problem -> String
say = \case
  BadCommand -> "bad command"
  NoBook n -> "no book " ++ show n
  Exists n -> "book " ++ show n ++ " exists"
  Lent n -> "book " ++ show n ++ " is lent"
  NotLent n -> "book " ++ show n ++ " is not lent"
```

### LoansTest.hgo

```haskell
-- Only what the module exports is run, and each is a Property or a function to one.
module LoansTest (answersTheExample, saysWhatIsWrong, failingChangesNothing, listsWhatIsAdded) where

import Command
import Data.List (nub)
import qualified Data.String as S
import Loans
import Test.QuickCheck

answersTheExample :: Property
answersTheExample =
  run "book 1 Dune\nbook 2 Emma\n\nlend 1 Ana\nlist\n" === "1 Dune lent to Ana\n2 Emma\n"

saysWhatIsWrong :: Property
saysWhatIsWrong =
  lines (run "lend 1 Ana\nbook 1 Dune\nbook 1 Emma\nreturn 1\nlend 0 Ana\nshelve 1\n")
    === ["error: no book 1", "error: book 1 exists", "error: book 1 is not lent", "error: bad command", "error: bad command"]

-- Any command that fails leaves the library as it was.
failingChangesNothing :: Positive Int -> Property
failingChangesNothing (Positive n) = case perform empty (Return n) of
  Left problem -> problem === NoBook n
  Right _ -> counterexample "returned a book that is not there" False

listsWhatIsAdded :: [Positive Int] -> Property
listsWhatIsAdded ns = length (filter isBook (lines (run (unlines (["book " ++ show n.getPositive ++ " T" | n <- ns] ++ ["list"])))))
  === length (nub ns)
  where
    isBook l = not (S.isPrefixOf "error" l)
```

## What costs a turn

- **Only what a test module exports is run, and only if it is a `Property` or a function to one.** A test of type `Bool` is not
  run: write `property (...)`, or `===`. `.&&.`, `.||.`, `==>`, `counterexample` and `Positive` are there, as in Haskell.
- **`f x {field = v}` changes the field of `x`,** as in Haskell: write `(f x) {field = v}`.
- **Imports, as in Haskell:** `mapAccumL`, `nub`, `sortOn` and `partition` from `Data.List`, `mapMaybe` and `catMaybes` from
  `Data.Maybe`, `readMaybe` from `Text.Read`, `isDigit` from `Data.Char`. An error for a missing name says the import.
- **A `String` is not a list:** `S.length`, `S.all`, `S.take` with `import qualified Data.String as S`; `words`, `lines`, `++`
  and `show` as always.
- **`head`, `lookup`, `read`, `maximum` and `digitToInt` give a `Maybe`.**
- **`readFile`, `writeFile`, `appendFile` and `System.Directory`'s `listDirectory` or `removeFile` give an `Either IOError`;**
  `doesFileExist` gives a `Bool`.
- **What changes step by step is a `procedure`,** as `run` above: `var x = e`, `x := e`, `for p in xs do`, `while c do`,
  `break`, `continue`, `if c then ...` with no `else`, and `return e` from anywhere. It is a pure function, and its vars are
  its own. Several steps after a `then`, an `else` or a `->` go in a `do`, as in Haskell:

  ```haskell
  settle :: Int -> [Int] -> (Int, Int)
  settle owed payments = procedure
    var left = owed
    var over = 0
    for p in payments do
      if p > left then do
        over := over + 1
        left := 0
      else left := left - p
    (owed - left, over)
  ```

  The same steps go in a `do` of `IO`, where `return` is Haskell's and ends nothing. Thread a state through a list with a
  `for`, not with `mapAccumL` or `foldl`.
