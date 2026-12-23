module Shim.Numeric (module Numeric, module Shim.Numeric) where

import Data.Maybe
import Numeric hiding (readBin, readDec, readFloat, readHex, readOct)
import qualified Numeric as N

first :: ReadS a -> String -> Maybe (a, String)
first r = listToMaybe . r

readDec, readOct, readHex, readBin :: (Eq a, Num a) => String -> Maybe (a, String)
readDec = first N.readDec
readOct = first N.readOct
readHex = first N.readHex
readBin = first N.readBin

readFloat :: RealFrac a => String -> Maybe (a, String)
readFloat = first N.readFloat
