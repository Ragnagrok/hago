-- bench/interp-value.hgo in GHC.
import Data.List (foldl')

data Term = Lit !Int | Var !Int | Add Term Term | Mul Term Term | Leq Term Term
  | If Term Term Term | Lam Term | App Term Term

data Value = VInt !Int | VBool !Bool | VFun (Value -> Value)

evalV :: [Value] -> Term -> Value
evalV env t = case t of
  Lit n -> VInt n
  Var i -> env !! i
  Add a b -> case (evalV env a, evalV env b) of
    (VInt x, VInt y) -> VInt (x + y)
    _ -> error "add: not numbers"
  Mul a b -> case (evalV env a, evalV env b) of
    (VInt x, VInt y) -> VInt (x * y)
    _ -> error "mul: not numbers"
  Leq a b -> case (evalV env a, evalV env b) of
    (VInt x, VInt y) -> VBool (x <= y)
    _ -> error "leq: not numbers"
  If c a b -> case evalV env c of
    VBool True -> evalV env a
    VBool False -> evalV env b
    _ -> error "if: not a Bool"
  Lam body -> VFun (\v -> evalV (v : env) body)
  App f x -> case evalV env f of
    VFun g -> g (evalV env x)
    _ -> error "app: not a function"

prog :: Term
prog = Lam (If (Leq (Var 0) (Lit 2500000))
  (Add (Mul (Var 0) (Var 0)) (Lit 1))
  (Add (App (Lam (Mul (Var 0) (Var 0))) (Var 0)) (Mul (Var 0) (Lit 3))))

main :: IO ()
main = do
  let f = case evalV [] prog of
        VFun g -> \i -> case g (VInt i) of
          VInt n -> n
          _ -> error "not a number"
        _ -> error "not a function"
  print (foldl' (\acc i -> acc + f i) 0 [1 .. 5000000 :: Int])
