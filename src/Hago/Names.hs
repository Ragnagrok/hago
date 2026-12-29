-- | Tables that are only looked up, by name, as the passes over a whole
-- program do for each name in it.
--
-- A 'Data.Map' of a program's names compares each with a dozen others, a
-- character at a time, and most begin alike: Data.Map.insert,
-- Data.Map.insertWith, inst_Show_Main.Shape. Here a name is read once, for a
-- number made of its characters, and compared once, with the one that has
-- that number. Such a table has no order, so nothing can go over it: what
-- goes to the Go in the order of the names stays a 'Data.Map'.
module Hago.Names (Table, table, set, at, has, add, components) where

import Data.Bits (shiftR, xor)
import Data.Char (ord)
import Data.Graph (SCC, stronglyConnComp)
import qualified Data.IntMap.Strict as IM
import Data.List (sortOn)
import Data.Maybe (isJust, mapMaybe)
import Hago.Parallel (sideBySide)
import Hago.Syntax (Name)

newtype Table a = Table (IM.IntMap (Entry a))

-- | Two names may have the same number.
data Entry a = Entry !Name a (Maybe (Entry a))

-- | With the last of those that have the same name, as 'Data.Map.fromList'.
table :: [(Name, a)] -> Table a
table = foldl' (\t (n, a) -> add n a t) (Table IM.empty)

-- | A set of names.
set :: [Name] -> Table ()
set ns = table [(n, ()) | n <- ns]

add :: Name -> a -> Table a -> Table a
add n a (Table t) = Table (IM.insertWith (\_ old -> put old) (number n) (Entry n a Nothing) t)
  where
    put (Entry m b rest)
      | m == n = Entry n a rest
      | otherwise = Entry m b (Just (maybe (Entry n a Nothing) put rest))

at :: Name -> Table a -> Maybe a
at n (Table t) = IM.lookup (number n) t >>= find
  where
    find (Entry m a rest)
      | m == n = Just a
      | otherwise = rest >>= find

has :: Name -> Table a -> Bool
has n = isJust . at n

number :: Name -> Int
number = go 5381
  where
    go :: Int -> Name -> Int
    go h s = case s of
      [] -> h `xor` (h `shiftR` 29)
      c : cs -> go ((h `xor` ord c) * 1099511628211) cs

-- | 'stronglyConnComp' of what is known by its name: the same groups, in the
-- same order, which is that of the names.
components :: [(a, Name, [Name])] -> [SCC a]
components nodes = stronglyConnComp (sideBySide [length is `seq` (a, i, is) | (i, (a, _, refs)) <- sorted, let is = mapMaybe (`at` places) refs])
  where
    sorted = zip [0 :: Int ..] (sortOn (\(_, n, _) -> n) nodes)
    places = table [(n, i) | (i, (_, n, _)) <- sorted]
