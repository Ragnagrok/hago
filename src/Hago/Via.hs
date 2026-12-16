{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE ScopedTypeVariables #-}

-- | @deriving newtype@ and @deriving via@: the instance of a type taken from
-- another that wraps the same.
--
-- > newtype Score = Score Int
-- >   deriving newtype (Num)
-- >   deriving (Semigroup) via (Sum Int)
--
-- Each method is the other type's, with what it takes unwrapped and what it
-- gives wrapped, as the instance written by hand would be: it follows the
-- method's type, going into functions, tuples, functors and types with
-- visible constructors. Nothing here knows how a type is represented (GHC's
-- needs coerce and roles for that). It costs nothing, since after
-- specialisation a type with one strict field is erased, and where that
-- makes the method's two types the same the wrapping is left out
-- ('rewrapName', see "Hago.Newtype").
module Hago.Via (Shapes, shapesOf, wrappedType, takesMore, inferContexts, viaMethods) where

import Control.Monad
import Control.Monad.Except (catchError)
import Control.Monad.State (gets, modify)
import Data.List (nub, sortOn)
import qualified Data.Map as M
import Data.Maybe (fromMaybe, isJust, isNothing, listToMaybe)
import qualified Data.Set as S
import Hago.Core
import Hago.Syntax (Loc, Name, tupleArity, unqual)
import Hago.TcMonad

-- | The constructors of each type, in order, of the types whose
-- constructors can be seen from the module.
newtype Shapes = Shapes (M.Map Name [(Name, ConInfo)])

shapesOf :: S.Set Name -> M.Map Name ConInfo -> Shapes
shapesOf visible cons = Shapes (M.map (sortOn (ciTag . snd)) (M.fromListWith (++) [(ciType ci, [(k, ci)]) | (k, ci) <- M.toList cons, seen (ciType ci)]))
  where seen t = S.member t visible || isJust (tupleArity t)

-- | The constructor and the field of a type of one constructor with one
-- strict field, a newtype or not, at these arguments.
wrapper :: Shapes -> Name -> [Type] -> Maybe (Name, Type)
wrapper (Shapes cons) n args = case M.lookup n cons of
  Just [(k, ci)] | [(False, t)] <- ciFields ci, null (ciExists ci), length args == length (ciParams ci) ->
    Just (k, norm (substTV (M.fromList (zip (ciParams ci) args)) t))
  _ -> Nothing

-- | The type that a type applied to these arguments wraps. With fewer
-- arguments than it has, as a class of type constructors asks for, it is
-- what is left without the last ones: StateT Int IO for a newtype App a =
-- App (StateT Int IO a).
wrappedType :: Shapes -> Name -> [Type] -> TC Type
wrappedType shapes@(Shapes cons) n args = case M.lookup n cons of
  Nothing -> throw ("the constructors of " ++ unqual n ++ " are not visible here, so what it wraps is not either")
  Just [(_, ci)] | [(False, _)] <- ciFields ci, null (ciExists ci) -> do
    -- named apart from the variables of the arguments
    let more = [TVar ('%' : p) | p <- drop (length args) (ciParams ci)]
    maybe (throw "internal: wrappedType") (\(_, t) -> dropArgs (reverse more) t) (wrapper shapes n (args ++ more))
  Just _ -> throw ("deriving newtype takes the instance of the type that " ++ unqual n ++ " wraps, so " ++ unqual n
    ++ " must have one constructor with one field that is not Lazy, as a newtype or as data")
  where
    dropArgs vs t = case vs of
      [] -> pure t
      v : rest -> case t of
        TCon c ts@(_ : _) | last ts == v, free v (init ts) -> dropArgs rest (TCon c (init ts))
        TFun a b | b == v, free v [a] -> dropArgs rest (TCon "->" [a])
        TApp f b | b == v, free v [f] -> dropArgs rest f
        _ -> throw ("the class is over type constructors, so the type that " ++ unqual n ++ " wraps must end in its last parameter, as StateT Int IO a does, and "
          ++ filter (/= '%') (pretty t) ++ " does not: write the instance")
    free v ts = v `notElem` map TVar (concatMap tyVarsOf ts)

-- | How many arguments a type still takes, as far as its constructor says.
takesMore :: Env -> Type -> Maybe Int
takesMore env = \case
  TCon c ts -> subtract (length ts) <$> M.lookup c (envTypes env)
  TFun _ _ -> Just 0
  _ -> Nothing

-- Contexts ------------------------------------------------------------------------

-- | The contexts of the instances of deriving clauses, which do not write
-- them: what the instance each takes asks of type variables, Monad m for
-- Monad (StateT Int m), and what the superclasses at the new type do. One
-- can ask for another of them, so from none on, until nothing changes. Each
-- is given with its name, where it is, the instance it takes, its
-- superclasses and what to call it in an error.
inferContexts :: Env -> [(Name, Maybe Loc, Pred, [Pred], String)] -> TC (M.Map Name [Pred])
inferContexts env wanted = go (50 :: Int) (M.fromList [(i, []) | (i, _, _, _, _) <- wanted])
  where
    go n ctxs = do
      let given = env {envInsts = M.map (\ih -> maybe ih (\ctx -> ih {ihCtx = ctx}) (M.lookup (ihId ih) ctxs)) (envInsts env)}
      ctxs' <- fmap M.fromList . forM wanted $ \(i, l, p, supers, made) -> atLoc l $ do
        ps <- reduce given made p
        -- a superclass it has no instance of is an error later, as in any
        -- instance
        more <- forM supers $ \s -> reduce given made s `catchError` \_ -> pure []
        pure (i, withoutImplied env (nub (ps ++ concat more)))
      if ctxs' == ctxs || n == 0 then pure ctxs' else go (n - 1) ctxs'

-- | Without the constraints that others imply: Functor m next to Monad m.
withoutImplied :: Env -> [Pred] -> [Pred]
withoutImplied env ps = [p | p <- ps, p `notElem` concat [drop 1 (map fst (withSupers env [(q, DParam "")])) | q <- ps, q /= p]]

-- | What the instance taken (top) asks of type variables, through the
-- instances it needs in turn, for the one made of it.
reduce :: Env -> String -> Pred -> TC [Pred]
reduce env made top = go (50 :: Int) top
  where
    go fuel p = case keyOf env p of
      TVar _ -> pure [p]
      TApp _ _ -> cannot ("it would need " ++ showPred p ++ ", and a constraint can only be on a type variable: write the instance")
      _ | fuel == 0 -> cannot ("the instances that " ++ showPred top ++ " needs never end: write the instance")
      _ -> case candidates env p of
        [ih] -> do
          s <- instanceFor env ih p
          fmap concat . forM (ihCtx ih) $ \(IsIn c ts) -> mapM (zonkT . substT s) ts >>= go (fuel - 1) . IsIn c
        []
          | p == top -> cannot ("there is no instance " ++ showPred top ++ " to take it from")
          | otherwise -> cannot ("the instance " ++ showPred top ++ ", which it would be taken from, needs " ++ showPred p ++ ", which is not an instance")
        _ -> cannot ("several instances could be " ++ showPred p ++ ", which it needs: write it alone, with its types and its context, as deriving newtype instance ... (or via)")
    cannot why = throw ("cannot derive " ++ made ++ ": " ++ why)

-- Methods -------------------------------------------------------------------------

-- | The methods of an instance, from those of the class at another type in
-- the place of the one that chooses the instance.
viaMethods :: Shapes -> Env -> ClassInfo -> InstHead -> Name -> Type -> TC [(Name, Maybe CExpr)]
viaMethods shapes env ci ih c via = forM (clsMethods ci) $ \(m, sc) -> do
  let heads = ihHead ih
      (before, after) = splitAt (clsKey ci) heads
      others = before ++ via : drop 1 after
      n = length (clsVars ci)
      Forall mvs mps mt = methodFor (ihVars ih) n sc
      own = drop n mvs
      given = drop 1 mps
      at hs = norm (substT (M.fromList (zip (clsVars ci) hs)) mt)
      (from, to) = (at others, at heads)
      envG = withGivens env (ihCtx ih ++ given)
      signature = "\n\n    " ++ methodName m ++ " :: " ++ contextText id given ++ pretty to ++ "\n\n"
      cannot why = throw (methodName m ++ " cannot be taken from another type's instance. Here it is" ++ signature ++ why)
  when (or [v `elem` clsVars ci | IsIn _ ts <- given, v <- concatMap tyVarsOf ts]) $
    cannot "and its own context speaks of the class's type: write the instance."
  d <- newHole (IsIn c others)
  let method = CVar m (Inst (others ++ map TVar own) (d : map (DParam . dictName) given)) from
      k = arrows to
      (ps, r) = splitFun k to
      (qs, s) = splitFun k from
  names <- mapM (const (uniq "a")) ps
  let args = [CVar x (Inst [] []) p | (x, p) <- zip names ps]
      call as = if null as then method else CApp method as
      key = case ihHead ih !! clsKey ci of
        TCon t _ -> t
        _ -> ""
      conv a b e = convert shapes envG a b e >>= either (cannot . stuckText c key) pure
  inner <- call <$> sequence [conv p q a | (p, q, a) <- zip3 ps qs args]
  wrapped <- conv s r inner
  _ <- solve envG M.empty
  let body = CApp (CVar rewrapName (Inst [from, to] []) (TFun r (TFun r r))) [wrapped, call args]
  pure (m, Just (if k == 0 then body else CLam (zip names ps) r body))
  where
    methodName m = let u = unqual m in if all (`elem` ("!#$%&*+./<=>?@\\^|-~:" :: String)) u then "(" ++ u ++ ")" else u

-- | Where a conversion stops: the two types that cannot be made of each
-- other.
data Stuck = Stuck Type Type

-- | Why, saying what has the type of the instance (key) inside it.
stuckText :: Name -> Name -> Stuck -> String
stuckText c0 key (Stuck a b) = case ours of
  TApp f _ -> "which has " ++ pretty ours ++ ", and " ++ pretty f ++ " can be any type constructor: nothing can wrap what is inside it. " ++ instead
  TCon c ts@(_ : _) | not (null (holds ts)) -> "which has " ++ pretty ours ++ ", and what is inside " ++ unqual c
    ++ " cannot be wrapped: it has no instance of Functor over it, nor constructors visible here that do not go back to it. " ++ instead
  _ -> "and " ++ pretty a ++ " and " ++ pretty b ++ " do not wrap the same type, as far as the constructors visible here say."
  where
    instead
      | c0 == "Traversable" = "Use deriving (Traversable), which writes it from the constructors."
      | otherwise = "Write the instance."
    ours = fromMaybe a (listToMaybe [t | t <- [a, b], not (null (holds [t]))])
    holds ts = filter (== key) (concatMap names ts)
    names = \case
      TCon c ts -> c : concatMap names ts
      TFun x y -> names x ++ names y
      TApp x y -> names x ++ names y
      _ -> []

-- | An expression of a type as one of another that wraps the same: where
-- they differ, it is wrapped and unwrapped, inside functions, tuples,
-- functors and types whose constructors are visible.
convert :: Shapes -> Env -> Type -> Type -> CExpr -> TC (Either Stuck CExpr)
convert shapes@(Shapes cons) env = go []
  where
    go :: [(Type, Type)] -> Type -> Type -> CExpr -> TC (Either Stuck CExpr)
    go seen from to e
      | from == to = pure (Right e)
      -- a type that goes back to itself has no end
      | (from, to) `elem` seen = pure (Left (Stuck from to))
      | otherwise = firstOf (Stuck from to)
          [ named e from to (\x -> unwrapped (take i down) x >>= \u -> fmap (wrapAll (reverse (take j up))) <$> alike ((from, to) : seen) a b u)
          | (i, j, a, b) <- sortOn (\(i, j, _, _) -> i + j)
              [(i, j, a, b) | (i, a) <- zip [0 ..] (from : map (\(_, _, t) -> t) down), (j, b) <- zip [0 ..] (to : map (\(_, _, t) -> t) up), sameHead a b] ]
      where
        down = layers [] from
        up = layers [] to

    -- the wrappers a type is made of, from the outside in: the type, its
    -- constructor and what it wraps (some of one that goes back to itself)
    layers seen t = case t of
      TCon n ts | often n seen < 5, Just (k, u) <- wrapper shapes n ts -> (t, k, u) : layers (n : seen) u
      _ -> []
    often n = length . filter (== n)
    wrapAll ls e = foldl (\x (t, k, u) -> CApp (CCon k (argsOf t) (TFun u t)) [x]) e ls
    unwrapped ls e = foldM (\x (t, k, u) -> do
      v <- uniq "w"
      pure (CMatch [x] [CRow [CPCon k (argsOf t) [CPVar v u]] [] [(Nothing, var v u)]] u)) e ls
    argsOf = \case
      TCon _ ts -> ts
      _ -> []

    sameHead a b = case (a, b) of
      (TCon c ts, TCon d us) -> a == b || (c == d && length ts == length us && not (null ts))
      (TFun _ _, TFun _ _) -> True
      _ -> a == b

    -- two types of the same shape on the outside, whose parts differ
    alike seen a b e
      | a == b = pure (Right e)
      | otherwise = case (a, b) of
          (TFun p r, TFun q s) -> do
            x <- uniq "a"
            arg <- go seen q p (var x q)
            body <- either (pure . Left) (\y -> go seen r s (CApp e [y])) arg
            pure (CLam [(x, q)] s <$> body)
          (TCon "Lazy" [p], TCon "Lazy" [q]) -> fmap (CDelay q) <$> go seen p q (CForce e)
          -- inside itself, the one outside is the one to speak of
          (TCon c ts@(_ : _), TCon _ us@(_ : _)) -> firstOf (last (Stuck a b : [Stuck p q | (p@(TCon n _), q) <- seen, n == c])) $
            [ mapped seen c (init ts) (last ts) (last us) e
            | init ts == init us, isNothing (tupleArity c), not (null (candidates env (IsIn "Functor" [TCon c (init ts)]))) ]
              ++ [rebuilt seen c ts us a b e | M.member c cons, not (wraps c ts)
              -- nor does one that goes to larger types of itself, as the
              -- Perfect (a, a) in a Perfect a
              , often c [n | (TCon n _, _) <- seen] < 5 ]
          _ -> pure (Left (Stuck a b))
    wraps c ts = isJust (wrapper shapes c ts)

    mapped seen c ts p q e = do
      x <- uniq "x"
      f <- go seen p q (var x p)
      case (f, M.lookup "fmap" (envVars env)) of
        (Left s, _) -> pure (Left s)
        (_, Nothing) -> pure (Left (Stuck p q))
        (Right body, Just (sc, _)) -> do
          (t, targs, ds) <- instantiate sc
          let a = TCon c (ts ++ [p])
              b = TCon c (ts ++ [q])
          unify t (TFun (TFun p q) (TFun a b))
          pure (Right (CApp (CVar "fmap" (Inst targs ds) t) [CLam [(x, p)] q body, e]))

    -- each constructor made again, with its fields converted
    rebuilt seen c ts us a b e = do
      rows <- forM (M.findWithDefault [] c cons) $ \(k, ci) -> do
        let fieldsAt as = [(if lz then tLazy else id) (norm (substTV (M.fromList (zip (ciParams ci) as)) t)) | (lz, t) <- ciFields ci]
            (fs, gs) = (fieldsAt ts, fieldsAt us)
        xs <- mapM (const (uniq "f")) fs
        new <- if null (ciExists ci) then sequence <$> sequence [go seen f g (var x f) | (x, f, g) <- zip3 xs fs gs] else pure (Left (Stuck a b))
        let made as = if null as then CCon k us b else CApp (CCon k us (foldr TFun b gs)) as
        pure ((\as -> CRow [CPCon k ts [CPVar x f | (x, f) <- zip xs fs]] [] [(Nothing, made as)]) <$> new)
      pure ((\rs -> CMatch [e] rs b) <$> sequence rows)

    var x = CVar x (Inst [] [])

    -- computed once, whatever is made of it
    named e t r k = case e of
      CVar {} -> k e
      _ -> do
        x <- uniq "v"
        fmap (\body -> CLet [CBind x t 0 e] body r) <$> k (var x t)

    -- the first that works, with nothing left of the ones that did not; if
    -- none does, where the innermost type of the first stopped
    firstOf :: Stuck -> [TC (Either Stuck CExpr)] -> TC (Either Stuck CExpr)
    firstOf stuck = \case
      [] -> pure (Left stuck)
      act : rest -> do
        before <- gets (\s -> (stWanted s, stSub s))
        r <- act `catchError` \(_ :: TcErr) -> pure (Left stuck)
        case r of
          Right x -> pure (Right x)
          Left s -> do
            modify (\st -> st {stWanted = fst before, stSub = snd before})
            if null rest then pure (Left s) else firstOf s rest >>= \case
              Right x -> pure (Right x)
              Left _ -> pure (Left s)
