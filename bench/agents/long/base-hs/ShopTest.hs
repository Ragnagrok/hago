module Main (main) where

import Control.Monad (unless)
import Shop (run)
import System.Exit (exitFailure)
import Test.QuickCheck

prop_saysNothing :: Property
prop_saysNothing = once (run "" === "")

main :: IO ()
main = do
  results <- mapM quickCheckResult [prop_saysNothing]
  unless (all isSuccess results) exitFailure
