-- | Makes a well-typed Hago program from a seed: data types with
-- parameters, of a higher kind too, classes over types and over type
-- constructors, instances, functions with constraints, recursion that ends,
-- and a main that prints. The names of type variables come from a few
-- letters, so that they clash, and the program has no infinite loop and no
-- partial function: whatever goes wrong is Hago's fault, or this file's.
module Gen (program, G (..), St (..), none, orElse, upTo, between, chance, pick, shuffle) where

import Control.Monad
import Data.Bits
import Data.Char (isUpper)
import Data.List
import qualified Data.Map as M
import Data.Maybe
import Data.Word
import Types

-- The generator ------------------------------------------------------------------------

data St = St {stSeed :: Word64, stNext :: Int, stFuel :: Int}

-- | Failing keeps the seed moving, so that trying again tries something else.
newtype G a = G {runG :: St -> (St, Maybe a)}

instance Functor G where fmap = liftM
instance Applicative G where { pure a = G (\s -> (s, Just a)); (<*>) = ap }
instance Monad G where
  G m >>= k = G $ \s -> case m s of
    (s', Nothing) -> (s', Nothing)
    (s', Just a) -> runG (k a) s'

none :: G a
none = G (\s -> (s, Nothing))

orElse :: G a -> G a -> G a
orElse (G a) (G b) = G $ \s -> case a s of
  (s', Nothing) -> b s'
  r -> r

try' :: G a -> G (Maybe a)
try' g = fmap Just g `orElse` pure Nothing

upTo :: Int -> G Int
upTo n = G $ \s ->
  let z0 = stSeed s + 0x9e3779b97f4a7c15
      z1 = (z0 `xor` (z0 `shiftR` 30)) * 0xbf58476d1ce4e5b9
      z2 = (z1 `xor` (z1 `shiftR` 27)) * 0x94d049bb133111eb
      r = z2 `xor` (z2 `shiftR` 31)
   in (s {stSeed = z0}, Just (fromIntegral (r `mod` fromIntegral (max 1 n))))

between :: Int -> Int -> G Int
between a b = (a +) <$> upTo (b - a + 1)

chance :: Int -> G Bool
chance p = (< p) <$> upTo 100

pick :: [a] -> G a
pick [] = none
pick xs = (xs !!) <$> upTo (length xs)

shuffle :: [a] -> G [a]
shuffle xs = map snd . sortOn fst <$> mapM (\x -> do { k <- upTo 1000000; pure (k, x) }) xs

fresh :: String -> G String
fresh p = G (\s -> (s {stNext = stNext s + 1}, Just (p ++ show (stNext s))))

-- | Work left for the search of one expression.
spend :: G ()
spend = G (\s -> if stFuel s <= 0 then (s, Nothing) else (s {stFuel = stFuel s - 1}, Just ()))

withFuel :: Int -> G a -> G a
withFuel n (G g) = G (\s -> let (s', r) = g s {stFuel = n} in (s' {stFuel = stFuel s}, r))

-- | The first of a few that works, in a random order.
firstOf :: Int -> [G a] -> G a
firstOf n gs = shuffle gs >>= foldr orElse none . take n

-- What is in scope ---------------------------------------------------------------------

data Env = Env
  { eData :: M.Map String ([(String, Bool)], [(String, [(Bool, Ty)])], [String])
  , eFuns :: [(String, Sch)]                              -- ^ top-level functions and constructors
  , eClasses :: [(String, Bool, [(String, Sch)])]         -- ^ whether over type constructors
  , eInsts :: [(String, [(String, Ty)], Ty)]
  , eGiven :: [(String, Ty)]
  , eVars :: [(E, Ty)]                                    -- ^ local variables, and calls that count as one
  , eTvs :: [(String, Bool)]
  , eBare :: [String]                                     -- ^ functions that take no type arguments
  }

supers :: String -> [String]
supers c = case c of
  "Ord" -> ["Ord", "Eq"]
  "Monad" -> ["Monad", "Applicative", "Functor"]
  "Applicative" -> ["Applicative", "Functor"]
  "Traversable" -> ["Traversable", "Functor", "Foldable"]
  _ -> [c]

-- | Whether an instance is there.
has :: Env -> (String, Ty) -> Bool
has env (c, t)
  | any (\(d, u) -> u == t && c `elem` supers d) (eGiven env) = True
  | otherwise = builtin || any user (eInsts env)
  where
    user (d, ctx, h) = c `elem` supers d && maybe False (\s -> all (\(k, u) -> has env (k, apply s u)) ctx) (match h t M.empty)
    builtin = case t of
      T k ts
        | c `elem` ["Show", "Eq", "Ord"] -> case k of
            _ | k `elem` ["Int", "Bool", "Char", "String", "()"] -> True
            _ | k `elem` ["[]", "Maybe", "Either", "(,)"] -> all (\u -> has env (c, u)) ts
            _ -> derived
        | c `elem` ["Semigroup", "Monoid"] -> k `elem` ["[]", "String"] && (k == "String" || length ts == 1)
        | c `elem` ["Functor", "Applicative", "Monad"], (k, length ts) `elem` [("[]", 0), ("Maybe", 0), ("Either", 1), ("IO", 0)] -> True
        | c `elem` ["Foldable", "Traversable"], (k, length ts) `elem` [("[]", 0), ("Maybe", 0)] -> True
        | c `elem` ["Functor", "Foldable", "Traversable"] -> case M.lookup k (eData env) of
            Just (ps, _, ds) -> length ts == length ps - 1 && c `elem` ds
            Nothing -> False
        | otherwise -> False
        where
          derived = case M.lookup k (eData env) of
            Just (ps, _, ds) -> c `elem` ds && length ts == length ps && not (any snd ps) && all (\u -> has env (c, u)) ts
            Nothing -> False
      _ -> False

-- Types --------------------------------------------------------------------------------

-- | A type in scope; shown says it has to have Show.
genTy :: Env -> Bool -> Int -> G Ty
genTy env shown n
  | n <= 0 = base
  | otherwise = join (pick ([base, base, list <$> sub, may <$> sub, pair <$> sub <*> sub, (\a b -> T "Either" [a, b]) <$> sub <*> sub]
      ++ [(:->) <$> genTy env False (n - 1) <*> sub | not shown]
      ++ replicate 4 user)) >>= \t -> if shown && not (has env ("Show", t)) then base else pure t
  where
    sub = genTy env shown (n - 1)
    base = pick ([int, int, bool, char, str] ++ [V v | (v, False) <- eTvs env, not shown || has env ("Show", V v)])
    user = do
      (k, (ps, _, _)) <- pick (M.toList (eData env)) `orElse` pure ("", ([], [], []))
      if k == "" then base else T k <$> mapM (\(_, hk) -> if hk then genHk env (n - 1) else sub) ps

-- | A type constructor of one argument.
genHk :: Env -> Int -> G Ty
genHk env n = do
  users <- pure [(k, ps) | (k, (ps, _, _)) <- M.toList (eData env), not (null ps), not (snd (last ps))]
  join (pick ([pure (T "Maybe" []), pure (T "[]" []), (\a -> T "Either" [a]) <$> genTy env True (min 1 (n - 1))]
    ++ [pure (V v) | (v, True) <- eTvs env]
    ++ [T k <$> mapM (\(_, hk) -> if hk then genHk env (n - 1) else genTy env True (min 1 (n - 1))) (init ps) | n > 0, (k, ps) <- users]))

-- Expressions --------------------------------------------------------------------------

v' :: String -> Ty -> E
v' x t = E t (Var x)

ann :: E -> E
ann e@(E t n) = case n of
  Ann _ -> e
  _ | closed t -> E t (Ann e)
  _ -> e

genE :: Env -> Int -> Ty -> G E
genE env n t = spend >> (if n <= 0 then firstOf 8 (map pure vars) `orElse` small `orElse` firstOf 4 calls
                         else join (pick' [(3, varsOr), (5, firstOf 3 calls `orElse` small), (3, small), (2, cases), (1, ifs), (1, lets), (1, ops)]) `orElse` small `orElse` firstOf 8 (map pure vars) `orElse` firstOf 10 calls)
  where
    pick' ws = pick (concat [replicate w g | (w, g) <- ws])
    sub = genE env (n - 1)
    vars = [e | (e, u) <- eVars env, u == t]
    varsOr = firstOf 4 (map pure vars) `orElse` firstOf 3 calls `orElse` small
    -- a function given enough arguments to be of the type
    calls =
      [ call (v' f u) (Sch ctx u) k
      -- foldr's step takes a Lazy, which only a function given to it can be without
      | (f, Sch ctx u) <- eFuns env, k <- [(if f == "foldr" then 1 else 0) .. length (fst (args u))], k > 0 || not (null (tvs u)) || u == t
      , isJust (match (after k u) t M.empty) ]
      ++ concat [replicate 3 (local e u k) | (e, u) <- eVars env, k <- [1 .. length (fst (args u))], after k u == t]
    after k u = let (as, r) = args u in foldr (:->) r (drop k as)
    local e u k = E t . App e <$> mapM sub (take k (fst (args u)))
    call f (Sch ctx u0) k = do
      tag <- fresh "'"
      let ren = M.fromList [(x, V (x ++ tag)) | x <- tvs u0]
          u = apply ren u0
          hks = nub [g | A g _ <- universe u]
      s0 <- maybe none pure (match (after k u) t M.empty)
      s <- foldM (\s x -> if M.member x s then pure s else do
        y <- if x `elem` hks then genHk env 1 else genTy env (n <= 2) 1
        pure (M.insert x y s)) s0 (tvs u)
      unless (all (\(c, x) -> has env (c, apply s (apply ren x))) ctx) none
      as <- mapM (sub . apply s) (take k (fst (args u)))
      -- sometimes with its type arguments, in the order of its signature or,
      -- for a constructor, of its type's parameters; those with a variable
      -- of the function around are left to infer, as GHC has it in scope
      -- only with a forall
      typed <- chance (if nameOf f `elem` eBare env then 0 else 15)
      let order = if any isUpper (take 1 (nameOf f)) then tvs (snd (args u0)) else nub (concatMap (tvs . snd) ctx ++ tvs u0)
          given = [maybe "_" (\a -> if closed a then showTy a else "_") (M.lookup (x ++ tag) s) | x <- order]
          f' = if typed && not (null order) then retag (\x -> "(" ++ unwords (x : map ('@' :) given) ++ ")") f else f
          e = if k == 0 then E t (nodeOf f') else E t (App (nodeT f' (apply s u)) as)
          loose = any (`notElem` concatMap tvs (take k (fst (args u)))) (tvs u)
      -- nothing but what is around it says its type, which may not
      when (loose && not (closed t) && not (null ctx)) none
      pure (if loose then ann e else e)
    nodeOf (E _ x) = x
    nameOf e = case nodeOf e of { Var x -> x; _ -> "" }
    retag g e@(E u x) = case x of { Var y -> E u (Var (g y)); _ -> e }
    nodeT (E _ x) u = E u x
    -- the type's own shape
    small = case t of
      T "Int" [] -> do { k <- between (-3) 9; pure (ann (E t (Lit (if k < 0 then "(" ++ show k ++ ")" else show k)))) }
      T "Bool" [] -> E t . Var <$> pick ["True", "False"]
      T "Char" [] -> E t . Lit . show <$> pick "abcxyz"
      T "String" [] -> E t . Lit . show <$> pick ["", "a", "bc", "x y"]
      T "()" [] -> pure (E t (Var "()"))
      T "(,)" [a, b] -> (\x y -> E t (Tup x y)) <$> sub a <*> sub b
      T "[]" [a] -> do
        k <- if n <= 0 then pure 0 else upTo 3
        ann . E t . Lst <$> replicateM k (sub a)
      T "IO" [a] -> (\x -> E t (App (v' "pure" (a :-> t)) [x])) <$> sub a
      T k ts | Just cs <- constructors env k ts -> do
        let ok = if n <= 0 then filter (all (not . mentions k . snd) . snd) cs else cs
        firstOf 6 [ do { es <- mapM (sub . snd) fs; pure (ann (if null es then E t (Var c) else E t (App (v' c (foldr (:->) t (map snd fs))) es))) } | (c, fs) <- if null ok then cs else ok ]
      _ :-> _ -> do
        let (as, r) = args t
        k <- between 1 (length as)
        xs <- replicateM k (fresh "x")
        let ps = take k as
        b <- genE (bindAll (zip xs ps) env) (n - 1) (foldr (:->) r (drop k as))
        pure (E t (Lam xs b))
      _ -> none
    cases = do
      (s, u) <- scrutinee
      (ps, _) <- patterns u
      as <- forM ps $ \(p, bs) -> (,) p <$> genE (bindAll bs env) (n - 1) t
      pure (E t (Case s as))
    scrutinee = do
      let known = [(e, u) | (e, u) <- eVars env, matchable u]
      firstOf 2 (map pure known) `orElse` (do { u <- genTy env True 1; e <- genE env (min 1 (n - 1)) u; pure (ann e, u) })
    matchable u = case u of
      T k ts -> k `elem` ["Int", "Bool", "(,)"] || isJust (constructors env k ts)
      _ -> False
    patterns u = case u of
      T "Int" [] -> do { k <- upTo 4; x <- fresh "x"; two <- chance 25; pure ([(if two then POr [PLit (show k), PLit (show (k + 2))] else PLit (show k), []), (PVar x, [(x, u)])], ()) }
      T "Bool" [] -> pure ([(PCon "True" [], []), (PCon "False" [], [])], ())
      T "(,)" [a, b] -> do { x <- fresh "x"; y <- fresh "x"; pure ([(PTup (PVar x) (PVar y), [(x, a), (y, b)])], ()) }
      T k ts | Just cs <- constructors env k ts -> do
        rows <- forM cs $ \(c, fs) -> do { xs <- mapM (const (fresh "x")) fs; pure (PCon c (map PVar xs), zip xs (map snd fs)) }
        together <- chance 25
        lastWild <- chance 25
        pure (case rows of
          -- two of them, which bind nothing, for one branch
          (PCon c xs, _) : (PCon d ys, _) : more | together -> (POr [PCon c (map (const PWild) xs), PCon d (map (const PWild) ys)], []) : more
          _ | lastWild && length rows > 1 -> init rows ++ [(PWild, [])]
          _ -> rows, ())
      _ -> do { x <- fresh "x"; pure ([(PVar x, [(x, u)])], ()) }
    ifs = (\c a b -> E t (If c a b)) <$> sub bool <*> sub t <*> sub t
    lets = do
      fn <- chance 60
      x <- fresh "h"
      if fn
        then do
          a <- genTy env False 1
          r <- genTy env False 1
          y <- fresh "x"
          rec' <- chance 40
          if rec'
            then do
              k <- fresh "n"
              let ft = int :-> a :-> r
                  self = \e' -> E r (App (v' x ft) [E int (Op "-" (v' k int) (E int (Lit "1"))), e'])
              z <- genE env (n - 2) r
              e' <- genE (bindAll [(y, a)] env) 1 a
              b <- genE ((bindAll [(k, int), (y, a)] env) {eVars = [(self e', r), (v' k int, int), (v' y a, a)] ++ eVars env}) (n - 1) r
              body <- genE (bindAll [(x, ft)] env) (n - 1) t
              m <- between 0 4
              let start = E (a :-> r) (App (v' x ft) [E int (Lit (show m))])
              b' <- genE env {eVars = (start, a :-> r) : eVars env} (n - 1) t
              _ <- pure body
              pure (E t (Let [B x (sig ft) [k, y] (E r (If (E bool (Op "<=" (v' k int) (E int (Lit "0")))) z b))] b'))
            else do
              b <- genE (bindAll [(y, a)] env) (n - 1) r
              e <- genE (bindAll [(x, a :-> r)] env) (n - 1) t
              pure (E t (Let [B x (sig (a :-> r)) [y] b] e))
        else do
          u <- genTy env False 1
          b <- sub u
          e <- genE (bindAll [(x, u)] env) (n - 1) t
          pure (E t (Let [B x Nothing [] b] e))
    sig u = if closed u then Just (mono u) else Nothing
    ops = case t of
      T "Int" [] -> do { o <- pick ["+", "-", "*"]; (\a b -> E t (Op o a b)) <$> sub t <*> sub t }
      T "Bool" [] -> do
        lg <- chance 40
        if lg then do { o <- pick ["&&", "||"]; (\a b -> E t (Op o a b)) <$> sub t <*> sub t } else do
          u <- genTy env True 1
          o <- pick (["==" | has env ("Eq", u)] ++ ["<" | has env ("Ord", u)])
          (\a b -> E t (Op o (ann a) b)) <$> sub u <*> sub u
      T k _ | k `elem` ["[]", "String"] -> (\a b -> E t (Op "++" a b)) <$> sub t <*> sub t
      T k ts@(_ : _) | applicable k, has env ("Monad", T k (init ts)) -> do
        m <- between 1 2
        let go 0 env' = (,) [] <$> genE env' (n - 1) t
            go j env' = do
              u <- genTy env True 1
              x <- fresh "x"
              e <- genE env' (n - 1) (T k (init ts ++ [u]))
              (ss, r) <- go (j - 1 :: Int) (bindAll [(x, u)] env')
              pure ((Just x, ann e) : ss, r)
        uncurry (\ss r -> E t (Do ss r)) <$> go m env
      (_ :-> b) | (a :-> _) <- t -> do
        m <- genTy env True 1
        (\f g -> E t (Op "." f g)) <$> sub (m :-> b) <*> sub (a :-> m)
      _ -> none

universe :: Ty -> [Ty]
universe t = t : case t of
  T _ ts -> concatMap universe ts
  a :-> b -> universe a ++ universe b
  A _ x -> universe x
  _ -> []

mentions :: String -> Ty -> Bool
mentions k t = not (null [() | T c _ <- universe t, c == k])

bindAll :: [(String, Ty)] -> Env -> Env
bindAll bs env = env {eVars = [(v' x t, t) | (x, t) <- bs] ++ eVars env}

constructors :: Env -> String -> [Ty] -> Maybe [(String, [(Bool, Ty)])]
constructors env k ts = case k of
  "Maybe" | [a] <- ts -> Just [("Nothing", []), ("Just", [(False, a)])]
  "Either" | [a, b] <- ts -> Just [("Left", [(False, a)]), ("Right", [(False, b)])]
  "[]" | [a] <- ts -> Just [("[]", []), (":", [(False, a), (True, list a)])]
  _ -> do
    (ps, cs, _) <- M.lookup k (eData env)
    guard (length ps == length ts)
    let s = M.fromList (zip (map fst ps) ts)
    pure [(c, [(lz, apply s t) | (lz, t) <- fs]) | (c, fs) <- cs]

-- Declarations -------------------------------------------------------------------------

letters, hkLetters :: [String]
letters = ["a", "b", "c", "e", "r", "s"]
hkLetters = ["f", "g", "m", "t"]

genData :: Env -> G (Env, D)
genData env = do
  hk <- chance 30
  k <- between (if hk then 0 else 1) 3
  ps0 <- map (\x -> (x, False)) . take k <$> shuffle letters
  h <- pick hkLetters
  hkLast <- chance 40
  name <- fresh (if hk then (if hkLast then "HL" else "H") else "D")
  let ps = if not hk then ps0 else if hkLast then ps0 ++ [(h, True)] else (h, True) : ps0
      name' = if hk && null ps0 && not hkLast then "HL" ++ drop 1 name else name
      self = T name' [V p | (p, _) <- ps]
  nt <- chance 15
  nc <- if nt then pure 1 else between 1 3
  cs <- forM [1 .. nc] $ \i -> do
    c <- fresh "K"
    nf <- if nt then pure 1 else if i == 1 then between 0 2 else between 0 3
    fs <- replicateM nf (field env {eTvs = ps} (if i == 1 then Nothing else Just self) (if hk then Just h else Nothing))
    -- its kind is what its fields do with it, so one does
    g <- A h <$> inner env {eTvs = ps}
    pure (c, if hk && i == 1 then take (if nt then 0 else 1) fs ++ [(False, g)] else fs)
  let fieldTys = map snd (concatMap snd cs)
      noFun = null [() | t <- fieldTys, _ :-> _ <- universe t]
      envD = env {eGiven = [(c, V p) | c <- ["Show", "Eq", "Ord"], (p, _) <- ps], eData = M.insert name' (ps, cs, ["Show", "Eq", "Ord"]) (eData env)}
      ok c = not hk && noFun && all (\t -> has envD (c, t)) fieldTys
      base = ["Show" | ok "Show"] ++ (if ok "Eq" then ["Eq"] ++ ["Ord" | ok "Ord"] else [])
      functorial = not hk && noFun && not (null ps) && all (overLast (fst (last ps)) name') fieldTys
  more <- chance 60
  let ds = base ++ (if functorial && more then ["Functor", "Foldable", "Traversable"] else [])
      funs = [(c, mono (foldr (:->) self (map snd fs))) | (c, fs) <- cs]
  pure (env {eData = M.insert name' (ps, cs, ds) (eData env), eFuns = funs ++ eFuns env}, DData nt name' (map fst ps) cs ds)
  where
    -- the last parameter by itself, or under a list, a Maybe or the type itself
    overLast p me t = case t of
      V _ -> True
      T k [x] | k `elem` ["[]", "Maybe"] -> overLast p me x
      T k ts | k == me -> p `notElem` concatMap tvs (init ts) && last ts == V p
      _ -> p `notElem` tvs t
    field e self h = do
      lz <- chance 10
      t <- join (pick ([genTy e False 1, V <$> pick [p | (p, False) <- eTvs e], V <$> pick [p | (p, False) <- eTvs e]]
        ++ [pure s | Just s <- [self]] ++ [list <$> pure s | Just s <- [self]]
        ++ concat [[A g <$> inner e, A g <$> inner e] ++ [pure (A g s) | Just s <- [self]] | Just g <- [h]])) `orElse` pure int
      pure (lz && isJust self, t)

    inner e = (V <$> pick [p | (p, False) <- eTvs e]) `orElse` pure int

genClass :: Env -> G (Env, D)
genClass env = do
  hk <- chance 60
  name <- fresh "C"
  v <- pick (if hk then hkLetters else letters)
  k <- between 1 3
  ms <- forM [1 .. k] $ \_ -> do
    m <- fresh "m"
    others <- shuffle letters
    let (a, b) = case others of { x : y : _ -> (V x, V y); _ -> (V "a", V "b") }
        self = V v
    t <- if hk
      then pick [A v a :-> list a, A v a :-> int, (a :-> b) :-> A v a :-> list b, A v a :-> b :-> list (pair a b), (a :-> bool) :-> A v a :-> may a, A v a :-> A v a, A v a :-> A v b :-> int, (a :-> b :-> b) :-> b :-> A v a :-> b]
      else pick [self :-> int, self :-> self :-> bool, self :-> self, self :-> list self, int :-> self :-> self, self :-> str, (self :-> int) :-> self :-> int]
    pure (m, mono t)
  let ctx = [(name, V v)]
  pure (env {eClasses = (name, hk, ms) : eClasses env, eFuns = [(m, Sch ctx t) | (m, Sch _ t) <- ms] ++ eFuns env}, DClass name v ms)

genInst :: Env -> G (Env, D)
genInst env = do
  (c, hk, ms) <- pick (eClasses env)
  let taken = [k | (d, _, T k _) <- eInsts env, d == c]
      datas = [(k, if hk then init ps else ps) | (k, (ps, _, _)) <- M.toList (eData env), not (null ps), not hk || not (snd (last ps))]
      heads = (if hk then [("Maybe", []), ("[]", []), ("Either", [("", False)])] else [("Int", []), ("Bool", []), ("String", []), ("[]", [("", False)]), ("Maybe", [("", False)]), ("(,)", [("", False), ("", False)])]) ++ datas ++ datas
  (k, ps) <- pick [h | h@(k, _) <- heads, k `notElem` taken]
  ls <- shuffle letters
  hs <- shuffle hkLetters
  let vs = [(if h then hs !! i else ls !! i, h) | (i, (_, h)) <- zip [0 ..] ps]
      t = T k (map (V . fst) vs)
      -- a context of the class on what it is over, or of a class of types
      wanted = if hk then [("Show", V v) | (v, False) <- vs] else [(c, V v) | (v, False) <- vs]
      wantedHk = [(d, V v) | (v, True) <- vs, (d, True, _) <- take 1 (if hk then [(c, hk, ms)] else eClasses env)] ++ [("Functor", V v) | (v, True) <- vs]
  ctx <- filterM (const (chance 70)) (wanted ++ wantedHk)
  let env1 = env {eGiven = ctx, eTvs = vs}
      ren = M.fromList [(x, V (x ++ "_")) | x <- letters ++ hkLetters]
      v = case [x | (_, Sch [(d, V x)] _) <- eFuns env, d == c] of { x : _ -> x; _ -> "a" }
  bodies <- forM ms $ \(m, Sch _ mt) -> do
    -- the method's variables are not the instance's, whatever their names
    let u = apply (M.insert v t (M.delete v ren)) mt
    e <- retry 4 (withFuel 400 (genE env1 4 u))
    pure (m, plain e)
  pure (env {eInsts = (c, ctx, t) : eInsts env}, DInst c ctx t bodies)

plain :: E -> E
plain = id

retry :: Int -> G a -> G a
retry n g = if n <= 1 then g else g `orElse` retry (n - 1) g

genFun :: Env -> G (Env, [D])
genFun env = do
  f <- fresh "f"
  k <- upTo 3
  vs <- map (\v -> (v, False)) . take k <$> shuffle letters
  withHk <- chance 30
  h <- pick hkLetters
  let tv = vs ++ [(h, True) | withHk]
      classes = ["Show", "Eq", "Ord"] ++ [c | (c, False, _) <- eClasses env]
      hkClasses = ["Functor", "Foldable", "Monad", "Traversable"] ++ [c | (c, True, _) <- eClasses env]
  ctx <- (++) <$> (concat <$> forM vs (\(v, _) -> do { y <- chance 50; c <- pick classes; pure [(c, V v) | y] }))
              <*> (if withHk then do { c <- pick hkClasses; pure [(c, V h)] } else pure [])
  let env1 = env {eGiven = ctx, eTvs = tv}
  np <- between 1 3
  ps0 <- replicateM np (genTy env1 False 2)
  let hkArg = [A h (maybe int V (listToMaybe (map fst vs))) | withHk]
      ps = hkArg ++ [V v | (v, _) <- vs, v `notElem` concatMap tvs (hkArg ++ ps0)] ++ ps0
  r <- genTy env1 False 2
  kind <- upTo 10
  xs <- mapM (const (fresh "x")) ps
  let t = foldr (:->) r ps
      envB = bindAll (zip xs ps) env1
  signed <- if null ctx && not withHk then chance 70 else pure True
  -- a constraint on a variable the type does not have is ambiguous
  let ctx' = [c | c@(_, u) <- ctx, all (`elem` tvs t) (tvs u)]
  if kind < 5
    then do
      b <- retry 3 (withFuel 500 (genE envB 5 r))
      pure (env {eFuns = (f, Sch ctx' t) : eFuns env, eBare = [f | not signed] ++ eBare env}, [DFun f (if signed then Just (Sch ctx' t) else Nothing) xs b])
    else if kind < 8
      then do
        -- counts down; the calls to itself are at one less
        n <- fresh "n"
        g <- fresh "f"
        mutual <- chance 30
        let ft = int :-> t
            less = E int (Op "-" (v' n int) (E int (Lit "1")))
        as <- mapM (\(_, p) -> retry 2 (withFuel 60 (genE envB 2 p))) (zip xs ps)
        let self h' = E r (App (v' h' ft) (less : as))
            envR h' = (bindAll [(n, int)] envB) {eVars = (self h', r) : (self h', r) : (v' n int, int) : eVars envB}
            stop z b = E r (If (E bool (Op "<=" (v' n int) (E int (Lit "0")))) z b)
        z <- retry 3 (withFuel 200 (genE envB 2 r))
        b <- retry 3 (withFuel 400 (genE (envR (if mutual then g else f)) 4 r))
        b2 <- retry 3 (withFuel 400 (genE (envR f) 3 r))
        m <- between 0 5
        w <- fresh "f"
        let start = DFun w (Just (Sch ctx' t)) xs (E r (App (v' f ft) (E int (Lit (show m)) : [v' x p | (x, p) <- zip xs ps])))
            s = Just (Sch ctx' ft)
        pure (env {eFuns = (w, Sch ctx' t) : eFuns env},
              [DFun f s (n : xs) (stop z b)] ++ [DFun g s (n : xs) (stop z b2) | mutual] ++ [start])
      else do
        -- a fold of a data type of the program's
        (k', (dps, _, _)) <- pick [d | d@(_, (_, cs, _)) <- M.toList (eData env), length cs > 1, any (any (mentions (fst d) . snd) . snd) cs]
        dargs <- mapM (\(_, hk) -> if hk then genHk env1 1 else genTy env1 False 1) dps
        let d = T k' dargs
            cs = fromMaybe [] (constructors env k' dargs)
            ft = foldr (:->) (d :-> r) ps
        y <- fresh "x"
        rows <- forM cs $ \(c, fs) -> do
          ys <- mapM (const (fresh "x")) fs
          let calls = [(E r (App (v' f ft) ([v' x p | (x, p) <- zip xs ps] ++ [v' z d])), r) | (z, (_, u)) <- zip ys fs, u == d]
              env2 = (bindAll (zip ys (map snd fs)) envB)
          b <- retry 3 (withFuel 300 (genE env2 {eVars = calls ++ calls ++ eVars env2} 3 r))
          pure (PCon c (map PVar ys), b)
        let ctx2 = [c | c@(_, u) <- ctx, all (`elem` tvs ft) (tvs u)]
        pure (env {eFuns = (f, Sch ctx2 ft) : eFuns env}, [DFun f (Just (Sch ctx2 ft)) (xs ++ [y]) (E r (Case (v' y d) rows))])

-- | Types every Haskell programmer writes, with the variables' names random.
kits :: Env -> G (Env, [D])
kits env = do
  ls <- shuffle letters
  hs <- shuffle hkLetters
  let (x, y, z) = case ls of { p : q : w : _ -> (p, q, w); _ -> ("a", "b", "c") }
      h = case hs of { p : _ -> p; _ -> "f" }
      withFns fs e = e {eFuns = fs ++ eFuns e}
      a = V x
      b = V y
      c = V z
      fixT = T "Fix" [V h]
      fix e = (withFns [("Fix", mono (A h fixT :-> fixT)), ("cata", Sch [("Functor", V h)] ((A h a :-> a) :-> fixT :-> a))] e {eData = M.insert "Fix" ([(h, True)], [("Fix", [(False, A h fixT)])], []) (eData e)}
        , DText ["data Fix " ++ h ++ " = Fix (" ++ h ++ " (Fix " ++ h ++ "))", ""
                , "cata :: Functor " ++ h ++ " => (" ++ h ++ " " ++ x ++ " -> " ++ x ++ ") -> Fix " ++ h ++ " -> " ++ x, "cata alg (Fix t) = alg (fmap (cata alg) t)"])
      st u v = T "St" [u, v]
      state e = (withFns [("St", mono ((a :-> pair b a) :-> st a b)), ("runSt", mono (st a b :-> a :-> pair b a)), ("tick", mono ((a :-> a) :-> st a a))] e
          {eInsts = ("Monad", [], T "St" [a]) : eInsts e}
        , DText ["newtype St " ++ x ++ " " ++ y ++ " = St (" ++ x ++ " -> (" ++ y ++ ", " ++ x ++ "))", ""
                , "runSt :: St " ++ x ++ " " ++ y ++ " -> " ++ x ++ " -> (" ++ y ++ ", " ++ x ++ ")", "runSt (St f) = f", ""
                , "tick :: (" ++ x ++ " -> " ++ x ++ ") -> St " ++ x ++ " " ++ x, "tick f = St (\\s -> (s, f s))", ""
                , "instance Functor (St " ++ x ++ ") where", "  fmap f (St g) = St (\\s -> case g s of { (v, s') -> (f v, s') })", ""
                , "instance Applicative (St " ++ x ++ ") where", "  pure v = St (\\s -> (v, s))", "  mf <*> mv = mf >>= \\f -> fmap f mv", ""
                , "instance Monad (St " ++ x ++ ") where", "  St g >>= k = St (\\s -> case g s of { (v, s') -> runSt (k v) s' })"])
      sf u v = T "SF" [u, v]
      signal e = (withFns [("arr", mono ((a :-> b) :-> sf a b)), ("andThen", mono (sf a b :-> sf b c :-> sf a c)), ("scan", mono ((b :-> a :-> b) :-> b :-> sf a b)), ("runSF", mono (sf a b :-> list a :-> list b))] e
        , DText ["newtype SF " ++ x ++ " " ++ y ++ " = SF (" ++ x ++ " -> (" ++ y ++ ", SF " ++ x ++ " " ++ y ++ "))", ""
                , "arr :: (" ++ x ++ " -> " ++ y ++ ") -> SF " ++ x ++ " " ++ y, "arr f = SF (\\v -> (f v, arr f))", ""
                , "andThen :: SF " ++ x ++ " " ++ y ++ " -> SF " ++ y ++ " " ++ z ++ " -> SF " ++ x ++ " " ++ z
                , "andThen (SF f) (SF g) = SF (\\v -> case f v of { (w, f') -> case g w of { (u, g') -> (u, andThen f' g') } })", ""
                , "scan :: (" ++ y ++ " -> " ++ x ++ " -> " ++ y ++ ") -> " ++ y ++ " -> SF " ++ x ++ " " ++ y, "scan f s = SF (\\v -> let s' = f s v in (s', scan f s'))", ""
                , "runSF :: SF " ++ x ++ " " ++ y ++ " -> [" ++ x ++ "] -> [" ++ y ++ "]", "runSF _ [] = []", "runSF (SF f) (v : vs) = case f v of { (w, g) -> w : runSF g vs }"])
  chosen <- filterM (const (chance 35)) [fix, state, signal]
  pure (foldl' (\(e, ds) k -> let (e', d) = k e in (e', ds ++ [d])) (env, []) chosen)

prelude :: [(String, Sch)]
prelude =
  [ ("map", mono ((a :-> b) :-> list a :-> list b)), ("filter", mono ((a :-> bool) :-> list a :-> list a))
  , ("zip", mono (list a :-> list b :-> list (pair a b))), ("zipWith", mono ((a :-> b :-> c) :-> list a :-> list b :-> list c))
  , ("reverse", mono (list a :-> list a)), ("take", mono (int :-> list a :-> list a)), ("drop", mono (int :-> list a :-> list a))
  , ("concatMap", mono ((a :-> list b) :-> list a :-> list b)), ("takeWhile", mono ((a :-> bool) :-> list a :-> list a))
  , ("head", mono (list a :-> may a)), ("maybe", mono (b :-> (a :-> b) :-> may a :-> b))
  , ("either", mono ((a :-> c) :-> (b :-> c) :-> T "Either" [a, b] :-> c)), ("fst", mono (pair a b :-> a)), ("snd", mono (pair a b :-> b))
  , ("show", Sch [("Show", a)] (a :-> str)), ("lookup", Sch [("Eq", a)] (a :-> list (pair a b) :-> may b))
  , ("elem", Sch [("Eq", a)] (a :-> list a :-> bool)), ("max", Sch [("Ord", a)] (a :-> a :-> a))
  , ("fmap", Sch [("Functor", f)] ((a :-> b) :-> A "f" a :-> A "f" b)), ("pure", Sch [("Applicative", f)] (a :-> A "f" a))
  , ("foldr", Sch [("Foldable", f)] ((a :-> b :-> b) :-> b :-> A "f" a :-> b)), ("length", Sch [("Foldable", f)] (A "f" a :-> int))
  , ("foldl", Sch [("Foldable", f)] ((b :-> a :-> b) :-> b :-> A "f" a :-> b)), ("sum", Sch [("Foldable", f)] (A "f" int :-> int))
  , ("any", Sch [("Foldable", f)] ((a :-> bool) :-> A "f" a :-> bool)), ("foldMap", Sch [("Foldable", f)] ((a :-> list b) :-> A "f" a :-> list b))
  , ("(>>=)", Sch [("Monad", f)] (A "f" a :-> (a :-> A "f" b) :-> A "f" b)), ("mapM", Sch [("Monad", f)] ((a :-> A "f" b) :-> list a :-> A "f" (list b)))
  , ("traverse", Sch [("Traversable", V "t"), ("Applicative", f)] ((a :-> A "f" b) :-> A "t" a :-> A "f" (A "t" b)))
  , ("mempty", Sch [("Monoid", a)] a), ("not", mono (bool :-> bool)), ("(,)", mono (a :-> b :-> pair a b)), ("Just", mono (a :-> may a))
  -- what optimising makes loops of, for the programs compiled both ways
  , ("enumFromTo", mono (int :-> int :-> list int)), ("replicate", mono (int :-> a :-> list a))
  , ("concat", Sch [("Foldable", f)] (A "f" (list a) :-> list a)), ("all", Sch [("Foldable", f)] ((a :-> bool) :-> A "f" a :-> bool))
  , ("scanl", mono ((b :-> a :-> b) :-> b :-> list a :-> list b)), ("dropWhile", mono ((a :-> bool) :-> list a :-> list a))
  , ("span", mono ((a :-> bool) :-> list a :-> pair (list a) (list a))), ("splitAt", mono (int :-> list a :-> pair (list a) (list a)))
  , ("unzip", mono (list (pair a b) :-> pair (list a) (list b))) ]
  where
    a = V "a"
    b = V "b"
    c = V "c"
    f = V "f"

-- | Those whose type is not the one above, for GHC or for Hago: they are over
-- any Foldable or Monoid, so they have another type variable.
bare :: [String]
bare = ["mapM", "foldMap", "elem", "concatMap"]

program :: Int -> [D]
program seed = fromMaybe [] (snd (runG go (St (fromIntegral seed * 7919 + 1) 0 400)))
  where
    go = do
      let env0 = Env M.empty prelude [] [] [] [] [] bare
      (env1, d1) <- several 1 4 (fmap one . genData) env0
      (env2, d2) <- kits env1
      (env3, d3) <- several 0 2 (fmap one . genClass) env2
      (env4, d4) <- several 0 4 (fmap one . genInst) env3
      (env5, d5) <- several 1 5 genFun env4
      k <- between 1 4
      es <- catMaybes <$> replicateM k (try' (retry 3 (withFuel 600 (do
        t <- genTy env5 True 2
        -- mostly calls of the program's own functions
        e <- genE env5 {eFuns = own env5 ++ eFuns env5} 5 t
        pure (E str (App (v' "show" (t :-> str)) [ann e]))))))
      pure (d1 ++ d2 ++ d3 ++ d4 ++ d5 ++ [DMain es])
    own e = concat (replicate 4 (take (length (eFuns e) - length prelude) (eFuns e)))
    one (e, d) = (e, [d])
    several lo hi g env = do
      k <- between lo hi
      foldM (\(e, ds) _ -> do { r <- try' (retry 2 (g e)); pure (maybe (e, ds) (\(e', d) -> (e', ds ++ d)) r) }) (env, []) [1 .. k]
