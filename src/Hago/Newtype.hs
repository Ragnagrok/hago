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
import Data.Typeable (Typeable, eqT)
import Hago.Core
import Hago.Syntax (Name)

eraseNewtypes :: Program -> Program
eraseNewtypes prog0 = finish (loop (S.fromList acyclic))
  where
    -- every type is resolved now, so the substitution is no longer needed
    prog = (outermost (zonk (progSubst prog0)) prog0) {progSubst = IM.empty}
    newtypes = M.filter wrapper (progData prog)
    wrapper d = diForeign d == Nothing && (diNewtype d || case diCons d of
      [k] | Just ci <- M.lookup k (progCons prog), [(False, _)] <- ciFields ci -> True
      _ -> False)
    field n = case diCons (newtypes M.! n) of
      [k] | [(_, t)] <- ciFields (progCons prog M.! k) -> (k, t)
      _ -> error "eraseNewtypes: not a type with one constructor and one field"
    acyclic = [n | AcyclicSCC n <- stronglyConnComp [(n, n, conNames (snd (field n))) | n <- M.keys newtypes]]
    arity n = length (diParams (newtypes M.! n))

    -- erase what can be; those still partially applied afterwards cannot be
    loop e =
      let p = eraseCons e (outermost (eraseT e) prog)
          bad = S.fromList [n | t <- goTypes p, n <- partial t, S.member n e]
       in if S.null bad then (e, p) else loop (e `S.difference` bad)

    partial = \case
      TCon c ts -> [c | M.member c newtypes, length ts < arity c] ++ concatMap partial ts
      TFun a b -> partial a ++ partial b
      TApp f x -> partial f ++ partial x
      _ -> []

    eraseT e = go
      where
        go = \case
          TCon c ts
            | S.member c e, length ts == arity c ->
                go (norm (substTV (M.fromList (zip (diParams (newtypes M.! c)) ts)) (snd (field c))))
          TCon c ts -> TCon c (map go ts)
          TFun a b -> TFun (go a) (go b)
          TApp f x -> tApp (go f) (go x)
          t -> t

    consOf e = S.fromList [fst (field n) | n <- S.toList e]

    eraseCons e p =
      let ks = consOf e
          expr = \case
            CApp (CVar n (Inst [from, to] _) _) [wrapped, same] | n == rewrapName -> expr (if from == to then same else wrapped)
            CApp (CCon k _ _) [a] | S.member k ks -> expr a
            CApp (CCon k _ _) (a : more) | S.member k ks -> CApp (expr a) more
            CCon k _ (TFun a r) | S.member k ks -> CLam [("_nt", a)] r (CVar "_nt" (Inst [] []) a)
            x -> x
          pat = \case
            CPCon k _ [q] | S.member k ks -> pat q
            q -> q
       in topDown pat (topDown expr p)

    finish (e, p) = p {progData = M.withoutKeys (progData p) e, progCons = M.withoutKeys (progCons p) (consOf e)}

conNames :: Type -> [Name]
conNames = \case
  TCon c ts -> c : concatMap conNames ts
  TFun a b -> conNames a ++ conNames b
  TApp f x -> conNames f ++ conNames x
  _ -> []

-- Generic traversals -------------------------------------------------------------

-- | Applies f to every outermost t, without looking inside the result.
outermost :: forall t a. (Data a, Typeable t) => (t -> t) -> a -> a
outermost f = go
  where
    go :: forall b. Data b => b -> b
    go x = case eqT @b @t of
      Just Refl -> f x
      Nothing | Just Refl <- eqT @b @String -> x
              | cannotHold @t @b -> x
              | otherwise -> gmapT go x

-- | Applies f to every t, from the outside in.
topDown :: forall t a. (Data a, Typeable t) => (t -> t) -> a -> a
topDown f = go
  where
    go :: forall b. Data b => b -> b
    go x = case eqT @b @t of
      Just Refl -> gmapT go (f x)
      Nothing | Just Refl <- eqT @b @String -> x
              | cannotHold @t @b -> x
              | otherwise -> gmapT go x

-- | Every outermost type that Go will see: those inside dictionaries, which
-- specialisation has already resolved, do not count.
goTypes :: forall a. Data a => a -> [Type]
goTypes x0 = go x0 []
  where
    go :: forall b. Data b => b -> [Type] -> [Type]
    go x acc = case (eqT @b @Type, eqT @b @Dict) of
      (Just Refl, _) -> x : acc
      (_, Just Refl) -> acc
      _ | Just Refl <- eqT @b @String -> acc
        | otherwise -> gmapQr (\f rest -> f rest) acc go x
