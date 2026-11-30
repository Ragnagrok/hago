-- | Names close to one that is not defined, for an error to suggest: those
-- a few edits away, a swap of two letters side by side counting as one
-- (lenght is one from length), or spelt the same but for case; only the
-- closest, as one further away is seldom what was meant.
module Hago.Suggest (didYouMean) where

import Data.Char (toLower)
import Data.List (nub, sortOn)
import qualified Data.Map as M

-- | The paragraph that suggests the closest of the names, or nothing.
didYouMean :: String -> [String] -> String
didYouMean x names = case closest x names of
  [] -> ""
  [n] -> "\n\nDid you mean " ++ n ++ "?"
  ns -> "\n\nDid you mean one of these? " ++ commas ns
  where
    commas ns = foldr1 (\a b -> a ++ ", " ++ b) ns

closest :: String -> [String] -> [String]
closest x names
  | length x < 3 = []
  | otherwise = case sortOn fst [(d, n) | n <- nub names, n /= x, usable n, let d = distance (lower x) (lower n), d <= limit] of
      [] -> []
      found@((best, _) : _) -> take 3 [n | (d, n) <- found, d == best]
  where
    lower = map toLower
    limit
      | length x <= 5 = 1
      | length x <= 9 = 2
      | otherwise = 3
    -- the compiler's own names are not the program's
    usable n = take 1 n /= "_" && not (null n) && all (`notElem` "#%") n

-- | Optimal string alignment distance: insertions, deletions, changes, and
-- swaps of two letters side by side.
distance :: String -> String -> Int
distance a b = table M.! (la, lb)
  where
    la = length a
    lb = length b
    as = M.fromList (zip [1 ..] a)
    bs = M.fromList (zip [1 ..] b)
    table = M.fromList [((i, j), cell i j) | i <- [0 .. la], j <- [0 .. lb]]
    cell :: Int -> Int -> Int
    cell 0 j = j
    cell i 0 = i
    cell i j =
      let cost = if as M.! i == bs M.! j then 0 else 1
          best = minimum [table M.! (i - 1, j) + 1, table M.! (i, j - 1) + 1, table M.! (i - 1, j - 1) + cost]
       in if i > 1 && j > 1 && as M.! i == bs M.! (j - 1) && as M.! (i - 1) == bs M.! j
            then min best (table M.! (i - 2, j - 2) + 1)
            else best
