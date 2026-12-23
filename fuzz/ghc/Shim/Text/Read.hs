module Shim.Text.Read (readMaybe, readEither) where

import Text.Read (readMaybe)

-- the message is Hago's own
readEither :: Read a => String -> Either String a
readEither s = maybe (Left ("not a value: " ++ show s)) Right (readMaybe s)
