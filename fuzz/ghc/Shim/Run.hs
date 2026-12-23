-- | Prints a call, as Lib's programs do in Hago: what it shows, or FAILS.
module Shim.Run (run, render, renderBytes) where

import Control.Exception
import Data.Char
import System.IO
import Prelude

run :: Int -> (() -> String) -> IO ()
run i f = do
  hSetEncoding stdout utf8
  r <- try (evaluate (let s = f () in length s `seq` s))
  putStrLn (show i ++ " " ++ either (\e -> const "FAILS" (e :: SomeException)) id r)
  hFlush stdout

-- | What show gives, but a character that can be seen as itself, as Hago's
-- show has it.
render :: Show a => a -> String
render = go . show
  where
    go s = case s of
      '\\' : '\\' : r -> '\\' : '\\' : go r
      '\\' : r | (ds@(_ : _), r') <- span isDigit r, n <- read ds, n >= 128, isPrint (chr n), not (isSpace (chr n)) -> chr n : go (case r' of { '\\' : '&' : r'' -> r''; _ -> r' })
      c : r -> c : go r
      [] -> []

renderBytes :: Show a => a -> String
renderBytes = show
