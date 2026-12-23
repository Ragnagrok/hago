module Shim.Data.List (module Data.List, module Shim.Data.List) where

import Data.List hiding (intercalate, maximumBy, minimumBy)
import qualified Data.List as L

intercalate :: Monoid a => a -> [a] -> a
intercalate s = mconcat . intersperse s

maximumBy, minimumBy :: (a -> a -> Ordering) -> [a] -> Maybe a
maximumBy f xs = if null xs then Nothing else Just (L.maximumBy f xs)
minimumBy f xs = if null xs then Nothing else Just (L.minimumBy f xs)
