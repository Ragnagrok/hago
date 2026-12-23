module Shim.Data.Array (module Data.Array, module Shim.Data.Array) where

import Data.Array

infixl 9 !?
(!?) :: Ix i => Array i e -> i -> Maybe e
a !? i = if inRange (bounds a) i then Just (a ! i) else Nothing

numElements :: Array i e -> Int
numElements = length
