-- | GHC's Prelude with the types that Hago's has: a Maybe for what may fail.
module Shim.Prelude
  ( module Prelude, module Shim.Prelude, fromMaybe, find, toList, foldl', for_, forM_, forM, traverse_, sequenceA_, when, unless, guard, join
  , Alternative (empty, (<|>)), isSpace, isAlpha, isUpper, isLower, isDigit, isAlphaNum, chr, ord, isNaN, isInfinite, isNegativeZero, floatDigits, atan2, liftA2 )
where

import Control.Applicative
import Control.Monad
import Data.Char
import Data.Foldable
import Data.Maybe
import Text.Read (readMaybe)
import Prelude hiding (concat, foldl1, foldr1, head, init, last, maximum, minimum, read, tail, (!!), (++))
import qualified Prelude as P

some' :: ([a] -> b) -> [a] -> Maybe b
some' f xs = if null xs then Nothing else Just (f xs)

head, last :: [a] -> Maybe a
head = some' P.head
last = some' P.last

tail, init :: [a] -> Maybe [a]
tail = some' P.tail
init = some' P.init

maximum, minimum :: (Foldable t, Ord a) => t a -> Maybe a
maximum = some' P.maximum . toList
minimum = some' P.minimum . toList

foldr1, foldl1 :: Foldable t => (a -> a -> a) -> t a -> Maybe a
foldr1 f = some' (P.foldr1 f) . toList
foldl1 f = some' (P.foldl1 f) . toList

infixr 5 ++
(++) :: Semigroup a => a -> a -> a
(++) = (<>)

infixl 9 !!
(!!) :: [a] -> Int -> Maybe a
xs !! i = if i < 0 then Nothing else listToMaybe (drop i xs)

concat :: Foldable t => t [a] -> [a]
concat = P.concat

read :: Read a => String -> Maybe a
read = readMaybe

divMaybe, modMaybe, quotMaybe, remMaybe :: Integral a => a -> a -> Maybe a
divMaybe = nonZero div
modMaybe = nonZero mod
quotMaybe = nonZero quot
remMaybe = nonZero rem

nonZero :: Integral a => (a -> a -> a) -> a -> a -> Maybe a
nonZero f a b = if b == 0 then Nothing else Just (f a b)
