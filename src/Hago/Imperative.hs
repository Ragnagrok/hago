{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE ScopedTypeVariables #-}

-- | The statements of an imperative block, written as pure code before
-- anything else sees them: a procedure, and a do that has them.
--
-- @
-- placeWaiting shop = procedure
--   var placed = []
--   for n in shop.waiting do
--     if ready n then placed := placed ++ [n]
--   return placed
-- @
--
-- A var is a name that each @:=@ binds again, as a case binds it, so
-- straight code needs nothing more. Where control joins after an @if@, a
-- @case@ or a loop, what comes after is a local function of the vars in
-- scope, which each branch calls with the values it leaves; a loop is a
-- local function that calls itself, and @break@, @continue@ and @return@
-- are the calls they name, or the value. Every call is a tail call. So a
-- procedure is a pure function, its vars are invisible outside it, and a
-- function inside one sees a var's value when the function is made and
-- cannot change it. The translation goes once over the block.
--
-- In a do, the same statements thread the vars through the monad's binds,
-- and return is Haskell's function, which ends nothing; a do that has none
-- of them is left as it was.
module Hago.Imperative (imperative) where

import Control.Monad (forM)
import Control.Monad.State.Strict (StateT, evalStateT, get, lift, put)
import Data.Data (Data, gmapM)
import Data.List (nub)
import Data.Typeable (cast)
import Hago.Syntax

data Mode = Pure | Monadic
  deriving (Eq)

-- | Where a statement is: the vars in scope, in the order they were made,
-- and the loop it is in, as what continue and break call.
data Ctx = Ctx {cMode :: Mode, cVars :: [Name], cLoop :: Maybe (Expr, Expr), cWhere :: Loc}

type M = StateT Int (Either String)

-- | The declarations of a module with their imperative blocks written out.
imperative :: [Decl] -> Either String [Decl]
imperative ds = evalStateT (mapM walk ds) 0

-- | Goes through anything, translating each block it finds.
walk :: forall a. Data a => a -> M a
walk x = case cast x of
  Just (e :: Expr) -> walkExpr ("", 0, 0) e >>= \case
    Just e' | Just y <- cast e' -> pure y
    _ -> gmapM walk x
  Nothing -> case cast x of
    Just (_ :: String) -> pure x
    Nothing -> gmapM walk x

walkExpr :: Loc -> Expr -> M (Maybe Expr)
walkExpr loc = \case
  ELoc l e -> walkExpr l e >>= \case
    Just e' -> pure (Just (ELoc l e'))
    Nothing -> Just . ELoc l <$> walk e
  EApp (EVar "procedure'") body -> Just <$> procedure loc body
  EDo ss | any imperativeStmt ss -> Just <$> statements (Ctx Monadic [] Nothing loc) ss Nothing
  EVar "noElse'" -> pure (Just unitAction)
  _ -> pure Nothing

procedure :: Loc -> Expr -> M Expr
procedure loc body = case unLoc body of
  EDo ss -> statements (Ctx Pure [] Nothing loc) ss Nothing
  _ -> walk body

unitAction :: Expr
unitAction = EApp (EVar "Prelude.pure") (ECon "()")

failAt :: Loc -> String -> M a
failAt l msg = lift (Left (showLoc l ++ ": " ++ msg))

-- | Whether a do needs the translation: it has a statement that only a
-- procedure has, here or in a branch of an if or a case among its
-- statements.
imperativeStmt :: Stmt -> Bool
imperativeStmt = \case
  SVar {} -> True
  SFor {} -> True
  SWhile {} -> True
  SExpr e -> case classify e of
    Assign {} -> True
    Break -> True
    Continue -> True
    Return _ -> False
    Compound branches -> any (any imperativeStmt) branches
    Plain -> False
  _ -> False

data Kind = Assign Name Expr | Break | Continue | Return Expr | Compound [[Stmt]] | Plain

-- | Where a statement has a := that is not its own: the lines after a
-- then with no do go on with the expression of the first.
strayAssign :: Expr -> Maybe Loc
strayAssign e = case unLoc e of
  EOpSeq lhs ops -> case [l | ((":=", l), _) <- own lhs ops] of
    l : _ -> Just l
    [] -> Nothing
  _ -> Nothing
  where
    own lhs ops = case (unLoc lhs, ops) of
      (EVar _, ((":=", _), _) : more) -> more
      _ -> ops

-- | What an expression written as a statement is.
classify :: Expr -> Kind
classify e = case unLoc e of
  EVar "break" -> Break
  EVar "continue" -> Continue
  EApp f a | EVar "return" <- unLoc f -> Return a
  EOpSeq lhs (((":=", _), rhs) : more) | EVar x <- unLoc lhs -> Assign x (if null more then rhs else EOpSeq rhs more)
  EIf _ t f -> Compound [branch t, branch f]
  ECase _ alts -> Compound [branch b | Alt _ (Rhs gs _) <- alts, (_, b) <- gs]
  EDo ss -> Compound [ss]
  _ -> Plain
  where
    branch b = case unLoc b of
      EDo ss -> ss
      EVar "noElse'" -> []
      _ -> [SExpr b]

-- | A block's statements, then what comes after it: the call that goes on,
-- or nothing when the block is the end of the whole one.
statements :: Ctx -> [Stmt] -> Maybe Expr -> M Expr
statements ctx stmts after = case stmts of
  [] -> case (after, cMode ctx) of
    (Just k, _) -> pure k
    (Nothing, Monadic) -> pure unitAction
    (Nothing, Pure) -> failAt (cWhere ctx) "a procedure ends with its value: its last line is an expression, or a return"
  s : rest -> let ctx' = ctx {cWhere = maybe (cWhere ctx) id (stmtLoc s)} in case s of
    SVar x e -> do
      e' <- walk e
      bindVar x e' <$> statements ctx' {cVars = nub (cVars ctx ++ [x])} rest after
    SLet ds -> ELet <$> walk ds <*> statements ctx' rest after
    SBind x e -> case cMode ctx of
      Pure -> failAt (cWhere ctx') ("<- runs an action, and a procedure has none: give " ++ x ++ " its value with var or :=")
      Monadic -> do
        e' <- walk e
        body <- statements ctx' rest after
        pure (EDo [SBind x e', SExpr body])
    SBindPat _ _ -> failAt (cWhere ctx') "a pattern with <- in a block that has var: bind a name, and match it with case"
    SFor p xs body -> do
      xs' <- walk xs
      loopFor ctx' p xs' body rest after
    SWhile c body -> do
      c' <- walk c
      loopWhile ctx' c' body rest after
    SExpr e | Just l <- strayAssign e ->
      failAt l ":= inside an expression: the lines after a then, an else or an -> are a block of steps only after a do, as in if c then do"
    SExpr e -> case classify e of
      Assign x v
        | x `notElem` cVars ctx -> failAt (cWhere ctx') (x ++ " := ... changes a var, and " ++ x ++ " is not one here: a var is made with var in this block, and a function inside the block cannot change one")
        | otherwise -> do
            v' <- walk v
            bindVar x v' <$> statements ctx' rest after
      Break -> maybe (failAt (cWhere ctx') "break is only inside a for or a while") (pure . snd) (cLoop ctx)
      Continue -> maybe (failAt (cWhere ctx') "continue is only inside a for or a while") (pure . fst) (cLoop ctx)
      -- in a do, return is Haskell's, which a branch such as Just _ -> return () uses
      Return v | cMode ctx == Pure -> walk v
      Compound _ | cMode ctx == Pure || any imperativeStmt [s] -> compound ctx' e rest after
      _ -> do
        e' <- walk e
        case (cMode ctx, rest, after) of
          (_, [], Nothing) -> pure e'
          (Monadic, _, _) -> do
            more <- statements ctx' rest after
            pure (EDo [SExpr e', SExpr more])
          (Pure, _, _) -> failAt (cWhere ctx') "the value of this line is not used: in a procedure a line is a var, a :=, a let, an if, a case or a loop, and the last one its value"

-- | @case e of x -> rest@: the value given to the name, which a let would
-- make recursive.
bindVar :: Name -> Expr -> Expr -> Expr
bindVar x e body = ECase e [Alt (PVar x) (Rhs [(Nothing, body)] [])]

stmtLoc :: Stmt -> Maybe Loc
stmtLoc = \case
  SVar _ e -> exprLoc e
  SBind _ e -> exprLoc e
  SBindPat _ e -> exprLoc e
  SFor _ e _ -> exprLoc e
  SWhile e _ -> exprLoc e
  SExpr e -> exprLoc e
  SLet _ -> Nothing

-- | Where an expression starts: the first location in it.
exprLoc :: Expr -> Maybe Loc
exprLoc = \case
  ELoc l _ -> Just l
  EOpSeq a _ -> exprLoc a
  EApp f _ -> exprLoc f
  _ -> Nothing

fresh :: String -> M Name
fresh base = do
  n <- get
  put (n + 1)
  pure (base ++ "'" ++ show n)

-- | A local function of the vars in scope, and the call of it with their
-- values where it is called. With no vars it takes (), so that it is not
-- computed where it is made.
joinFunction :: [Name] -> [Pat] -> Name -> Expr -> Decl
joinFunction vs extra f body = DBind f [Clause (map PVar vs ++ [PCon "()" [] | null vs] ++ extra) (Rhs [(Nothing, body)] [])]

callJoin :: [Name] -> [Expr] -> Name -> Expr
callJoin vs extra f = foldl EApp (EVar f) (map EVar vs ++ [ECon "()" | null vs] ++ extra)

-- | What comes after a statement that branches or loops, as a call: the
-- rest of the block, made a local function, or the call it already is.
rest' :: Ctx -> [Stmt] -> Maybe Expr -> M (Maybe Decl, Maybe Expr)
rest' ctx rest after = case rest of
  [] -> pure (Nothing, after)
  _ -> do
    j <- fresh "then"
    body <- statements ctx rest after
    pure (Just (joinFunction (cVars ctx) [] j body), Just (callJoin (cVars ctx) [] j))

withJoin :: Maybe Decl -> Expr -> Expr
withJoin = maybe id (\d e -> ELet [d] e)

-- | An if or a case among the statements: each branch is a block that ends
-- going on to what comes after.
compound :: Ctx -> Expr -> [Stmt] -> Maybe Expr -> M Expr
compound ctx e rest after = do
  (join, next) <- rest' ctx rest after
  let branch b = statements ctx (case unLoc b of
        EDo ss -> ss
        EVar "noElse'" -> []
        _ -> [SExpr b]) next
  e' <- go branch e
  pure (withJoin join e')
  where
    go branch = \case
      ELoc l x -> ELoc l <$> go branch x
      EIf c t f -> EIf <$> walk c <*> branch t <*> branch f
      ECase s alts -> ECase <$> walk s <*> forM alts (\(Alt p (Rhs gs ws)) ->
        Alt p <$> (Rhs <$> forM gs (\(g, b) -> (,) <$> traverse walk g <*> branch b) <*> walk ws))
      x@(EDo _) -> branch x
      x -> walk x

-- | for p in xs do body: a function of the vars and of what is left of the
-- list.
loopFor :: Ctx -> Pat -> Expr -> [Stmt] -> [Stmt] -> Maybe Expr -> M Expr
loopFor ctx p xs body rest after = do
  (join, next) <- rest' ctx rest after
  done <- maybe (endOfBlock ctx "for") pure next
  loop <- fresh "for"
  left <- fresh "left"
  item <- fresh "item"
  remaining <- fresh "remaining"
  let vs = cVars ctx
      again = callJoin vs [EVar remaining] loop
  inner <- statements ctx {cLoop = Just (again, done)} body (Just again)
  let step = ECase (EVar item) ([Alt p (Rhs [(Nothing, inner)] [])] ++ [Alt PWild (Rhs [(Nothing, again)] []) | refutable p])
      fn = joinFunction vs [PVar left] loop
        (ECase (EVar left)
          [ Alt (PCon "[]" []) (Rhs [(Nothing, done)] [])
          , Alt (PCon ":" [PVar item, PVar remaining]) (Rhs [(Nothing, step)] []) ])
  pure (withJoin join (ELet [fn] (callJoin vs [EApp (EVar "Prelude.toList") xs] loop)))

-- | while c do body: a function of the vars.
loopWhile :: Ctx -> Expr -> [Stmt] -> [Stmt] -> Maybe Expr -> M Expr
loopWhile ctx c body rest after = do
  (join, next) <- rest' ctx rest after
  done <- maybe (endOfBlock ctx "while") pure next
  loop <- fresh "while"
  let vs = cVars ctx
      again = callJoin vs [] loop
  inner <- statements ctx {cLoop = Just (again, done)} body (Just again)
  pure (withJoin join (ELet [joinFunction vs [] loop (EIf c inner done)] again))

-- | After a loop that ends a block, a do gives (); a procedure gives its
-- value, so it cannot end with one.
endOfBlock :: Ctx -> String -> M Expr
endOfBlock ctx what = case cMode ctx of
  Monadic -> pure unitAction
  Pure -> failAt (cWhere ctx) ("a procedure ends with its value, not with a " ++ what ++ ": after the loop, write the value, or return it")

-- | Whether a value may not match the pattern: then the element is skipped,
-- as in a list comprehension.
refutable :: Pat -> Bool
refutable = \case
  PVar _ -> False
  PWild -> False
  PLoc _ q -> refutable q
  PAs _ q -> refutable q
  PCon k ps | isTuple k -> any refutable ps
  _ -> True
  where
    isTuple k = k == "()" || (take 1 k == "(" && all (== ',') (drop 1 (init k)) && take 1 (reverse k) == ")")
