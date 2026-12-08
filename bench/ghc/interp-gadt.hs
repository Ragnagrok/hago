-- The interpreter of bench/interp-value.hgo with a GADT, typed variables and all,
-- as GHC writes it: there is nothing like it in Hago to compare it with.
{-# LANGUAGE GADTs #-}
import Data.List (foldl')

-- Typed variables: an index into a typed environment.
data Var env a where
  Z :: Var (a, env) a
  S :: Var env a -> Var (b, env) a

data Expr env a where
  Lit :: Int -> Expr env Int
  V :: Var env a -> Expr env a
  Add :: Expr env Int -> Expr env Int -> Expr env Int
  Mul :: Expr env Int -> Expr env Int -> Expr env Int
  Leq :: Expr env Int -> Expr env Int -> Expr env Bool
  If :: Expr env Bool -> Expr env a -> Expr env a -> Expr env a
  Lam :: Expr (a, env) b -> Expr env (a -> b)
  App :: Expr env (a -> b) -> Expr env a -> Expr env b

look :: Var env a -> env -> a
look Z (x, _) = x
look (S v) (_, env) = look v env

evalG :: env -> Expr env a -> a
evalG env e = case e of
  Lit n -> n
  V v -> look v env
  Add a b -> evalG env a + evalG env b
  Mul a b -> evalG env a * evalG env b
  Leq a b -> evalG env a <= evalG env b
  If c a b -> if evalG env c then evalG env a else evalG env b
  Lam body -> \x -> evalG (x, env) body
  App f x -> evalG env f (evalG env x)

prog :: Expr () (Int -> Int)
prog = Lam (If (Leq (V Z) (Lit 2500000))
  (Add (Mul (V Z) (V Z)) (Lit 1))
  (Add (App (Lam (Mul (V Z) (V Z))) (V Z)) (Mul (V Z) (Lit 3))))

main :: IO ()
main = do
  let f = evalG () prog
  print (foldl' (\acc i -> acc + f i) 0 [1 .. 5000000 :: Int])
