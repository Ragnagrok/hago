module Shim.Data.Char (module Data.Char, module Shim.Data.Char) where

import Data.Char hiding (digitToInt, intToDigit)
import qualified Data.Char as C

digitToInt :: Char -> Maybe Int
digitToInt c = if isHexDigit c then Just (C.digitToInt c) else Nothing

intToDigit :: Int -> Maybe Char
intToDigit i = if i >= 0 && i < 16 then Just (C.intToDigit i) else Nothing
