module Shim.Data.Sequence (module Data.Sequence, valid) where

import Data.Sequence

valid :: Seq a -> Bool
valid _ = True
