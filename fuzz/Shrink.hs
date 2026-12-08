-- | Smaller programs to try in place of one that fails. They need not be
-- well typed: one that fails in another way is not taken.
module Shrink (smaller) where

import Types

smaller :: [D] -> [[D]]
smaller ds = chunks (length ds `div` 2) ++ concat [[take i ds ++ d' : drop (i + 1) ds | d' <- decl d] | (i, d) <- zip [0 ..] ds]
  where
    chunks k
      | k < 1 = []
      | otherwise = [take i ds ++ drop (i + k) ds | i <- [0, k .. length ds - 1], not (any isMain (take k (drop i ds)))] ++ chunks (k `div` 2)
    isMain d = case d of { DMain _ -> True; _ -> False }

without :: [a] -> [[a]]
without xs = [take i xs ++ drop (i + 1) xs | i <- [0 .. length xs - 1]]

each :: (a -> [a]) -> [a] -> [[a]]
each f xs = concat [[take i xs ++ y : drop (i + 1) xs | y <- f x] | (i, x) <- zip [0 ..] xs]

decl :: D -> [D]
decl d = case d of
  DText _ -> []
  DData n t ps cs der -> [DData n t ps cs' der | cs' <- without cs, not (null cs')] ++ [DData n t ps cs der' | der' <- [] : without der, length der' < length der]
    ++ [DData False t ps cs der | n]
    ++ [DData n t ps cs' der | cs' <- each (\(c, fs) -> [(c, fs') | fs' <- without fs]) cs]
    ++ [DData n t ps cs' der | cs' <- each (\(c, fs) -> [(c, fs') | fs' <- each (\(lz, u) -> [(False, u) | lz] ++ [(lz, u') | u' <- types u]) fs]) cs]
  DClass c v ms -> [DClass c v ms' | ms' <- without ms, not (null ms')]
  DInst c ctx t ms -> [DInst c ctx' t ms | ctx' <- without ctx] ++ [DInst c ctx t ms' | ms' <- without ms, not (null ms')] ++ [DInst c ctx t ms' | ms' <- each (\(m, e) -> [(m, e') | e' <- expr e]) ms]
  DFun f s ps e -> [DFun f s ps e' | e' <- expr e] ++ [DFun f (Just (Sch ctx' t)) ps e | Just (Sch ctx t) <- [s], ctx' <- without ctx] ++ [DFun f Nothing ps e | Just _ <- [s]]
  DMain es -> [DMain es' | es' <- without es] ++ [DMain es' | es' <- each expr es]

types :: Ty -> [Ty]
types t = case t of
  T _ [] -> [int | t /= int]
  T c ts -> int : ts ++ [T c ts' | ts' <- each types ts]
  a :-> b -> [a, b] ++ [a' :-> b | a' <- types a] ++ [a :-> b' | b' <- types b]
  V _ -> [int]
  A f x -> [x] ++ [A f x' | x' <- types x]

-- | First something of the same type with nothing in it, then its parts of
-- the same type, then a part made smaller.
expr :: E -> [E]
expr e@(E t n) = [z | z <- simplest t, size z < size e] ++ [p | p <- parts e, ty p == t, size p < size e] ++ map (E t) (inside n)

size :: E -> Int
size e = length (filter (/= ' ') (showE e))

simplest :: Ty -> [E]
simplest t = case t of
  T "Int" [] -> [E t (Lit "0")]
  T "Bool" [] -> [E t (Var "True")]
  T "Char" [] -> [E t (Lit "'a'")]
  T "String" [] -> [E t (Lit "\"\"")]
  T "[]" _ -> [E t (Lst [])]
  T "Maybe" _ -> [E t (Var "Nothing")]
  T "(,)" [a, b] -> [E t (Tup x y) | x <- simplest a, y <- simplest b]
  _ :-> r -> [E t (Lam ["_"] x) | x <- simplest r]
  _ -> []

parts :: E -> [E]
parts (E _ n) = ps ++ concatMap parts ps
  where
    ps = case n of
      App f as -> f : as
      Op _ a b -> [a, b]
      Lam _ b -> [b]
      Case s as -> s : map snd as
      If a b c -> [b, c, a]
      Let bs b -> b : [x | B _ _ _ x <- bs]
      Tup a b -> [a, b]
      Lst es -> es
      Ann e -> [e]
      Do ss e -> e : map snd ss
      _ -> []

inside :: N -> [N]
inside n = case n of
  App f as -> [App f' as | f' <- expr f] ++ [App f as' | as' <- each expr as]
  Op o a b -> [Op o a' b | a' <- expr a] ++ [Op o a b' | b' <- expr b]
  Lam xs b -> [Lam xs b' | b' <- expr b]
  Case s as -> [Case s' as | s' <- expr s] ++ [Case s as' | as' <- without as, not (null as')] ++ [Case s as' | as' <- each (\(p, e) -> [(p, e') | e' <- expr e]) as]
  If a b c -> [If a' b c | a' <- expr a] ++ [If a b' c | b' <- expr b] ++ [If a b c' | c' <- expr c]
  Let bs b -> [Let bs b' | b' <- expr b] ++ [Let bs' b | bs' <- each (\(B x s ps e) -> [B x Nothing ps e | Just _ <- [s]] ++ [B x s ps e' | e' <- expr e]) bs]
  Tup a b -> [Tup a' b | a' <- expr a] ++ [Tup a b' | b' <- expr b]
  Lst es -> [Lst es' | es' <- without es] ++ [Lst es' | es' <- each expr es]
  Ann e@(E _ m) -> m : [Ann e' | e' <- expr e]
  Do ss e -> [Do ss' e | ss' <- without ss, not (null ss')] ++ [Do ss' e | ss' <- each (\(x, m) -> [(x, m') | m' <- expr m]) ss] ++ [Do ss e' | e' <- expr e]
  _ -> []
