-- | Work done on several processors at once.
module Hago.Parallel (sideBySide, manyProcessors) where

import GHC.Conc (getNumCapabilities, getNumProcessors, par, pseq, setNumCapabilities)

-- | A list with its elements computed, each on whichever processor is free.
-- They go in groups if they are many, as there is room for some thousands of
-- tasks and a program has more definitions. An element is computed as far as
-- seq does.
sideBySide :: [a] -> [a]
sideBySide xs = foldr par () groups `pseq` concat groups
  where
    groups = grouped xs
    size = 1 + length xs `div` 512
    grouped ys = case splitAt size ys of
      ([], _) -> []
      (g, rest) -> foldr seq g g : grouped rest

-- | From here on up to eight processors are used, and not two, which are
-- enough for a small program: each has its own memory, which takes a small
-- program longer to get than it saves.
manyProcessors :: IO ()
manyProcessors = do
  now <- getNumCapabilities
  there <- getNumProcessors
  setNumCapabilities (max now (min 8 there))
