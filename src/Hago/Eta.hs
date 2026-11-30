{-# LANGUAGE LambdaCase #-}

-- | A top-level value that is a function given only some of its arguments,
-- as @total = foldr step 0@ or @render = intercalate ", " . map show@,
-- takes the arguments it is missing (@total xs = foldr step 0 xs@), so
-- that it is called like any function and its calls are what inlining and
-- fusion look at: as a value it is a closure made when the program starts,
-- and every call goes through it. That is only done when what it is given
-- costs nothing to compute again on each call (variables, literals,
-- lambdas, and functions given some of their arguments in turn), since a
-- value is computed once and a function on every call.
--
-- It runs after specialisation and the erasure of newtypes, where every
-- type is known and a function's type is an arrow.
module Hago.Eta (etaValues) where

import qualified Data.Map as M
import Hago.Core

etaValues :: Program -> Program
etaValues prog = prog {progBinds = map expand (progBinds prog)}
  where
    -- the arguments a function takes, counting those of a lambda it gives
    -- at once ((.) f g = \x -> f (g x) takes three)
    arities = M.fromList [(tbName b, tbArity b + inner (tbBody b)) | b <- progBinds prog, tbArity b > 0]
    inner = \case
      CLam _ _ b -> lams b
      _ -> 0
    -- through the match of its parameters with variables, as its clause is
    lams = \case
      CLam ps _ b -> length ps + lams b
      CMatch _ [CRow pats [] [(Nothing, b)]] _ | all plain pats -> lams b
      _ -> 0
    plain = \case
      CPVar {} -> True
      CPWild -> True
      _ -> False
    expand b
      | tbArity b == 0, null (tbDicts b)
      , (h@(CVar f _ _), as) <- spine (tbBody b)
      , Just ar <- M.lookup f arities, ar > length as, all free as
      , (pts, r) <- splitFun (ar - length as) (zonk (progSubst prog) (tbType b)), not (null pts) =
          let ps = [("eta#" ++ show i, pt) | (i, pt) <- zip [0 :: Int ..] pts]
              call = CApp h (as ++ [CVar p (Inst [] []) pt | (p, pt) <- ps])
           in b {tbArity = length ps, tbBody = CLam ps r call, tbShared = False}
      | otherwise = b
    -- what computing costs nothing more than making a closure
    free = \case
      CVar {} -> True
      CLit _ -> True
      CNum {} -> True
      CFrac {} -> True
      CCon {} -> True
      CLam {} -> True
      CDelay _ e -> free e
      e | (CVar f _ _, as) <- spine e, Just ar <- M.lookup f arities -> ar > length as && all free as
      _ -> False
    spine = \case
      CApp g as -> let (h, bs) = spine g in (h, bs ++ as)
      e -> (e, [])
