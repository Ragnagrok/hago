-- bench/interp-tagless.hgo in GHC.
import Data.List (foldl')

class Lang r where
  int :: Int -> r Int
  add :: r Int -> r Int -> r Int
  mul :: r Int -> r Int -> r Int
  leq :: r Int -> r Int -> r Bool
  if_ :: r Bool -> r a -> r a -> r a
  lam :: (r a -> r b) -> r (a -> b)
  app :: r (a -> b) -> r a -> r b

newtype Eval a = Eval { eval :: a }

instance Lang Eval where
  int = Eval
  add (Eval x) (Eval y) = Eval (x + y)
  mul (Eval x) (Eval y) = Eval (x * y)
  leq (Eval x) (Eval y) = Eval (x <= y)
  if_ (Eval c) t e = if c then t else e
  lam f = Eval (\x -> eval (f (Eval x)))
  app (Eval f) (Eval x) = Eval (f x)

prog :: Lang r => r (Int -> Int)
prog = lam (\x -> if_ (leq x (int 2500000))
  (add (mul x x) (int 1))
  (add (app (lam (\y -> mul y y)) x) (mul x (int 3))))

main :: IO ()
main = do
  let f = eval prog
  print (foldl' (\acc i -> acc + f i) 0 [1 .. 5000000 :: Int])
