module Shim.Data.Ratio (Rational, (%), numerator, denominator, fromRational, toRational) where

import Data.Ratio
import Prelude hiding (fromRational, toRational)
import qualified Prelude as P

fromRational :: Rational -> Double
fromRational = P.fromRational

toRational :: Double -> Rational
toRational = P.toRational
