{-# LANGUAGE LambdaCase #-}

-- | What a function's last call is, where Go does not see one.
--
-- 'tailBools': in @allPos n = n == 0 || allPos (n - 1)@ the call to itself
-- is the last thing the function does, but as an operand of Go's @||@ it
-- would use the stack. Where the right side of a @&&@ or a @||@ that a
-- recursive function returns ends in a call to the function, or to one that
-- calls it back, the operator becomes an @if@, whose branch code generation
-- makes a loop of. Every other @&&@ and @||@ stays Go's operator.
--
-- 'endless': a generic function that calls itself at a larger type than its
-- own, as @length' :: Nested a -> Int@ does at @[a]@, would be a Go function
-- at types without end, which Go refuses in its own terms ("instantiation
-- cycle"). It is found here as Go finds it: a circle of calls around which a
-- type parameter comes back inside a larger type.
module Hago.Tail (tailBools, endless) where

import Data.Graph (SCC (..), flattenSCC, stronglyConnComp)
import Data.List (elemIndex, sortOn)
import qualified Data.Map as M
import Data.Maybe (fromMaybe)
import qualified Data.Set as S
import Hago.Core
import qualified Hago.Names as N
import Hago.Syntax (Name)

tailBools :: Program -> Program
tailBools prog = prog {progBinds = map top (progBinds prog)}
  where
    circles = N.table
      [ (tbName tb, S.fromList (map tbName tbs))
      | c@(CyclicSCC tbs) <- N.components [(tb, tbName tb, coreRefs (tbBody tb)) | tb <- progBinds prog], tb <- flattenSCC c ]
    top tb
      -- most functions have neither, and a pass over every node is not free
      | not (any (`elem` ["&&", "||"]) (coreRefs (tbBody tb))) = tb
      -- a variable of the function's own by the operator's name
      | any (`elem` ["&&", "||"]) (coreBinders (tbBody tb)) = tb
      | otherwise = tb {tbBody = function (fromMaybe S.empty (N.at (tbName tb) circles)) (overExprs local (tbBody tb))}
    -- local functions that are still local: closures that call themselves
    local = \case
      CLet bs b t -> CLet (map (binding bs) bs) b t
      e -> e
    binding bs (CBind n t ar b) = CBind n t ar (if ar > 0 then function (S.fromList [f | CBind f _ k _ <- bs, k > 0]) b else b)
    function names = \case
      CLam ps r b | not (S.null names) -> CLam ps r (returned names b)
      e -> e

-- | The expression a function returns, with the operators that end in a call
-- to one of the names as ifs.
returned :: S.Set Name -> CExpr -> CExpr
returned names = go
  where
    go = \case
      CApp (CVar op _ _) [a, CDelay _ b]
        | op == "||", ends b -> CIf a (bool "True") (go b) tBool
        | op == "&&", ends b -> CIf a (go b) (bool "False") tBool
      CIf a b c t -> CIf a (go b) (go c) t
      CLet bs b t -> CLet bs (go b) t
      CMatch ss rows t -> CMatch ss [CRow ps bs [(g, go e) | (g, e) <- gs] | CRow ps bs gs <- rows] t
      e -> e
    ends = \case
      CApp (CVar op _ _) [_, CDelay _ b] | op `elem` ["&&", "||"] -> ends b
      CApp (CVar f _ _) _ -> S.member f names
      CIf _ b c _ -> ends b || ends c
      CLet _ b _ -> ends b
      CMatch _ rows _ -> or [ends e | CRow _ _ gs <- rows, (_, e) <- gs]
      _ -> False
    bool k = CCon k [] tBool

-- | A function that calls itself, directly or through others, at a type
-- larger than its own, and that type.
endless :: Program -> Maybe (TopBind, Type)
endless prog = case [hit | CyclicSCC ps <- circles, Just hit <- [growing (S.fromList ps)]] of
  hit : _ -> Just hit
  [] -> Nothing
  where
    generic = [tb | tb <- progBinds prog, not (null (tbParams tb))]
    binds = N.table [(tbName tb, tb) | tb <- generic]
    recursive = S.fromList
      [ f | CyclicSCC tbs <- N.components [(tb, tbName tb, coreRefs (tbBody tb)) | tb <- generic], tb <- tbs, let f = tbName tb ]
    -- from a type parameter to the one it is given to, and as part of what
    edges =
      [ ((f, i), (g, j), t)
      | tb <- sortOn tbName generic, let f = tbName tb
      -- only a function some function calls back can be in a circle
      , S.member f recursive
      , CVar g ref _ <- exprsIn (tbBody tb)
      , S.member g recursive
      , Just callee <- [N.at g binds]
      , (j, t) <- zip [0 :: Int ..] (given ref callee)
      , v <- S.toList (S.fromList (typeVars t))
      , Just i <- [elemIndex v (tbParams tb)] ]
    given ref callee = case ref of
      Inst ts _ -> map (zonk (progSubst prog)) ts
      SelfGroup -> map TVar (tbParams callee)
    circles = stronglyConnComp [(p, p, qs) | (p, qs) <- M.toList (M.fromListWith (++) [(p, [q]) | (p, q, _) <- edges])]
    growing ps = case [(tb, t) | (p@(f, _), q, t) <- edges, S.member p ps, S.member q ps, larger t, Just tb <- [N.at f binds]] of
      hit : _ -> Just hit
      [] -> Nothing
    larger = \case
      TVar _ -> False
      _ -> True
    typeVars t = [v | TVar v <- everything t]
