{-# LANGUAGE LambdaCase #-}

-- | @deriving@, expanded into ordinary instance declarations after renaming
-- (so the Prelude's names are the internal, unqualified ones) and before type
-- checking. Deriving newtype and via go past it, to the type checker (see
-- "Hago.Via").
module Hago.Derive (expandDeriving, jsonField) where

import Data.Char (isAlpha)
import Data.List (intercalate, nub)
import qualified Data.Map as M
import Hago.Lexer (keywords)
import Hago.Syntax

-- | The instances of deriving clauses, and of deriving instance declarations
-- (StandaloneDeriving), for a type of this module or one an import gives
-- with its constructors (imported).
expandDeriving :: M.Map Name DataDecl -> [Decl] -> Either String [Decl]
expandDeriving imported ds = do
  clauses <- concat <$> mapM derive [d | DData d <- ds]
  standalones <- mapM standalone [(l, ctx, c, t) | DDeriving l ctx c t <- ds]
  pure ([d | d <- ds, not (isStandalone d)] ++ clauses ++ standalones)
  where
    derive d = mapM (instanceFor precedenceOf d) (ddDeriving d)
    datas = M.union (M.fromList [(ddName d, d) | DData d <- ds]) imported
    isStandalone = \case
      DDeriving {} -> True
      _ -> False
    -- the instance a clause would make, for the type and with the context
    -- written: deriving instance Show (T Int) needs no Show a
    standalone (l, ctx, c, t) = case headOf t of
      Just n | Just d <- M.lookup n datas -> do
        derived <- instanceFor precedenceOf d c
        case derived of
          DInstance _ _ c' _ methods -> pure (DInstance l ctx c' [t] methods)
          other -> pure other
      Just n -> Left (maybe "" ((++ ": ") . showLoc) l ++ "cannot derive " ++ unqual c ++ " for " ++ unqual n
        ++ ": its constructors are not in scope (a type of another module needs them exported, as " ++ unqual n ++ " (..))")
      Nothing -> Left (maybe "" ((++ ": ") . showLoc) l ++ "cannot derive " ++ unqual c ++ ": the instance must be for a data type")
    headOf = \case
      STCon n _ -> Just n
      STApp h _ -> headOf h
      _ -> Nothing
    -- an infix constructor is shown at the precedence it was declared with
    precedenceOf k = case [p | DFixity _ p ks <- ds, k `elem` ks] of
      p : _ -> p
      [] -> 9

instanceFor :: (Name -> Int) -> DataDecl -> Name -> Either String Decl
instanceFor precedenceOf d cls = either (Left . ((showLoc (ddLoc d) ++ ": cannot derive " ++ unqual cls ++ " for " ++ unqual n ++ ": ") ++)) Right $
  if not (null (ddExists d))
    then Left ("its constructor " ++ concatMap (unqual . fst) (take 1 (ddExists d)) ++ " hides a type (an existential type), \
               \whose values a derived instance cannot compare, show or read: write the instance, as the constructor's context allows")
    else
  if null cons && cls /= "Bounded" then emptyInstance else
  case cls of
    "Eq" -> plainInstance [DBind "==" (eqClauses cons)]
    "Ord" -> plainInstance [DBind "compare" (ordClauses cons)]
    "Show" -> plainInstance [DBind "showsPrec" (map (showClause precedenceOf) cons)]
    "Functor" -> overLast "fmap" functorClause
    "Foldable" -> overLast "foldr" foldableClause
    "Traversable" -> overLast "traverse" traversableClause
    "Read"
      -- infix constructors (a :+: b) are read as show writes them, at their
      -- precedence: those whose left field is the type itself by
      -- readInfixes, which reads each operand once
      | not (null climbing) ->
          let opAlt c = app (EVar "readOp")
                [ str (unqual (conName c)), ELit (LInt (toInteger (precedenceOf (conName c))))
                , ECon (conName c), EVar "d", EVar "x", EVar "s" ]
           in plainInstance [DBind "readsPrec" [Clause [] (plain (app (EVar "readInfixes")
                [ ELam [PVar "d", PVar "x", PVar "s"] (foldr1 (op "<|>") (map opAlt climbing))
                , ELam [PVar "d", PVar "s"] (alts [c | c <- cons, conName c `notElem` map conName climbing]) ]))]]
      | otherwise -> plainInstance [DBind "readsPrec" [Clause [] (plain (EApp (EVar "readParens") (ELam [PVar "d", PVar "s"] (alts cons))))]]
    "Enum"
      | (k : _) <- [conName c | c <- cons, not (null (conFields c))] ->
          Left ("its constructor " ++ unqual k ++ " has fields, and only types whose constructors have none can be counted")
      | otherwise -> Right (DInstance Nothing [] cls [STCon n (map STVar ps)]
          [ DBind "fromEnum" [Clause [PCon (conName c) []] (plain (ELit (LInt i))) | (i, c) <- zip [0 ..] cons]
          , DBind "toEnum" ([Clause [PLit (LInt i)] (plain (EApp (ECon "Just") (ECon (conName c)))) | (i, c) <- zip [0 ..] cons]
              ++ [Clause [PWild] (plain (ECon "Nothing"))]) ])
    "Bounded" -> case cons of
      [] -> Left "it has no constructors"
      [c] -> plainInstance
        [ DBind "minBound" [Clause [] (plain (app (ECon (conName c)) [EVar "minBound" | _ <- conFields c]))]
        , DBind "maxBound" [Clause [] (plain (app (ECon (conName c)) [EVar "maxBound" | _ <- conFields c]))] ]
      _ | (k : _) <- [conName c | c <- cons, not (null (conFields c))] ->
            Left ("it has several constructors and " ++ unqual k ++ " has fields: the first and last constructors are its bounds only when none has fields")
      first : more -> Right (DInstance Nothing [] cls [STCon n (map STVar ps)]
            [ DBind "minBound" [Clause [] (plain (ECon (conName first)))]
            , DBind "maxBound" [Clause [] (plain (ECon (conName (last (first : more)))))] ])
    -- an enumeration by the places of its constructors, a product as the
    -- tuple of its fields; the class and its methods by their internal
    -- names, which need no import
    "Data.Ix.Ix"
      | not (null cons), all (null . conFields) cons ->
          let tag = ELam [PVar "x"] (ECase (EVar "x") [Alt (PCon (conName c) []) (plain (ELit (LInt i))) | (i, c) <- zip [0 ..] cons])
              untag = ELam [PVar "t"] (ECase (EVar "t")
                ([Alt (PLit (LInt i)) (plain (ECon (conName c))) | (i, c) <- zip [0 ..] cons]
                  ++ [Alt PWild (plain (app (EVar "error") [str "Ix: not a constructor's place"]))]))
              tagged v = EApp tag (EVar v)
              bnds = PCon (tupleCon 2) [PVar "a", PVar "b"]
              rng = pair (tagged "a") (tagged "b")
           in plainInstance
                [ DBind "Data.Ix.range" [Clause [bnds] (plain (app (EVar "map") [untag, app (EVar "Data.Ix.range") [rng]]))]
                , DBind "Data.Ix.index" [Clause [bnds, PVar "i"] (plain (app (EVar "Data.Ix.index") [rng, tagged "i"]))]
                , DBind "Data.Ix.inRange" [Clause [bnds, PVar "i"] (plain (app (EVar "Data.Ix.inRange") [rng, tagged "i"]))] ]
      | [c] <- cons, let k = length (conFields c), k >= 1, k <= 5 ->
          let as = vars "a" k
              bs = vars "b" k
              is = vars "i" k
              tup vs = case vs of
                [v] -> EVar v
                _ -> app (ECon (tupleCon k)) (map EVar vs)
              tupP vs = case vs of
                [v] -> PVar v
                _ -> PCon (tupleCon k) (map PVar vs)
              bnds = PCon (tupleCon 2) [conPat (conName c) as, conPat (conName c) bs]
              rng = pair (tup as) (tup bs)
              back = ELam [tupP is] (app (ECon (conName c)) (map EVar is))
           in plainInstance
                [ DBind "Data.Ix.range" [Clause [bnds] (plain (app (EVar "map") [back, app (EVar "Data.Ix.range") [rng]]))]
                , DBind "Data.Ix.index" [Clause [bnds, conPat (conName c) is] (plain (app (EVar "Data.Ix.index") [rng, tup is]))]
                , DBind "Data.Ix.inRange" [Clause [bnds, conPat (conName c) is] (plain (app (EVar "Data.Ix.inRange") [rng, tup is]))] ]
      | otherwise -> Left "only a type whose constructors have no fields, or one of a single constructor with one to five fields, can derive Ix"
    -- the classes of Data.Json and what they use by their internal names,
    -- as Ix's
    "Data.Json.ToJson" -> jsonTypeField cons >> plainInstance (toJsonMethods cons)
    "Data.Json.FromJson" -> jsonTypeField cons >> plainInstance (fromJsonMethods cons)
    -- a record of calls (Network.HTTP.Call): each field named after itself,
    -- and the server's answer to each one of them
    "Network.HTTP.Call.Calls" -> case (ps, cons) of
      ([f], [ConDecl k fields labels@(_ : _)])
        | length labels == length fields, all (call f . snd) fields ->
            let as = vars "a" (length labels)
             in Right (DInstance Nothing [] cls [STCon n []]
                  [ DBind "Network.HTTP.Call.calls" [Clause [] (plain (app (ECon k) [EApp (EVar "Network.HTTP.Call.named") (str (unqual l)) | l <- labels]))]
                  , DBind "Network.HTTP.Call.answers" [Clause [conPat k as]
                      (plain (list [app (EVar "Network.HTTP.Call.endpoint") [str (unqual l), EVar a] | (l, a) <- zip labels as]))] ])
      _ -> Left ("Calls is for a record of one constructor, over one type parameter, whose every field is that parameter of two types, as "
        ++ "data Api f = Api {add :: f New Task}")
    _ -> notDerivable
  where
    -- a class deriving cannot write may have an instance at the type wrapped
    newtypeHint = case cons of
      [ConDecl _ [(False, _)] _] -> "\n\nHint: " ++ unqual n ++ " wraps a type, and deriving newtype (" ++ unqual cls
        ++ ") gives it the instance of that type."
      _ -> ""
    pair a b = app (ECon (tupleCon 2)) [a, b]
    n = ddName d
    ps = ddParams d
    cons = ddCons d
    -- the constructors show writes between their two fields, a :+: b
    infixCons = [c | c@(ConDecl k [_, _] []) <- cons, (ch : _) <- [unqual k], not (isAlpha ch)]
    climbing = [c | c@(ConDecl _ ((_, t) : _) _) <- infixCons, t == STCon n (map STVar ps)]
    -- how each constructor reads (for an infix one, both operands, before
    -- the others, which would take its left operand alone)
    alts cs = case [readInfixAlt c | c <- cs, conName c `elem` map conName infixCons] ++ [readAlt c | c <- cs, conName c `notElem` map conName infixCons] of
      [] -> ECon "Nothing"
      as -> foldr1 (op "<|>") as
    readInfixAlt c = app (EVar "readInfix")
      [str (unqual (conName c)), ELit (LInt (toInteger (precedenceOf (conName c)))), ECon (conName c), EVar "d", EVar "s"]
    -- a type with no constructors has no values (EmptyDataDeriving), so a
    -- method that is given one never runs, and its body is a case of none
    emptyInstance = case cls of
      "Eq" -> plainInstance [DBind "==" [Clause [PWild, PWild] (plain (ECon "True"))]]
      "Ord" -> plainInstance [DBind "compare" [Clause [PWild, PWild] (plain (ECon "EQ"))]]
      "Show" -> plainInstance [DBind "showsPrec" [Clause [PWild, PVar "v"] (plain none)]]
      "Read" -> plainInstance [DBind "readsPrec" [Clause [PWild, PWild] (plain (ECon "Nothing"))]]
      "Enum" -> plainInstance
        [ DBind "fromEnum" [Clause [PVar "v"] (plain none)]
        , DBind "toEnum" [Clause [PWild] (plain (ECon "Nothing"))] ]
      "Functor" -> overLast "fmap" (\_ _ -> Right (Clause [PWild, PVar "v"] (plain none)))
      "Foldable" -> overLast "foldr" (\_ _ -> Right (Clause [PWild, PVar "z", PWild] (plain (EVar "z"))))
      "Traversable" -> overLast "traverse" (\_ _ -> Right (Clause [PWild, PVar "v"] (plain (EApp (EVar "pure") none))))
      "Data.Json.ToJson" -> plainInstance [DBind "Data.Json.toJson" [Clause [PVar "v"] (plain none)]]
      "Data.Json.FromJson" -> plainInstance [DBind "Data.Json.decoder" [Clause [] (plain (EApp (EVar "Data.Json.nothing") (str (unqual n))))]]
      _ -> notDerivable
    notDerivable
      | cls `elem` ["ToJson", "FromJson"] = Left (cls ++ " is not in scope: import Data.Json (" ++ cls ++ ")")
      | cls == "Calls" = Left "Calls is not in scope: import Network.HTTP.Call (Calls)"
      | cls `elem` ["ToJSON", "FromJSON"] = Left ("Hago's class is " ++ take (length cls - 3) cls ++ "son, of Data.Json")
      | otherwise = Left ("only Eq, Ord, Show, Read, Enum, Bounded, Ix, Functor, Foldable, Traversable, ToJson, FromJson and Calls can be derived" ++ newtypeHint)
    none = ECase (EVar "v") []
    call f = \case
      STApp (STVar g) [a, b] -> g == f && not (mentions f a) && not (mentions f b)
      _ -> False
    -- the class for each parameter a field has: a phantom one, as the u of
    -- newtype Length u = Length Double, needs nothing
    plainInstance methods = Right (DInstance Nothing [(cls, [STVar p]) | p <- ps, any (mentions p . snd) (concatMap conFields cons)] cls [STCon n (map STVar ps)] methods)
    -- Functor and friends map over the last parameter: Tree, Either e
    overLast method mk = case reverse ps of
      [] -> Left "it has no type parameter"
      a : rest -> do
        clauses <- if null cons then pure <$> mk a (ConDecl n [] []) else mapM (mk a) cons
        let heads = nub [h | c <- cons, (_, t) <- conFields c, h <- functorHeads a t]
        pure (DInstance Nothing [(cls, [STVar h]) | h <- heads] cls [STCon n (map STVar (reverse rest))] [DBind method clauses])

-- | Type variables applied to the mapped parameter, as f in @f a@: the
-- instance needs the class for them too.
functorHeads :: Name -> SType -> [Name]
functorHeads a = \case
  STApp (STVar h) ts | any (mentions a) ts -> h : concatMap (functorHeads a) ts
  STApp h ts -> functorHeads a h ++ concatMap (functorHeads a) ts
  STCon _ ts -> concatMap (functorHeads a) ts
  STFun x y -> functorHeads a x ++ functorHeads a y
  STVar _ -> []
  STForall _ _ t -> functorHeads a t

mentions :: Name -> SType -> Bool
mentions a = \case
  STVar v -> v == a
  STCon _ ts -> any (mentions a) ts
  STFun x y -> mentions a x || mentions a y
  STApp h ts -> mentions a h || any (mentions a) ts
  STForall vs _ t -> a `notElem` vs && mentions a t

conFields :: ConDecl -> [(Bool, SType)]
conFields (ConDecl _ fs _) = fs

conName :: ConDecl -> Name
conName (ConDecl k _ _) = k

vars :: String -> Int -> [Name]
vars prefix k = [prefix ++ show i | i <- [1 .. k]]

conPat :: Name -> [Name] -> Pat
conPat k vs = PCon k (map PVar vs)

plain :: Expr -> Rhs
plain e = Rhs [(Nothing, e)] []

app :: Expr -> [Expr] -> Expr
app = foldl EApp

op :: Name -> Expr -> Expr -> Expr
op o a b = app (EVar o) [a, b]

-- | A list written out, as [a, b] is.
list :: [Expr] -> Expr
list = foldr (\x acc -> app (ECon ":") [x, acc]) (ECon "[]")

str :: String -> Expr
str = ELit . LStr

-- Eq, Ord, Show ------------------------------------------------------------------

eqClauses :: [ConDecl] -> [Clause]
eqClauses cons =
  [ Clause [conPat k as, conPat k bs] (plain (conj [op "==" (EVar a) (EVar b) | (a, b) <- zip as bs]))
  | ConDecl k fs _ <- cons, let as = vars "a" (length fs), let bs = vars "b" (length fs) ]
    ++ [Clause [PWild, PWild] (plain (ECon "False")) | length cons > 1]
  where
    conj [] = ECon "True"
    conj xs = foldr1 (op "&&") xs

-- | Same constructor: compare the fields left to right. Different ones:
-- compare their position in the declaration.
ordClauses :: [ConDecl] -> [Clause]
ordClauses cons =
  [ Clause [conPat k as, conPat k bs] (plain (lexi [op "compare" (EVar a) (EVar b) | (a, b) <- zip as bs]))
  | ConDecl k fs _ <- cons, let as = vars "a" (length fs), let bs = vars "b" (length fs) ]
    ++ [ Clause [PVar "x", PVar "y"] (Rhs [(Nothing, op "compare" (EApp (EVar "tag") (EVar "x")) (EApp (EVar "tag") (EVar "y")))]
           [DBind "tag" [Clause [PCon k (replicate (length fs) PWild)] (plain (ELit (LInt i))) | (i, ConDecl k fs _) <- zip [0 ..] cons]])
       | length cons > 1 ]
  where
    lexi [] = ECon "EQ"
    lexi xs = foldr1 (op "thenCmp") xs

-- | Like Haskell's: @Circle 1.0@, and @Person {name = "Ana", age = 30}@ for records.
showClause :: (Name -> Int) -> ConDecl -> Clause
-- a :+: b, as it is written, with each side in parentheses when it binds
-- less tightly than the operator
showClause precedenceOf (ConDecl k [_, _] [])
  | (c : _) <- unqual k, not (isAlpha c) =
      let p = precedenceOf k
          shown a = app (EVar "showsPrec") [ELit (LInt (toInteger p + 1)), EVar a]
          body = op "primAppend" (shown "a1") (op "primAppend" (str (" " ++ unqual k ++ " ")) (shown "a2"))
       in Clause [PVar "d", conPat k ["a1", "a2"]] (plain (app (EVar "showParenString") [op ">" (EVar "d") (ELit (LInt (toInteger p))), body]))
showClause _ (ConDecl k fs labels) =
  let m = length fs
      as = vars "a" m
      name = case unqual k of
        k'@(ch : _) | isAlpha ch -> k'
        k' -> "(" ++ k' ++ ")"
      shown p a = app (EVar "showsPrec") [ELit (LInt p), EVar a]
      body
        | null labels = foldl (\acc a -> op "primAppend" acc (op "primAppend" (str " ") (shown 11 a))) (str name) as
        | otherwise =
            foldr (op "primAppend") (str "}")
              (str (name ++ " {") : intercalate [str ", "] [[str (l ++ " = "), shown 0 a] | (l, a) <- zip labels as])
   in if m == 0
        then Clause [PWild, PCon k []] (plain (str name))
        else Clause [PVar "d", conPat k as] (plain (app (EVar "showParenString") [op ">" (EVar "d") (ELit (LInt 10)), body]))

-- | How one constructor reads, the way showClause prints it: K, K a b, or
-- K {x = a, y = b}.
readAlt :: ConDecl -> Expr
readAlt (ConDecl k fs labels)
  | null fs = app (EVar "readConstant") [str name, ECon k, s]
  | null labels = iterate (EApp (EVar "readArg")) (app (EVar "readApply") [str name, ECon k, d, s]) !! length fs
  | otherwise =
      EApp (EVar "readClose") $
        foldl (\acc (i, l) -> app (EVar "readField") [str l, ECon (if i == (0 :: Int) then "True" else "False"), acc])
          (app (EVar "readRecord") [str name, ECon k, d, s]) (zip [0 ..] labels)
  where
    name = case unqual k of
      k'@(ch : _) | isAlpha ch -> k'
      k' -> "(" ++ k' ++ ")"
    d = EVar "d"
    s = EVar "s"

-- Functor, Foldable, Traversable ---------------------------------------------------

-- | @fmap f (C x1 x2) = C (fmap f x1) x2@, field by field.
functorClause :: Name -> ConDecl -> Either String Clause
functorClause a c = do
  let xs = vars "x" (length (conFields c))
  args <- sequence [mapField a (0 :: Int) t (EVar x) | ((_, t), x) <- zip (conFields c) xs]
  pure (Clause [PVar "f", conPat (conName c) xs] (plain (app (ECon (conName c)) args)))
  where
    mapField v depth t x
      | not (mentions v t) = Right x
      | t == STVar v = Right (EApp (EVar "f") x)
      | otherwise = case t of
          STFun p r
            | mentions v p -> Left "a field is a function that takes the parameter"
            | otherwise -> do
                let y = "y" ++ show depth
                body <- mapField v (depth + 1) r (EApp x (EVar y))
                pure (ELam [PVar y] body)
          _ -> do
            inner <- lastArg v t
            fn <- under depth inner
            pure (app (EVar "fmap") [fn, x])
      where
        under d inner
          | inner == STVar v = Right (EVar "f")
          | otherwise = do
              let y = "y" ++ show d
              body <- mapField v (d + 1) inner (EVar y)
              pure (ELam [PVar y] body)

-- | @foldr f z (C x1 x2) = f x1 (foldr f z x2)@: the fields that hold the
-- parameter, right to left.
foldableClause :: Name -> ConDecl -> Either String Clause
foldableClause a c = do
  let xs = vars "x" (length (conFields c))
  body <- foldr (\(t, x) acc -> acc >>= step a (0 :: Int) t (EVar x)) (Right (EVar "z")) (zip (map snd (conFields c)) xs)
  pure (Clause [PVar "f", PVar "z", conPat (conName c) xs] (plain body))
  where
    step v depth t x acc
      | not (mentions v t) = Right acc
      | t == STVar v = Right (app (EVar "f") [x, acc])
      | otherwise = case t of
          STFun {} -> Left "a field is a function"
          _ -> do
            inner <- lastArg v t
            fn <- if inner == STVar v
              then Right (EVar "f")
              else do
                let y = "y" ++ show depth
                    r = "r" ++ show depth
                body <- step v (depth + 1) inner (EVar y) (EVar r)
                pure (ELam [PVar y, PVar r] body)
            pure (app (EVar "foldr") [fn, acc, x])

-- | @traverse f (C x1 x2) = pure (\y1 -> C y1 x2) <*> f x1@: the fields
-- that hold the parameter go through the applicative, the others stay.
traversableClause :: Name -> ConDecl -> Either String Clause
traversableClause a c = do
  let xs = vars "x" (length (conFields c))
  effects <- sequence [fmap ((,) x) <$> trav a (0 :: Int) t (EVar x) | ((_, t), x) <- zip (conFields c) xs]
  let moving = [(x, e) | Just (x, e) <- effects]
      ys = ["y_" ++ x | (x, _) <- moving]
      rebuilt = app (ECon (conName c)) [maybe (EVar x) EVar (lookup x (zip (map fst moving) ys)) | x <- xs]
      fn = if null ys then rebuilt else ELam (map PVar ys) rebuilt
      body = foldl (op "<*>") (EApp (EVar "pure") fn) (map snd moving)
  pure (Clause [PVar "f", conPat (conName c) xs] (plain body))
  where
    trav v depth t x
      | not (mentions v t) = Right Nothing
      | t == STVar v = Right (Just (EApp (EVar "f") x))
      | otherwise = case t of
          STFun {} -> Left "a field is a function"
          _ -> do
            inner <- lastArg v t
            fn <- if inner == STVar v
              then Right (EVar "f")
              else do
                let y = "y" ++ show depth
                r <- trav v (depth + 1) inner (EVar y)
                pure (ELam [PVar y] (maybe (EApp (EVar "pure") (EVar y)) id r))
            pure (Just (app (EVar "traverse") [fn, x]))

-- | In @T b a@, the a: the only argument allowed to mention the parameter.
lastArg :: Name -> SType -> Either String SType
lastArg v t = case t of
  STCon c ts@(_ : _) | not (any (mentions v) (init ts)), not (isTuple c) -> Right (last ts)
  STApp h ts@(_ : _) | not (mentions v h), not (any (mentions v) (init ts)) -> Right (last ts)
  _ -> Left "the parameter appears in a field other than as the last argument of a type"
  where
    isTuple c = take 2 c == "(,"

-- ToJson, FromJson -----------------------------------------------------------------

-- | How a type of these constructors is written as JSON (Data.Json says why):
-- by the constructor's name, an object of its fields, what it wraps, an
-- array, or an object whose "type" is the constructor.
data JsonForm = JsonName | JsonRecord [Name] | JsonWrapped | JsonArray | JsonTagged

jsonForm :: [ConDecl] -> ConDecl -> JsonForm
jsonForm cons (ConDecl _ fs labels)
  | all (null . conFields) cons = JsonName
  | length cons > 1 = JsonTagged
  | not (null labels) = JsonRecord labels
  | length fs == 1 = JsonWrapped
  | otherwise = JsonArray

-- | A field's name in JSON: its own, but type' for "type", as a field cannot
-- have the name of a keyword.
jsonField :: Name -> Name
jsonField l = case break (== '\'') l of
  (k, "'") | k `elem` keywords -> k
  _ -> l

-- | With several constructors, "type" names the constructor, so no field can
-- be type'.
jsonTypeField :: [ConDecl] -> Either String ()
jsonTypeField cons = case [k | length cons > 1, ConDecl k _ labels <- cons, "type'" `elem` labels] of
  k : _ -> Left ("the field type' of " ++ unqual k ++ " would be written as \"type\", which names the constructor; rename it, or write the instance")
  [] -> Right ()

-- | toJson, and put, which writes the same without making the Json: the
-- text between two fields is known here.
toJsonMethods :: [ConDecl] -> [Decl]
toJsonMethods cons =
  [ DBind "Data.Json.toJson" [clause c [] (tree c) | c <- cons]
  , DBind "Data.Json.put" [clause c [PVar "out"] (foldl (flip EApp) (EVar "out") (joined (text c))) | c <- cons] ]
  where
    clause c more e = Clause (conPat (conName c) (vars "a" (length (conFields c))) : more) (plain e)
    tree c@(ConDecl k fs labels) = case jsonForm cons c of
      JsonName -> name k
      JsonRecord ls -> objectOf (zip (map jsonField ls) values)
      JsonTagged -> objectOf (("type", name k) : case (labels, values) of
        (_, []) -> []
        (_ : _, _) -> zip (map jsonField labels) values
        (_, [v]) -> [("value", v)]
        _ -> [("value", arrayOf values)])
      JsonWrapped | [v] <- values -> v
      _ -> arrayOf values
      where values = [EApp (EVar "Data.Json.toJson") (EVar a) | a <- vars "a" (length fs)]
    name k = EApp (ECon "Data.Json.JString") (str (unqual k))
    objectOf ms = EApp (ECon "Data.Json.JObject") (list [app (ECon (tupleCon 2)) [str l, v] | (l, v) <- ms])
    arrayOf vs = EApp (ECon "Data.Json.JArray") (list vs)
    -- the pieces of the text: what is always the same, or a field
    text c@(ConDecl k fs labels) = case jsonForm cons c of
      JsonName -> [Left (quoted (unqual k))]
      JsonRecord ls -> [Left "{"] ++ fields ls ++ [Left "}"]
      JsonWrapped -> values
      JsonArray -> array
      JsonTagged -> [Left ("{\"type\":" ++ quoted (unqual k))] ++ (case labels of
        _ | null fs -> []
        _ : _ -> Left "," : fields labels
        _ -> Left ",\"value\":" : (if length fs == 1 then values else array)) ++ [Left "}"]
      where
        values = [Right a | a <- vars "a" (length fs)]
        array = [Left "["] ++ intercalate [Left ","] (map pure values) ++ [Left "]"]
        fields ls = intercalate [Left ","] [[Left (quoted (jsonField l) ++ ":"), v] | (l, v) <- zip ls values]
    joined = \case
      Left a : Left b : rest -> joined (Left (a ++ b) : rest)
      Left a : rest -> EApp (EVar "Data.Json.putText") (str a) : joined rest
      Right a : rest -> EApp (EVar "Data.Json.put") (EVar a) : joined rest
      [] -> []
    -- a name has nothing else to escape
    quoted l = "\"" ++ concatMap (\c -> if c == '\\' then "\\\\" else [c]) l ++ "\""

-- | decoder; and absent, for a type that wraps another, whose field can be
-- missing if one of the other can.
fromJsonMethods :: [ConDecl] -> [Decl]
fromJsonMethods cons = DBind "Data.Json.decoder" [Clause [] (plain (jsonDecoder cons))] :
  [ DBind "Data.Json.absent" [Clause [] (plain (app (EVar "fmap") [ECon (conName c), EVar "Data.Json.absent"]))]
  | [c] <- [cons], JsonWrapped <- [jsonForm cons c] ]

jsonDecoder :: [ConDecl] -> Expr
jsonDecoder cons = case cons of
  _ | all (null . conFields) cons -> byName "Data.Json.named" (ECon . conName)
  [c@(ConDecl k fs _)] -> case jsonForm cons c of
    JsonRecord ls -> reading k (map field ls)
    JsonWrapped -> reading k [EVar "Data.Json.decoder"]
    _ -> array k (length fs)
  _ -> byName "Data.Json.tagged" $ \(ConDecl k fs labels) -> case length fs of
    0 -> EApp (EVar "pure") (ECon k)
    _ | not (null labels) -> reading k (map field labels)
    1 -> reading k [field "value"]
    m -> app (EVar "Data.Json.fieldWith") [str "value", array k m]
  where
    field l = EApp (EVar "Data.Json.field") (str (jsonField l))
    array k m = app (EVar "Data.Json.fixed") [int m, reading k [EApp (EVar "Data.Json.item") (int i) | i <- [0 .. m - 1]]]
    int = ELit . LInt . toInteger
    reading k ds = case ds of
      d : more -> foldl (op "<*>") (app (EVar "fmap") [ECon k, d]) more
      [] -> EApp (EVar "pure") (ECon k)
    byName helper what = app (EVar helper)
      [ foldr (\c acc -> app (ECon ":") [str (unqual (conName c)), acc]) (ECon "[]") cons
      , ELam [PVar "s"] (ECase (EVar "s")
          ([Alt (PLit (LStr (unqual (conName c)))) (plain (EApp (ECon "Just") (what c))) | c <- cons] ++ [Alt PWild (plain (ECon "Nothing"))])) ]
