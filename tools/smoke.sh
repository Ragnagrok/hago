#!/usr/bin/env bash
# Whether a hago works in this machine: tools/smoke.sh HAGO. It goes through its
# commands once, in a minute, in the systems where check.sh is not run.
set -euo pipefail
hago=$(realpath "$1")
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export HAGO_CACHE="$dir/cache"
mkdir "$dir/ñandú" && cd "$dir/ñandú"

# is WHAT EXPECTED COMMAND...: what the command prints, without the \r of Windows
is() {
  local what=$1 expected=$2 actual
  shift 2
  actual=$("$@" 2>&1 | tr -d '\r') || { echo "FAIL $what:"; echo "$actual"; exit 1; }
  # as it is written, or as a pattern
  [[ $actual == "$expected" || $actual == $expected ]] || { echo "FAIL $what gave:"; echo "$actual"; exit 1; }
  echo "ok   $what"
}

cat >Words.hgo <<'P'
module Words where

import qualified Data.Map as Map

-- How many times each word is there.
counted :: String -> [(String, Int)]
counted text = Map.toList (Map.fromListWith (+) [(w, 1) | w <- words text])
P
cat >WordsTest.hgo <<'P'
module WordsTest (counts, all') where

import Test.QuickCheck
import Words

counts :: Property
counts = counted "ñu a ñu" === [("a", 1), ("ñu", 2)]

all' :: [Int] -> Property
all' ns = sum (map snd (counted (unwords (map show ns)))) === length ns
P
cat >Main.hgo <<'P'
module Main where

import System.Environment (getArgs)
import Words

main :: IO ()
main = do
  args <- getArgs
  text <- readFile "text.txt"
  print (counted (unwords args ++ " " ++ either show id text))
P
printf 'uno dos\nñandú\n' >text.txt
counted='[("dos",2),("uno",1),("ñandú",1)]'

is "hago version" $'hago *\ngo1.*' "$hago" version
is "hago check" "" "$hago" check Main.hgo
is "hago run" "$counted" "$hago" run Main.hgo dos
is "hago run, as it was kept" "$counted" "$hago" run Main.hgo dos
is "hago run, in parts" "$counted" env HAGO_PARTS=always HAGO_CACHE="$dir/parts" "$hago" run Main.hgo dos
is "hago test" "*ok*" "$hago" test
is "hago verify" "*" "$hago" verify -o program
is "the program" "$counted" ./program dos
is "hago api" "*alter ::*" "$hago" api Data.Map.alter
is "hago repl" "*42*" bash -c "echo '6 * 7' | '$hago' repl"
