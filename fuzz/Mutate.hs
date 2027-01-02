-- | Programs made ill typed on purpose: one expression of a program that
-- type checks put in place of a literal of another type. Not always ill
-- typed (the expression may be of any type there), so GHC says which are.
module Mutate (mutants, haskell) where

import Data.List (intercalate)
import Types

-- | Up to n programs, each with one expression replaced, chosen by the seed.
mutants :: Int -> Int -> [D] -> [[D]]
mutants seed n ds = [replace (pos k) ds | total > 0, k <- [1 .. n]]
  where
    total = sum (map countD ds)
    pos k = (seed * 7919 + k * 104729) `mod` total

countD :: D -> Int
countD d = case d of
  DFun _ _ _ e -> countE e
  DInst _ _ _ ms -> sum [countE e | (_, e) <- ms]
  DMain es -> sum (map countE es)
  _ -> 0

countE :: E -> Int
countE (E _ n) = 1 + sum (map countE (children n))

children :: N -> [E]
children n = case n of
  App f as -> f : as
  Op _ a b -> [a, b]
  Lam _ b -> [b]
  Case s as -> s : map snd as
  If a b c -> [a, b, c]
  Let bs b -> [e | B _ _ _ e <- bs] ++ [b]
  Tup a b -> [a, b]
  Lst es -> es
  Ann e -> [e]
  Do ss e -> map snd ss ++ [e]
  _ -> []

-- | The program with the i-th expression, counted in order, replaced.
replace :: Int -> [D] -> [D]
replace i0 = snd . foldl step (i0, [])
  where
    step (i, acc) d = let (i', d') = inD i d in (i', acc ++ [d'])
    inD i d = case d of
      DFun f s ps e -> let (i', e') = inE i e in (i', DFun f s ps e')
      DInst c ctx t ms -> let (i', ms') = list (\j (m, e) -> fmap ((,) m) (inE j e)) i ms in (i', DInst c ctx t ms')
      DMain es -> let (i', es') = list inE i es in (i', DMain es')
      _ -> (i, d)
    list f i xs = foldl (\(j, acc) x -> let (j', x') = f j x in (j', acc ++ [x'])) (i, []) xs
    -- i counts down to the one replaced; below 0, the rest is left
    inE i e@(E t n)
      | i < 0 = (i, e)
      | i == 0 = (-1, other t)
      | otherwise = let (i', n') = inN (i - 1) n in (i', E t n')
    inN i n = case n of
      App f as -> let (i', f' : as') = list inE i (f : as) in (i', App f' as')
      Op o a b -> let (i', [a', b']) = list inE i [a, b] in (i', Op o a' b')
      Lam xs b -> fmap (Lam xs) (inE i b)
      Case s as -> let (i', s' : es) = list inE i (s : map snd as) in (i', Case s' (zip (map fst as) es))
      If a b c -> let (i', [a', b', c']) = list inE i [a, b, c] in (i', If a' b' c')
      Let bs b ->
        let (i', es) = list inE i ([e | B _ _ _ e <- bs] ++ [b])
         in (i', Let [B x s ps e | (B x s ps _, e) <- zip bs es] (last es))
      Tup a b -> let (i', [a', b']) = list inE i [a, b] in (i', Tup a' b')
      Lst es -> fmap Lst (list inE i es)
      Ann e -> fmap Ann (inE i e)
      Do ss e ->
        let (i', es) = list inE i (map snd ss ++ [e])
         in (i', Do (zip (map fst ss) (init es)) (last es))
      _ -> (i, n)
    -- a literal of a type that is not t
    other t = E t (Lit (if t == int then "'x'" else "(7 :: Int)"))

-- | The program as GHC takes it: Hago's Prelude where it differs from
-- Haskell's (head gives a Maybe), Lazy, which is nothing in a lazy
-- language, and Hago's defaults.
haskell :: String -> String
haskell src = intercalate "\n"
  [ "{-# LANGUAGE FlexibleInstances, FlexibleContexts, ExtendedDefaultRules, NoPolyKinds, OrPatterns #-}"
  , "module Main (main) where"
  , "import Prelude hiding (head)"
  , ""
  -- Hago's defaults: () for a type only shown or compared, then Int, Double;
  -- and a parameter no field uses is of kind *, as in Haskell 2010
  , "default ((), Int, Double)"
  , ""
  , "type Lazy a = a"
  , ""
  , "head :: [a] -> Maybe a"
  , "head [] = Nothing"
  , "head (x : _) = Just x"
  , ""
  , src ]
