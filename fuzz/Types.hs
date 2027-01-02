-- | The types and the expressions of the programs the fuzzer makes, and
-- their Hago source. A small language of its own, not Hago.Syntax: each
-- expression keeps its type, which making one needs, and shrinking too.
module Types where

import Data.List (intercalate, nub)
import qualified Data.Map as M

data Ty
  = T String [Ty]      -- ^ a constructor; as an argument of a higher kind, short of its last one
  | Ty :-> Ty
  | V String
  | A String Ty        -- ^ a variable of a higher kind, applied
  deriving (Eq, Ord, Show)

infixr 5 :->

int, bool, char, str :: Ty
int = T "Int" []
bool = T "Bool" []
char = T "Char" []
str = T "String" []

list, may, io :: Ty -> Ty
list t = T "[]" [t]
may t = T "Maybe" [t]
io t = T "IO" [t]

pair :: Ty -> Ty -> Ty
pair a b = T "(,)" [a, b]

-- | Variables, the constraints on them, and the type.
data Sch = Sch {sCtx :: [(String, Ty)], sTy :: Ty} deriving (Eq, Show)

mono :: Ty -> Sch
mono = Sch []

type Sub = M.Map String Ty

apply :: Sub -> Ty -> Ty
apply s t = case t of
  T c ts -> T c (map (apply s) ts)
  a :-> b -> apply s a :-> apply s b
  V v -> M.findWithDefault t v s
  A f x -> case M.lookup f s of
    Just (T c ts) -> T c (ts ++ [apply s x])
    Just (V g) -> A g (apply s x)
    _ -> A f (apply s x)

-- | Makes the pattern the type, if it can be.
match :: Ty -> Ty -> Sub -> Maybe Sub
match p t s = case (p, t) of
  (V v, _) -> bind v t
  (T c ps, T d ts) | c == d, length ps == length ts -> go ps ts s
  (a :-> b, c :-> d) -> match a c s >>= match b d
  (A f x, A g y) -> bind f (V g) >>= match x y
  (A f x, T c ts@(_ : _)) | applicable c -> bind f (T c (init ts)) >>= match x (last ts)
  _ -> Nothing
  where
    bind v u = case M.lookup v s of
      Nothing -> Just (M.insert v u s)
      Just u' -> if u == u' then Just s else Nothing
    go (a : as) (b : bs) m = match a b m >>= go as bs
    go _ _ m = Just m

-- | Whether a constructor's last parameter is a type: those of the fuzzer's
-- own whose last one is a constructor are named HL.
applicable :: String -> Bool
applicable c = take 2 c /= "HL" && c /= "Fix"

tvs :: Ty -> [String]
tvs t = nub $ case t of
  T _ ts -> concatMap tvs ts
  a :-> b -> tvs a ++ tvs b
  V v -> [v]
  A f x -> f : tvs x

closed :: Ty -> Bool
closed = null . tvs

args :: Ty -> ([Ty], Ty)
args (a :-> b) = let (as, r) = args b in (a : as, r)
args t = ([], t)

showTy :: Ty -> String
showTy t = case t of
  T "[]" [x] -> "[" ++ showTy x ++ "]"
  T "(,)" [a, b] -> "(" ++ showTy a ++ ", " ++ showTy b ++ ")"
  T c [] -> c
  T c ts -> "(" ++ unwords (c' c : map showTy ts) ++ ")"
  a :-> b -> "(" ++ showTy a ++ " -> " ++ showTy b ++ ")"
  V v -> v
  A f x -> "(" ++ f ++ " " ++ showTy x ++ ")"
  where
    c' "(,)" = "(,)"
    c' c = c

showSch :: Sch -> String
showSch (Sch ctx t) = showCtx ctx ++ showTy t

showCtx :: [(String, Ty)] -> String
showCtx [] = ""
showCtx cs = "(" ++ intercalate ", " [c ++ " " ++ showTy t | (c, t) <- cs] ++ ") => "

data E = E Ty N deriving (Eq, Show)

data N
  = Var String
  | Lit String
  | App E [E]
  | Op String E E
  | Lam [String] E
  | Case E [(P, E)]
  | If E E E
  | Let [B] E
  | Tup E E
  | Lst [E]
  | Ann E                   -- ^ with its type written
  | Do [(Maybe String, E)] E
  deriving (Eq, Show)

-- | A local binding: its name, its signature if it is written, parameters.
data B = B String (Maybe Sch) [String] E deriving (Eq, Show)

data P = PCon String [P] | PVar String | PWild | PLit String | PTup P P | POr [P] deriving (Eq, Show)

ty :: E -> Ty
ty (E t _) = t

showE :: E -> String
showE (E t n) = case n of
  Var x -> x
  Lit l -> l
  App f as -> "(" ++ unwords (map showE (f : as)) ++ ")"
  Op o a b -> "(" ++ showE a ++ " " ++ o ++ " " ++ showE b ++ ")"
  Lam xs b -> "(\\" ++ unwords xs ++ " -> " ++ showE b ++ ")"
  Case s as -> "(case " ++ showE s ++ " of { " ++ intercalate "; " [showP p ++ " -> " ++ showE e | (p, e) <- as] ++ " })"
  If a b c -> "(if " ++ showE a ++ " then " ++ showE b ++ " else " ++ showE c ++ ")"
  Let bs b -> "(let { " ++ intercalate "; " (concatMap showB bs) ++ " } in " ++ showE b ++ ")"
  Tup a b -> "(" ++ showE a ++ ", " ++ showE b ++ ")"
  Lst es -> "[" ++ intercalate ", " (map showE es) ++ "]"
  Ann e -> "(" ++ showE e ++ " :: " ++ showTy t ++ ")"
  Do ss e -> "(do { " ++ concat [maybe "" (++ " <- ") x ++ showE m ++ "; " | (x, m) <- ss] ++ showE e ++ " })"

showB :: B -> [String]
showB (B x sig ps e) = [x ++ " :: " ++ showSch s | Just s <- [sig]] ++ [unwords (x : ps) ++ " = " ++ showE e]

showP :: P -> String
showP p = case p of
  PCon c [] -> c
  POr ps -> "(" ++ intercalate "; " (map showP ps) ++ ")"
  PCon ":" [a, b] -> "(" ++ showP a ++ " : " ++ showP b ++ ")"
  PCon c ps -> "(" ++ unwords (c : map showP ps) ++ ")"
  PVar x -> x
  PWild -> "_"
  PLit l -> l
  PTup a b -> "(" ++ showP a ++ ", " ++ showP b ++ ")"

-- | A program's declarations, each with what shrinking can do to it.
data D
  = DText [String]                         -- ^ kept or dropped whole
  | DData Bool String [String] [(String, [(Bool, Ty)])] [String]
  | DClass String String [(String, Sch)]
  | DInst String [(String, Ty)] Ty [(String, E)]
  | DFun String (Maybe Sch) [String] E
  | DMain [E]                              -- ^ strings to print
  deriving (Eq, Show)

showD :: D -> String
showD d = case d of
  DText ls -> unlines ls
  DData new t ps cs ds ->
    (if new then "newtype " else "data ") ++ unwords (t : ps) ++ "\n  = "
      ++ intercalate "\n  | " [unwords (c : [if lz then "(Lazy " ++ showTy u ++ ")" else showTy u | (lz, u) <- fs]) | (c, fs) <- cs]
      ++ (if null ds then "" else "\n  deriving (" ++ intercalate ", " ds ++ ")") ++ "\n"
  DClass c v ms -> "class " ++ c ++ " " ++ v ++ " where\n" ++ concat ["  " ++ m ++ " :: " ++ showSch s ++ "\n" | (m, s) <- ms]
  DInst c ctx t ms -> "instance " ++ showCtx ctx ++ c ++ " " ++ showTy t ++ " where\n" ++ concat ["  " ++ m ++ " = " ++ showE e ++ "\n" | (m, e) <- ms]
  DFun f sig ps e -> unlines (showB (B f sig ps e))
  DMain es -> "main :: IO ()\nmain = do\n" ++ concat ["  putStrLn " ++ showE e ++ "\n" | e <- es] ++ "  pure ()\n"

showProgram :: [D] -> String
showProgram = intercalate "\n" . map showD
