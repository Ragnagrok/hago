{-# LANGUAGE LambdaCase #-}

-- | Functions without their type parameters, where the program uses them at
-- few types.
--
-- A generic function is one in Go too, which compiles it again in every
-- package that uses it, for each kind of memory its types have, and passes
-- it a dictionary. Most of those of a program are used at one type: a query
-- that may be in a transaction of any failure is in those of the only one
-- that there is. Such a function is written at that type, under its own
-- name; one used at a few, is a function for each.
module Hago.Concrete (concrete) where

import Data.List (intercalate)
import qualified Data.Map as M
import Data.Maybe (fromMaybe)
import qualified Data.Set as S
import Hago.Core
import Hago.Inline (knownByName)
import qualified Hago.Names as N
import Hago.Parallel (sideBySide)
import Hago.Specialize (typeTag)
import Hago.Syntax (Name)

-- | At how many types a function is used, at most, to be written at them.
most :: Int
most = 3

-- | Given a program with only what it uses.
concrete :: Program -> Program
concrete prog
  | null generics = prog
  | otherwise = prog {progBinds = concat (sideBySide (map written (progBinds prog))), progCopies = M.map (\c -> c {cpArg = rewritten M.empty [] (cpArg c)}) (progCopies prog)}
  where
    generics = [b | b <- progBinds prog, not (null (tbParams b))]
    generic = N.table [(tbName b, tbParams b) | b <- generics]
    paramsOf f = fromMaybe [] (N.at f generic)
    sub = progSubst prog
    -- each use of a generic function in a definition, once
    uses = N.table (zip (map tbName (progBinds prog)) (sideBySide [let us = usesIn (tbParams b) (tbBody b) in S.size us `seq` us | b <- progBinds prog]))
    usesIn own e = S.fromList [(x, given own ref) | CVar x ref _ <- exprsIn e, N.has x generic]
    usesOf f = fromMaybe S.empty (N.at f uses)
    -- a call to another of the same group is at the types it has itself
    given own = \case
      Inst ts _ -> map (zonk sub) ts
      SelfGroup -> map TVar own
    roots = S.unions ([usesOf (tbName b) | b <- progBinds prog, null (tbParams b)] ++ [usesIn [] (cpArg c) | c <- M.elems (progCopies prog)])

    -- the types each function is used at, but for those that stay generic:
    -- the ones that code generation knows, those used at many types, and
    -- those that one of these uses at types of its own
    types = settled (S.fromList ("append" : knownByName))
    settled stay
      | S.null more = found
      | otherwise = settled (S.union stay more)
      where
        (found, more) = go M.empty S.empty (S.toList (S.unions (roots : map usesOf (S.toList stay))))
        go at out = \case
          [] -> (at, out)
          (f, ts) : rest
            | S.member f stay || S.member f out || S.member ts here -> go at out rest
            | any open ts || S.size here >= most -> go at (S.insert f out) rest
            | otherwise -> go (M.insert f (S.insert ts here) at) out ([(g, map (substTV (M.fromList (zip (paramsOf f) ts))) us) | (g, us) <- S.toList (usesOf f)] ++ rest)
            where here = M.findWithDefault S.empty f at
    open t = not (null [() | v <- parts t, isOpen v])
    isOpen = \case
      TVar _ -> True
      TMeta _ -> True
      _ -> False
    parts t = t : case t of
      TCon _ ts -> concatMap parts ts
      TFun a b -> parts a ++ parts b
      TApp a b -> parts a ++ parts b
      _ -> []

    typesOf = N.table (M.toList types)
    nameAt f ts = M.findWithDefault f (f, ts) names
    names = M.fromList (concat [zip (map ((,) f) tss) (named f tss) | (f, at) <- M.toList types, let tss = S.toList at])
    -- a name that is taken, as two types may be written the same, has a
    -- number too
    named f = \case
      [_] -> [f]
      tss -> let ns = [f ++ "__" ++ intercalate "_" (map typeTag ts) | ts <- tss]
              in [if n `elem` take i ns || N.has n uses then n ++ "_" ++ show i else n | (i, n) <- zip [0 :: Int ..] ns]
    written b = case N.at (tbName b) typesOf of
      Just tss | not (null (tbParams b)) ->
        [ b {tbName = nameAt (tbName b) ts, tbParams = [], tbType = substTV s (zonk sub (tbType b)), tbBody = rewritten s (tbParams b) (tbBody b)}
        | ts <- S.toList tss, let s = M.fromList (zip (tbParams b) ts) ]
      _ | any ((`N.has` typesOf) . fst) (usesOf (tbName b)) -> [b {tbBody = rewritten M.empty (tbParams b) (tbBody b)}]
        | otherwise -> [b]
    -- at the types given, with the functions it uses at theirs
    rewritten :: M.Map Name Type -> [Name] -> CExpr -> CExpr
    rewritten s own e = calls (if M.null s then e else overTypes (substTV s . zonk sub) e)
      where
        calls = \case
          CVar x ref t | N.has x typesOf -> CVar (nameAt x (map (substTV s) (given own ref))) (Inst [] []) t
          x -> mapParts calls x
