{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}

-- | Local functions that are only called become top-level functions, given
-- what they use from around them as parameters, as GHC's lambda lifting
-- does. A local function is a Go closure: made again each time the code
-- around it runs, and on the heap when it calls itself, since the closure
-- holds the variable that holds it. A top-level function is made once.
--
-- First, a function whose body only makes local functions and cheap values
-- and gives one of the functions, as @eval c s f = go@ with @go@ defined in
-- its @where@, takes the argument that function takes (@eval c s f t = go
-- t@), so that the local function is only called: what is computed again
-- on each call (a variable, a constructor, a field of a value of a type of
-- one constructor) is cheaper than a closure.
--
-- Then, in a @let@ or a row's bindings, a group of mutually recursive
-- functions whose every use, inside the group and out, is a call with all
-- their arguments, is moved to the top. Its free local variables, in a
-- fixed order, come first in each function's parameters and in each call;
-- the type variables are those of the function around it. Binders are made
-- unique first, so that no variable passed at a call can be taken by
-- another of the same name there.
--
-- It runs after inlining, on code where every type is known and no
-- dictionary is left.
module Hago.Lift (liftLocals, floatStatics, uniqueBinders) where

import Control.Monad (foldM, forM, forM_)
import Control.Monad.State.Strict
import Data.Graph (flattenSCC, stronglyConnComp)
import Data.List (nub)
import qualified Data.Map as M
import Data.Maybe (isJust)
import qualified Data.Set as S
import Hago.Core
import qualified Hago.Names as N
import Hago.Parallel (sideBySide)
import Hago.Syntax (Name)
import Hago.Typecheck (primSchemes)

data S = S
  { sNext :: Int             -- ^ the next number for a name, in the binding being lifted
  , sNew :: [TopBind]        -- ^ the functions moved to the top, for the binding being lifted
  , sGlobals :: N.Table ()   -- ^ top-level names, the new ones among them
  }

type M = State S

-- | Every name bound inside a definition made unique, as liftLocals does
-- first: code generation declares each in the Go block it is in, where a
-- name bound twice would be declared twice or taken for the other one.
uniqueBinders :: Program -> Program
uniqueBinders prog = prog {progBinds = [tb {tbBody = evalState (renameBinders fresh (tbBody tb)) (0 :: Int)} | tb <- progBinds prog]}
  where
    fresh x = do
      n <- get
      put (n + 1)
      pure (takeWhile (`notElem` "#%") x ++ "#" ++ show n)

-- | Each definition is done apart from the others, on whichever processor is
-- free. The names of what each moves begin with its own, so that they are
-- the same as those of another only by chance (f' with a local g, and f with
-- a local 'g): then they are done one after the other, each with the names
-- of those before.
liftLocals :: Program -> Program
liftLocals prog
  | S.size (S.fromList moved) == length moved = prog {progBinds = concat apart}
  | otherwise = prog {progBinds = concat (evalState (mapM top (progBinds prog)) s0)}
  where
    apart = sideBySide [sum (map (length . coreRefs . tbBody) bs) `seq` bs | tb <- progBinds prog, let bs = evalState (top tb) s0]
    moved = [tbName b | bs <- apart, b <- drop 1 (reverse bs)]
    s0 = S 0 [] (N.set (map tbName (progBinds prog) ++ M.keys (progForeign prog) ++ M.keys primSchemes))
    top tb0 = do
      let tb = etaExpand prog tb0
      modify (\s -> s {sNext = 0})
      body <- renameBinders fresh (tbBody tb)
      let tb' = widen prog tb {tbBody = body}
      modify (\s -> s {sNew = []})
      body' <- expr tb' (tbBody tb')
      new <- gets sNew
      pure (reverse new ++ [tb' {tbBody = body'}])
    fresh :: Name -> M Name
    fresh x = do
      n <- gets sNext
      modify (\s -> s {sNext = n + 1})
      pure (takeWhile (`notElem` "#%") x ++ "#" ++ show n)

-- | The expression with its liftable local functions moved to the top
-- (recorded in the state), and the calls to them given their variables.
expr :: TopBind -> CExpr -> M CExpr
expr tb = go
  where
    go = \case
      CLet bs b t -> do
        (bs', scope) <- binds tb bs [b]
        let b' = case scope of
              [x] -> x
              _ -> error "lift: the body lost"
        bs'' <- mapM (\(CBind n ty ar x) -> CBind n ty ar <$> go x) bs'
        b'' <- go b'
        pure (if null bs'' then b'' else CLet bs'' b'' t)
      CMatch ss rows t -> CMatch <$> mapM go ss <*> mapM row rows <*> pure t
      CApp f as -> CApp <$> go f <*> mapM go as
      CLam ps r b -> CLam ps r <$> go b
      CIf a b c t -> CIf <$> go a <*> go b <*> go c <*> pure t
      CDelay t x -> CDelay t <$> go x
      CForce x -> CForce <$> go x
      CDo m d r ss -> CDo m d r <$> mapM stmt ss
      e -> pure e
    row (CRow ps bs gs) = do
      let scope = concat [maybe [] pure g ++ [e] | (g, e) <- gs]
      (bs', scope') <- binds tb bs scope
      bs'' <- mapM (\(CBind n ty ar x) -> CBind n ty ar <$> go x) bs'
      gs' <- mapM (\(g, e) -> (,) <$> traverse go g <*> go e) (regroup gs scope')
      pure (CRow ps bs'' gs')
    -- the guards and bodies, back in their places
    regroup [] _ = []
    regroup ((Just _, _) : gs) (g : e : rest) = (Just g, e) : regroup gs rest
    regroup ((Nothing, _) : gs) (e : rest) = (Nothing, e) : regroup gs rest
    regroup _ _ = error "lift: guards lost"
    stmt = \case
      CSBind x t e -> CSBind x t <$> go e
      CSExpr t e -> CSExpr t <$> go e
      CSLet bs -> CSLet <$> mapM (\(CBind n ty ar x) -> CBind n ty ar <$> go x) bs

-- | Of these bindings, the groups of functions that can be moved to the
-- top, moved, and the rest of the bindings and the expressions of their
-- scope with the calls to them rewritten. The groups are taken callees
-- first, so that a group calling one moved before passes on its variables.
binds :: TopBind -> [CBind] -> [CExpr] -> M ([CBind], [CExpr])
binds tb bs0 scope0 = foldM one (bs0, scope0) groups
  where
    names = [n | CBind n _ _ _ <- bs0]
    groups =
      map (map (\(CBind n _ _ _) -> n) . flattenSCC) $
        stronglyConnComp [(b, n, filter (`elem` names) (coreRefs x)) | b@(CBind n _ _ x) <- bs0]
    one (bs, scope) g = do
      globals <- gets sGlobals
      let members = [b | b@(CBind n _ _ _) <- bs, n `elem` g]
          arities = M.fromList [(n, ar) | CBind n _ ar _ <- members]
          everythingIn = [x | CBind _ _ _ x <- bs] ++ scope
          isFunction (CBind _ _ ar x) = ar > 0 && case x of
            CLam ps _ _ -> length ps == ar
            _ -> False
          used = nub [x | CBind _ _ _ b <- members, x <- S.toList (freeVars b), x `notElem` g, not (N.has x globals)]
          typeOf x = case [t | CBind _ _ _ b <- members, CVar y _ t <- exprsIn b, y == x] of
            t : _ -> Just t
            [] -> Nothing
          typed = [(x, t) | x <- used, Just t <- [typeOf x]]
      if length members /= length g || not (all isFunction members) || not (all (saturated arities) everythingIn)
         || length typed /= length used
        then pure (bs, scope)
        else do
          lifted <- forM members $ \(CBind n _ _ _) -> do
            taken <- gets sGlobals
            -- numbered among those of its name in this definition, so that a
            -- change elsewhere leaves it as it was (see Hago.Inline's specialiseOn)
            let base = tbName tb ++ "'" ++ takeWhile (`notElem` "#%") n ++ "'"
                name = firstFree (`N.has` taken) [base ++ show k | k <- [1 :: Int ..]]
            modify (\s -> s {sGlobals = N.add name () taken})
            pure (n, name)
          let liftedOf = M.fromList lifted
              targs = map TVar (tbParams tb)
              passed = [CVar x (Inst [] []) t | (x, t) <- typed]
              call = overExprs $ \case
                CApp (CVar f _ ft) as | Just f' <- M.lookup f liftedOf, length as >= arities M.! f ->
                  CApp (CVar f' (Inst targs []) (foldr (TFun . snd) ft typed)) (passed ++ as)
                e -> e
          forM_ members $ \(CBind n t ar x) -> case call x of
            CLam ps r b -> do
              let tb' = TopBind (liftedOf M.! n) (tbParams tb) [] (foldr (TFun . snd) t typed) (length typed + ar) (CLam (typed ++ ps) r b) False (tbLoc tb)
              b' <- expr tb' (tbBody tb')
              modify (\s -> s {sNew = tb' {tbBody = b'} : sNew s})
            _ -> error "lift: not a function"
          pure ([CBind n t ar (call x) | CBind n t ar x <- bs, n `notElem` g], map call scope)
    -- every occurrence of a function of the group is the head of a call
    -- with all its arguments
    saturated arities e =
      let occurrences = length [() | CVar x _ _ <- exprsIn e, M.member x arities]
          calls = length [() | CApp (CVar x _ _) as <- exprsIn e, Just ar <- [M.lookup x arities], length as >= ar]
       in occurrences == calls

-- | A function whose body makes local functions and cheap values and gives
-- one of the functions takes that function's argument too.
etaExpand :: Program -> TopBind -> TopBind
etaExpand prog tb = widenWith prog tb $ \locals (ps, r) inner -> case inner of
  CVar f ref t | f `elem` locals, TFun a b <- zonk (progSubst prog) r ->
    let q = "eta#" ++ show (length ps) in Just ([(q, a)], b, CApp (CVar f ref t) [CVar q (Inst [] []) a])
  _ -> Nothing

-- | A function that gives a lambda, as @eval names = \\case ...@, takes the
-- lambda's arguments too: a call with all of them makes no closure, and
-- one with less makes the one it made. The names of its binders are
-- unique already, so the arguments keep theirs.
widen :: Program -> TopBind -> TopBind
widen prog tb = widenWith prog tb $ \_ _ inner -> case inner of
  CLam ps r b -> Just (ps, r, b)
  _ -> Nothing

-- | Gives a function the parameters that what is under its cheap bindings
-- takes, as long as there is something that takes them.
widenWith :: Program -> TopBind -> ([Name] -> ([(Name, Type)], Type) -> CExpr -> Maybe ([(Name, Type)], Type, CExpr)) -> TopBind
widenWith prog tb takes = case tbBody tb of
  CLam ps r inner
    | tbArity tb > 0, not (tbShared tb), length ps == tbArity tb
    , Just (qs, b, inner') <- push (takes locals (ps, r)) inner ->
        widenWith prog tb {tbArity = tbArity tb + length qs, tbBody = CLam (ps ++ qs) b inner'} takes
  _ -> tb
  where
    push found = \case
      CLet bs body _ | all cheap bs -> (\(qs, b, body') -> (qs, b, CLet bs body' b)) <$> push found body
      -- a clause's patterns and its where
      CMatch ss [CRow pats bs [(Nothing, body)]] _
        | all irrefutable pats, all cheap bs -> (\(qs, b, body') -> (qs, b, CMatch ss [CRow pats bs [(Nothing, body')]] b)) <$> push found body
      e -> found e
    locals =
      [n | CLet bs _ _ <- exprsIn (tbBody tb), CBind n _ ar _ <- bs, ar > 0]
        ++ [n | CMatch _ rows _ <- exprsIn (tbBody tb), CRow _ bs _ <- rows, CBind n _ ar _ <- bs, ar > 0]
    cheap (CBind _ _ ar x) = ar > 0 || cheapValue x
    cheapValue = \case
      CVar {} -> True
      CLit _ -> True
      CNum {} -> True
      CCon {} -> True
      CApp (CCon {}) as -> all cheapValue as
      -- arithmetic and comparisons that cannot fail
      CApp (CVar p _ _) as | p `elem` cheapPrims -> all cheapValue as
      CMatch [CVar {}] [CRow [p] [] [(Nothing, body)]] _ -> irrefutable p && cheapValue body
      _ -> False
    cheapPrims = ["primAdd", "primSub", "primMul", "primNeg", "primEq", "primNeq", "primLt", "primLe", "primGt", "primGe"]
    -- a pattern that cannot fail: variables under constructors that are
    -- the only ones of their types
    irrefutable = \case
      CPVar _ _ -> True
      CPWild -> True
      CPCon k _ qs
        | Just ci <- M.lookup k (progCons prog), Just di <- M.lookup (ciType ci) (progData prog), length (diCons di) == 1 -> all irrefutable qs
      _ -> False

-- Constants --------------------------------------------------------------------------

-- | A value written out in the code, a constructor applied to literals and
-- to such values (a list of constants, a tuple, a record), at a type with
-- no type variable, is made once, as a top-level value, instead of each
-- time the code around it runs: it is data, so making it once cannot fail
-- or keep more than the code says. A call is not moved, even when
-- everything it is given is constant, since keeping its result for the
-- whole run could keep a long list alive. The same value written twice is
-- one. Each is named after the first definition that has it, and so are the
-- names above numbered in theirs: a change in one definition leaves the Go
-- of the others as it was, which is not compiled again (see 'Hago.Parts').
floatStatics :: Program -> Program
floatStatics prog = prog {progBinds = reverse new ++ binds'}
  where
    (binds', (_, new, _)) = runState (mapM top (zip (progBinds prog) some)) (M.empty, [], error "floatStatics: no definition")
    -- most definitions have none, which is seen on whichever processor is free
    some = sideBySide [tbArity tb > 0 && any (isJust . staticType) (exprsIn (tbBody tb)) | tb <- progBinds prog]
    top (tb, has)
      | not has = pure tb
      | otherwise = modify (\(seen, acc, _) -> (seen, acc, (tb, 1))) >> (\b -> tb {tbBody = b}) <$> go (tbBody tb)
    go :: CExpr -> State (M.Map String Name, [TopBind], (TopBind, Int)) CExpr
    go e
      | Just t <- staticType e = do
          (seen, acc, (tb, k)) <- get
          let key = show e
          case M.lookup key seen of
            Just n -> pure (CVar n (Inst [] []) t)
            Nothing -> do
              let n = "static'" ++ tbName tb ++ "'" ++ show k
              put (M.insert key n seen, TopBind n [] [] t 0 e True (tbLoc tb) : acc, (tb, k + 1))
              pure (CVar n (Inst [] []) t)
      | otherwise = descend e
    descend = \case
      CApp f as -> CApp <$> go f <*> mapM go as
      CLam ps r b -> CLam ps r <$> go b
      CLet bs b t -> CLet <$> mapM bind bs <*> go b <*> pure t
      CMatch ss rows t -> CMatch <$> mapM go ss <*> mapM row rows <*> pure t
      CIf a b c t -> CIf <$> go a <*> go b <*> go c <*> pure t
      CDelay t x -> CDelay t <$> go x
      CForce x -> CForce <$> go x
      CDo m d r ss -> CDo m d r <$> mapM stmt ss
      e -> pure e
    bind (CBind n t ar x) = CBind n t ar <$> go x
    row (CRow ps bs gs) = CRow ps <$> mapM bind bs <*> mapM (\(g, e) -> (,) <$> traverse go g <*> go e) gs
    stmt = \case
      CSBind x t e -> CSBind x t <$> go e
      CSExpr t e -> CSExpr t <$> go e
      CSLet bs -> CSLet <$> mapM bind bs
    -- the type of a constructor applied to constants, if it has no type
    -- variable
    staticType = \case
      e@(CApp (CCon _ _ t) as)
        | length as == arrows t, all constant as
        , let r = zonk (progSubst prog) (snd (splitFun (length as) t)), concrete r, sized e -> Just r
      _ -> Nothing
    constant = \case
      CLit _ -> True
      CNum _ t _ -> concrete (zonk (progSubst prog) t)
      CFrac _ t _ -> concrete (zonk (progSubst prog) t)
      CCon _ _ t -> arrows t == 0
      CApp (CCon _ _ t) as -> length as == arrows t && all constant as
      CDelay _ x -> constant x
      _ -> False
    concrete t = null [() | TVar _ <- everything @Type t] && null [() | TMeta _ <- everything @Type t]
    -- worth a top-level value: more than one constructor with fields
    sized e = length [() | CApp (CCon {}) _ <- exprsIn e] > 1
