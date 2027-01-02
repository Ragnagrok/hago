{-# LANGUAGE GADTs #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}

-- | Newtypes cost nothing at run time, and neither do data types with one
-- constructor and one strict field: in a strict language the two mean the
-- same, and the keyword newtype only promises that it is free. So after
-- specialisation, when every instance has been chosen by type, each of them
-- is replaced by the type it wraps: wrapping and unwrapping disappear, and
-- so does the Go struct, and a [Meters] is a Go []float64's list as a
-- [Double] is.
--
-- One stays a struct when it cannot be replaced: if it contains itself
-- (newtype Fix f = Fix (f (Fix f))), or if it is passed somewhere without all
-- its arguments, as the m of StateT s m a, where Go needs a type of its own.
-- A data type whose field is lazy (~) stays too: the field is a thunk.
--
-- The methods of a deriving newtype or via (see "Hago.Via") are settled here
-- too: the other type's method itself where the two types are now the same.
module Hago.Newtype (eraseNewtypes) where

import Data.Data (Data, gmapQr, gmapT)
import Data.Graph (SCC (..), stronglyConnComp)
import qualified Data.IntMap as IM
import qualified Data.Map as M
import qualified Data.Set as S
import Data.Type.Equality ((:~:) (..))
import Data.Typeable (eqT)
import Hago.Core
import qualified Hago.Names as N
import Hago.Parallel (sideBySide)
import Hago.Syntax (Name)

eraseNewtypes :: Program -> Program
eraseNewtypes prog0 = finish (loop (S.fromList acyclic))
  where
    -- every type is resolved now, so the substitution is no longer needed
    prog = (everyType (zonk (progSubst prog0)) prog0 {progBinds = []}) {progBinds = progBinds prog0, progSubst = IM.empty}
    newtypes = M.filter wrapper (progData prog)
    wrapper d = diForeign d == Nothing && (diNewtype d || case diCons d of
      [k] | Just ci <- M.lookup k (progCons prog), [(False, _)] <- ciFields ci -> True
      _ -> False)
    arities = N.table [(n, length (diParams d)) | (n, d) <- M.toList newtypes]
    field n = case diCons (newtypes M.! n) of
      [k] | [(_, t)] <- ciFields (progCons prog M.! k) -> (k, t)
      _ -> error "eraseNewtypes: not a type with one constructor and one field"
    acyclic = [n | AcyclicSCC n <- stronglyConnComp [(n, n, conNames (snd (field n))) | n <- M.keys newtypes]]

    -- erase what can be; those still partially applied afterwards cannot be
    loop e =
      let types = eraseT e
          -- each definition on whichever processor is free, and wholly
          (binds, bads) = unzip (sideBySide [length left `seq` length (coreRefs (tbBody b')) `seq` (b', left) | b <- progBinds prog
            , let b' = eraseCons e (ofBind (types . zonk (progSubst prog0)) b)
                  left = badIn (bindTypes b')])
          p = (everyType types prog {progBinds = []}) {progBinds = binds}
          badIn ts = [n | t <- ts, n <- partial t, S.member n e]
          bad = S.fromList (concat (badIn (otherTypes p) : bads))
       in if S.null bad then (e, p) else loop (e `S.difference` bad)

    partial = \case
      TCon c ts -> [c | Just ar <- [N.at c arities], length ts < ar] ++ concatMap partial ts
      TFun a b -> partial a ++ partial b
      TApp f x -> partial f ++ partial x
      _ -> []

    eraseT e = go
      where
        erased = N.table [(n, (diParams (newtypes M.! n), snd (field n))) | n <- S.toList e]
        go = \case
          TCon c ts
            | Just (ps, t) <- N.at c erased, length ts == length ps ->
                go (norm (substTV (M.fromList (zip ps ts)) t))
          TCon c ts -> TCon c (map go ts)
          TFun a b -> TFun (go a) (go b)
          TApp f x -> tApp (go f) (go x)
          t -> t

    consOf e = S.fromList [fst (field n) | n <- S.toList e]

    eraseCons e =
      let ks = N.set (S.toList (consOf e))
          expr = \case
            CApp (CVar n (Inst [from, to] _) _) [wrapped, same] | n == rewrapName -> expr (if from == to then same else wrapped)
            CApp (CCon k _ _) [a] | N.has k ks -> expr a
            CApp (CCon k _ _) (a : more) | N.has k ks -> CApp (expr a) more
            CCon k _ (TFun a r) | N.has k ks -> CLam [("_nt", a)] r (CVar "_nt" (Inst [] []) a)
            x -> x
          pat = \case
            CPCon k _ [q] | N.has k ks -> pat q
            q -> q
       in \b -> b {tbBody = topDown expr pat (tbBody b)}

    finish (e, p) = p {progData = M.withoutKeys (progData p) e, progCons = M.withoutKeys (progCons p) (consOf e)}

conNames :: Type -> [Name]
conNames = \case
  TCon c ts -> c : concatMap conNames ts
  TFun a b -> conNames a ++ conNames b
  TApp f x -> conNames f ++ conNames x
  _ -> []

-- Traversals ----------------------------------------------------------------------

-- | Applies f to every outermost type of the program.
everyType :: (Type -> Type) -> Program -> Program
everyType f prog = (outermost prog {progBinds = []}) {progBinds = map (ofBind f) (progBinds prog)}
  where
    outermost :: forall b. Data b => b -> b
    outermost x = case eqT @b @Type of
      Just Refl -> f x
      Nothing | Just Refl <- eqT @b @String -> x
              | otherwise -> gmapT outermost x

-- | The same of a definition.
ofBind :: (Type -> Type) -> TopBind -> TopBind
ofBind f b = b {tbDicts = [(n, IsIn c (map f ts)) | (n, IsIn c ts) <- tbDicts b], tbType = f (tbType b), tbBody = overTypes f (tbBody b)}

-- | Applies a function to every expression and one to every pattern, from
-- the outside in.
topDown :: (CExpr -> CExpr) -> (CPat -> CPat) -> CExpr -> CExpr
topDown expr pat = go
  where
    go e = case expr e of
      CMatch ss rows t -> CMatch (map go ss) [CRow (map inside ps) (mapExprs go bs) [(fmap go g, go b) | (g, b) <- gs] | CRow ps bs gs <- rows] t
      e' -> mapParts go e'
    inside p = case pat p of
      CPCon k ts ps -> CPCon k ts (map inside ps)
      CPForce q -> CPForce (inside q)
      CPAs x t q -> CPAs x t (inside q)
      CPOr qs -> CPOr (map inside qs)
      q -> mapExprs go q

-- | Every outermost type of a definition that Go will see: those inside
-- dictionaries, which specialisation has already resolved, do not count.
bindTypes :: TopBind -> [Type]
bindTypes b = concat [ts | (_, IsIn _ ts) <- tbDicts b] ++ tbType b : typesIn False (tbBody b) []

-- | And those of a program that are in no definition.
otherTypes :: Program -> [Type]
otherTypes prog = go prog {progBinds = []} []
  where
    go :: forall b. Data b => b -> [Type] -> [Type]
    go x acc = case (eqT @b @Type, eqT @b @Dict) of
      (Just Refl, _) -> x : acc
      (_, Just Refl) -> acc
      _ | Just Refl <- eqT @b @String -> acc
        | otherwise -> gmapQr (\f rest -> f rest) acc go x
