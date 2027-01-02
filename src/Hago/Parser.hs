{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE LambdaCase #-}

-- | Parser from tokens (after layout) to the surface syntax, plus fixity
-- resolution of operator sequences.
module Hago.Parser (parseModule, resolveFixity, fixityConflict, fixitiesOf) where

import Control.Monad
import Data.Char (toUpper)
import Data.Data (Data, gmapQr)
import Data.Typeable (cast)
import Data.List (dropWhileEnd, groupBy, nub)
import qualified Data.Map as M
import Data.Maybe (fromMaybe)
import Hago.Lexer
import Hago.Syntax
import Text.Parsec hiding (token, tokens)
import Text.Parsec.Error (Message (..), errorMessages, showErrorMessages)
import Text.Parsec.Pos (initialPos)
import qualified Text.Parsec as P

-- | The user state is the file being parsed, for locations.
type Parser = Parsec [Token] FilePath

parseModule :: FilePath -> String -> Either String Module
parseModule file src = do
  toks <- either (\e -> Left (file ++ ":" ++ e)) Right (lexerWithEnd src)
  ds <- either (Left . showParseError file src toks) Right (runParser pModule file file (layout toks))
  pure ds

-- Token primitives -----------------------------------------------------------

-- | A syntax error, given the tokens as written (before the layout), with a
-- hint for the mistakes that are common and that the error alone does not
-- make plain.
showParseError :: FilePath -> String -> [Token] -> ParseError -> String
showParseError file src toks err =
  file ++ ":" ++ show shownLine ++ ":" ++ show shownCol ++ ": syntax error"
    ++ showErrorMessages "or" "unknown parse error" "expecting" "unexpected" "end of input" msgs
    ++ maybe "" ("\n\nHint: " ++) hint
  where
    p = errorPos err
    (line, col) = (sourceLine p, sourceColumn p)
    msgs = errorMessages err
    -- a new line or the end of a block that the layout put has the place of
    -- the token after it, on the next line: the error is shown right after
    -- the last token before it, where something is missing
    layoutToken = any (`elem` ["a new line", "the end of a block"]) [m | SysUnExpect m <- msgs]
    (shownLine, shownCol) = case reverse before of
      t : _ | layoutToken, Just c <- endOf t -> (tokLine t, c)
      _ -> (line, col)
    -- the column right after a token that ends on its line: lexing the rest
    -- of the line from it, the end is after its last token
    endOf t = case drop (tokLine t - 1) (lines src) of
      l : _ | Right ts <- lexerWithEnd (drop (tokCol t - 1) l), Token 1 c TEnd : _ <- reverse ts -> Just (c + tokCol t - 1)
      _ -> Nothing
    expected = [m | Expect m <- msgs, not (null m)]
    before = [t | t <- toks, (tokLine t, tokCol t) < (line, col)]
    found = [tokVal t | t <- toks, tokLine t == line, tokCol t == col]
    -- the token is the first of its line, and the line before starts at c
    firstOfLine = null [t | t <- before, tokLine t == line]
    lineBefore = case reverse before of
      t : _ | u : _ <- [u | u <- before, tokLine u == tokLine t] -> Just (tokCol u)
      _ -> Nothing
    -- the brackets still open, innermost first
    open = foldl step [] before
    step stack t = case tokVal t of
      TSpecial b | b `elem` ["(", "[", "{"] -> t : stack
      TSpecial b | b `elem` [")", "]", "}"], _ : rest <- stack -> rest
      _ -> stack
    -- a message of its own says it all
    hint | not (null [m | Message m <- msgs]) = Nothing
         | otherwise = hintFor found
    hintFor = \case
      TKey "let" : _ | "a declaration" `elem` expected, null open, topLevel ->
        Just "a definition at the top of a file is written without let: x = 5"
      TKey "where" : _ | firstOfLine ->
        Just "a where belongs to the definition above it, and goes indented more than that definition's first line"
      TKey "=>" : _ | show "->" `elem` expected ->
        Just "-> goes between a pattern and what it gives; => comes after the context of a type, as in Eq a => a -> Bool"
      TVarId _ : _ | any (`elem` expected) ["the type's name", "the class's name"] ->
        Just "the name of a type or of a class starts with a capital letter"
      t : _ | t `elem` [TKey "::", TKey "="], show "where" `elem` expected ->
        Just "what a class or an instance defines goes after where: class Shape a where"
      t : _ | t `elem` [TKey "@", TTypeArg] ->
        Just "read @Int, with a space before the @ and none after it, gives a type argument to a name in an expression; \
             \x@p, with no spaces, names what the pattern p matches, and a pattern takes no type argument"
      _ | expected == [show "in"] ->
        Just "a let in an expression needs its in; a let that is a line of a do block needs none"
      _ | expected == [show "else"] ->
        Just "an if needs an else, in a do block too; to run an action only when a condition holds, use when, from Control.Monad: when (n > 0) (print n)"
      _ | b : _ <- open, closer (tokVal b) `elem` expected ->
        Just ("the " ++ bracket (tokVal b) ++ " that starts " ++ show (opening b) ++ " is not closed")
      _ | firstOfLine, Just c <- lineBefore, col < c ->
        Just ("this line starts in column " ++ show col ++ ", left of the line before it (column " ++ show c
          ++ "): the lines of a block start in the same column, and a line indented more than its block's goes on with the line before")
      _ -> Nothing
    topLevel = col == 1
    closer = \case
      TSpecial "(" -> show ")"
      TSpecial "[" -> show "]"
      _ -> "the end of a block"
    -- what the bracket opens, as written, up to the end of its line: with no
    -- line and column, which the REPL's module would not match
    opening b = case drop (tokLine b - 1) (lines src) of
      l : _ ->
        let text = dropWhileEnd (== ' ') (drop (tokCol b - 1) l)
         in if length text > 30 then take 27 text ++ "..." else text
      [] -> bracket (tokVal b)
    bracket = \case
      TSpecial b -> b
      _ -> "bracket"


-- | How a token reads in an error message.
describe :: Tok -> String
describe = \case
  TVarId s -> "identifier " ++ s
  TConId s -> "constructor " ++ s
  TVarSym s -> "operator " ++ s
  TConSym s -> "operator " ++ s
  TInt n -> "number " ++ show n
  TFloat d -> "number " ++ show d
  TChar c -> "character " ++ show c
  TStr s -> "string " ++ show s
  TProj s -> "field access ." ++ s
  TLabel s -> "the lens #" ++ s
  TTypeArg -> show "@"
  TSpecial s -> show s
  TKey k -> show k
  TOpenN _ _ -> "layout"
  TLineN _ -> "layout"
  TEnd -> "the end of the input"
  TVOpen -> "the start of a block"
  TVSemi -> "a new line"
  TVClose -> "the end of a block"
  TEndBlock -> "the end of the input"

satisfyT :: (Tok -> Maybe a) -> Parser a
satisfyT f = P.token (describe . tokVal) pos (f . tokVal)
  where pos t = newPos' (tokLine t) (tokCol t)
        newPos' l c = setSourceColumn (setSourceLine (initialPos "") l) c

tokEq :: Tok -> Parser ()
tokEq t = satisfyT (\x -> if x == t then Just () else Nothing) <?> describe t

-- | The location of the next token.
here :: Parser Loc
here = do
  file <- getState
  t <- lookAhead (P.token (describe . tokVal) pos Just)
  pure (file, tokLine t, tokCol t)
  where pos t = setSourceColumn (setSourceLine (initialPos "") (tokLine t)) (tokCol t)

locE :: Parser Expr -> Parser Expr
locE p = ELoc <$> here <*> p

locP :: Parser Pat -> Parser Pat
locP p = PLoc <$> here <*> p

special :: String -> Parser ()
special = tokEq . TSpecial

key :: String -> Parser ()
key = tokEq . TKey

varId :: Parser Name
varId = satisfyT f <?> "identifier"
  where f (TVarId s) = Just s
        f _ = Nothing

-- | A field between braces. It may be written with a module, as in Haskell
-- (r {Http.maxBody = 5}), which says nothing here: the record says whose it is.
fieldId :: Parser Name
fieldId = unqual <$> varId <?> "a field"

conId :: Parser Name
conId = satisfyT f <?> "constructor"
  where f (TConId s) = Just s
        f _ = Nothing

varSym :: Parser Name
varSym = satisfyT f <?> "operator"
  where f (TVarSym s) = Just s
        f _ = Nothing

fieldLabel :: Parser Name
fieldLabel = satisfyT f <?> "a field's lens"
  where f (TLabel s) = Just s
        f _ = Nothing

-- | #name: the lens of the field name, of any record that has it, as
-- Control.Lens's lens (.name) (\r v -> r { name = v }) would be, written
-- out so that no import is needed:
-- \f r -> fmap (\v -> r { name = v }) (f r.name).
fieldLens :: Name -> Expr
fieldLens x =
  ELam [PVar "_lensF", PVar "_lensR"]
    (EApp (EApp (EVar "Prelude.fmap") (ELam [PVar "_lensV"] (ERecUpd (EVar "_lensR") [(x, EVar "_lensV")] [])))
      (EApp (EVar "_lensF") (EField (EVar "_lensR") x [])))

proj :: Parser Name
proj = satisfyT f <?> "field access"
  where f (TProj s) = Just s
        f _ = Nothing

conSym :: Parser Name
conSym = satisfyT f <?> "constructor operator"
  where f (TConSym s) = Just s
        f _ = Nothing

parens, brackets :: Parser a -> Parser a
parens p = special "(" *> p <* special ")"
brackets p = special "[" *> p <* special "]"

-- | A layout block: @{ p ; p ; ... }@, tolerating empty items. The end of
-- the input closes the blocks still open.
block :: Parser a -> Parser [a]
block p = do
  (special "{" <|> tokEq TVOpen) <?> "the start of a block"
  skipMany semi
  xs <- p `sepEndBy` skipMany1 semi
  (special "}" <|> tokEq TVClose <|> (tokEq TEndBlock <?> "")) <?> "the end of a block"
  pure xs

-- | A ; written or put by the layout.
semi :: Parser ()
semi = (special ";" <|> tokEq TVSemi) <?> "a new line"

-- | The end of the input. What is left before it is a bracket that closes
-- nothing open, or something after a module's last declaration.
endOfInput :: Parser ()
endOfInput = (tokEq TEnd <?> "") <|> do
  t <- lookAhead (satisfyT Just)
  unexpected $ case t of
    TSpecial s | Just open <- lookup s [(")", "("), ("]", "["), ("}", "{")] -> show s ++ " without its " ++ show open
    _ -> describe t

-- | A variable, possibly an operator in parentheses.
var :: Parser Name
var = varId <|> try (parens varSym)

-- | An operator in infix position: a symbol or a name in backquotes. A !
-- that would be a bang pattern is the operator in an expression: v !i.
operator :: Parser Name
operator = varSym <|> ("!" <$ key "!") <|> conSym <|> (special "`" *> (varId <|> conId) <* special "`")

-- Module and declarations ---------------------------------------------------

pModule :: Parser Module
pModule = do
  file <- getState
  header <- optionMaybe $ do
    l <- here
    key "module"
    name <- conId
    exports <- optionMaybe (parens (exportItem `sepEndBy` special ","))
    key "where"
    pure (name, exports, l)
  items <- block (((Left <$> importDecl) <|> (Right <$> topDecl)) <?> "a declaration")
  -- the imports come first, as in Haskell: what a module uses is said at its top
  case [i | (n, Left i) <- zip [0 :: Int ..] items, any isDecl (take n items)] of
    i : _ | (_, line, col) <- impLoc i -> do
      setPosition (setSourceColumn (setSourceLine (initialPos file) line) col)
      fail "an import goes before the module's declarations, as in Haskell: move it up, with the other imports"
    [] -> pure ()
  endOfInput
  let (name, exports, l) = maybe ("Main", Nothing, (file, 1, 1)) id header
  pure (Module name exports [i | Left i <- items] (withExports (groupClauses (concat [d | Right d <- items]))) l)
  where
    isDecl = either (const False) (const True)

-- | What a module exports to Go (foreign export go), as declarations that say
-- the same, so that they are renamed and checked as any other: a function of
-- Go's for each, to which the Hago one is given, and a list of those calls,
-- which is what a library runs of the module, in place of main. Code
-- generation makes a Go function of each (see 'Hago.CodeGen.genExport').
withExports :: [Decl] -> [Decl]
withExports ds = case [(l, g, n, t) | DExport l g n t <- ds] of
  [] -> ds
  es@((l0, _, _, _) : _) -> [d | d <- ds, not (isExport d)]
    ++ [DForeign False (exportSymbol ++ g) (called g) (STFun t action) | (_, g, _, t) <- es]
    ++ [ DSig l0 [exportsName] [] (STCon "[]" [action])
       , DBind exportsName [Clause [] (Rhs [(Nothing, foldr cons (ECon "[]") es)] [])] ]
  where
    isExport = \case
      DExport {} -> True
      _ -> False
    action = STCon "IO" [STCon "()" []]
    called g = "export " ++ g
    cons (l, g, n, _) rest = EApp (EApp (ECon ":") (ELoc l (EApp (EVar (called g)) (ELoc l (EVar n))))) rest

exportItem :: Parser Item
exportItem = (IModule <$> (key "module" *> conId)) <|> item

-- | An entry of an import or export list.
item :: Parser Item
item = (IVar <$> var) <|> do
  t <- conId
  sub <- option SubNone $ parens $
    (SubAll <$ key "..") <|> (SubSome <$> ((var <|> conId) `sepBy` special ","))
  pure (IType t sub)

importDecl :: Parser Import
importDecl = do
  l <- here
  key "import"
  q0 <- option False (True <$ tokEq (TVarId "qualified"))
  m <- conId
  -- import Data.Map qualified as M (ImportQualifiedPost)
  q <- if q0 then pure True else option False (True <$ tokEq (TVarId "qualified"))
  as <- optionMaybe (tokEq (TVarId "as") >> conId)
  hiding <- option False (True <$ tokEq (TVarId "hiding"))
  list <- optionMaybe (parens (item `sepEndBy` special ","))
  pure $ if hiding
    then Import m q as Nothing (maybe [] id list) False l
    else Import m q as list [] False l

topDecl :: Parser [Decl]
topDecl = choice
  [ defaultDecl
  , pure <$> try derivingDecl
  , dataDecl
  , pure <$> typeDecl
  , pure <$> foreignDecl
  , pure <$> classDecl
  , pure <$> instanceDecl
  , decl
  ]

-- | What Haskell has and Hago does not, said where it is written rather
-- than as a syntax error.
refuse :: Parser a -> String -> Parser b
refuse p msg = do
  pos <- getPosition
  _ <- try p
  setPosition pos
  fail msg

refuseContext :: String -> Parser ()
refuseContext msg = do
  pos <- getPosition
  ctx <- context
  unless (null ctx) (setPosition pos >> fail msg)

defaultDecl :: Parser [Decl]
defaultDecl = refuse (tokEq (TVarId "default") >> special "(")
  "a default declaration is not Hago's: a number nothing else fixes is an Int, or a Double if it has a decimal point; \
  \give the type where it matters, as in (2 :: Integer)"

dataDecl :: Parser [Decl]
dataDecl = do
  l <- here
  nt <- (False <$ key "data") <|> (True <$ key "newtype")
  refuseContext "a context on a data type (data Ord a => ...) is not Hago's, and Haskell has deprecated it: \
    \put the constraint on the functions that need it"
  name <- conId <?> "the type's name"
  params <- many varId
  case nt of
    False -> gadtDecl l name params <|> plainData l name params nt
    True -> plainData l name params nt

-- | data T a where K :: ctx => t1 -> t2 -> T a, a constructor a line: its
-- fields' types and T a, of which the result must be T with its parameters
-- as they are (the types are not refined: these are GADTs' syntax for
-- existential types, whose fields have type variables T does not, which a
-- value hides with what the context says of them).
gadtDecl :: Loc -> Name -> [Name] -> Parser [Decl]
gadtDecl l name params = do
  key "where"
  items <- block ((Left <$> derivingClause) <|> (Right <$> conSig <?> "a constructor's signature"))
  -- checked once the block is read, so that the error is the refusal alone
  sigs <- forM [sig | Right sig <- items] $ \(pos, ks, ctx0, t0) -> do
    let (ctx, t) = case t0 of
          STForall _ inside body -> (ctx0 ++ inside, body)
          _ -> (ctx0, t0)
        (args, res) = splitArgs t
        fields = map lazyField args
        hidden = nub [v | (_, f) <- fields, v <- stypeVars f, v `notElem` params]
        refuseAt msg = setPosition pos >> fail msg
    when (res /= STCon name (map STVar params)) $
      refuseAt ("a constructor of " ++ name ++ " gives " ++ unwords (name : params) ++ ", with its parameters as they are: \
                \Hago's GADTs hide types (existential types) and do not refine them")
    forM_ (fst (splitForall t0)) $ \vs -> forM_ (take 1 [v | v <- signatureVars ctx t, v `notElem` vs]) $ \v ->
      refuseAt (unnamedByForall v)
    unless (all (\(_, ts) -> all (`elem` hidden) (concatMap stypeVars ts)) ctx) $
      refuseAt "the context of a constructor speaks of the types its fields hide, not of the type's parameters: \
               \put a constraint on those on the functions that need it"
    pure [(ConDecl k fields [], if null hidden then Nothing else Just (k, (hidden, ctx)), (k, signatureVars ctx t0)) | k <- ks]
  after <- many derivingClause
  let cons = concat sigs
      (derivs, vias) = derivings name params ([d | Left d <- items] ++ after)
  pure (DData (DataDecl name params [c | (c, _, _) <- cons] derivs False l Nothing [e | (_, Just e, _) <- cons] [o | (_, _, o) <- cons]) : vias)
  where
    conSig = do
      pos <- getPosition
      ks <- (conId <|> try (parens conSym)) `sepBy1` special ","
      key "::"
      (ctx, t) <- sigType
      pure (pos, ks, ctx, t)
    splitArgs = \case
      STFun a b -> let (as, r) = splitArgs b in (a : as, r)
      t -> ([], t)

plainData :: Loc -> Name -> [Name] -> Bool -> Parser [Decl]
plainData l name params nt = do
  -- data Void, with no constructors (EmptyDataDecls); a newtype has one
  cons <- (if nt then id else option []) (key "=" *> (conDecl <?> "a constructor") `sepBy1` key "|")
  (derivs, vias) <- derivings name params <$> many derivingClause
  pure (DData (DataDecl name params cons derivs nt l Nothing [] []) : vias)

-- | How a deriving clause gives its instances: writing them from the
-- constructors (as deriving does, and deriving stock says), or taking those
-- of the type wrapped (newtype) or of another one (via).
data Strategy = Stock | OfNewtype | Via SType

-- | deriving Show, deriving stock (Eq, Ord), deriving newtype (Num,
-- MonadState Int), deriving (Semigroup) via (Sum Int): how, and each class
-- with where it is and the types it is given, but the last.
derivingClause :: Parser (Strategy, [(Loc, Name, [SType])])
derivingClause = do
  start <- getParserState
  key "deriving"
  strategy <- optionMaybe strategyWord
  (pos, classes) <- classesOf
  how <- case strategy of
    Just s -> pure s
    Nothing -> option Stock viaType
  case (how, [p | (p, (_, _, _ : _)) <- zip pos classes]) of
    -- read again from the start, so that the error is the refusal alone
    (Stock, p : _) -> setParserState start >> key "deriving" >> setPosition p >> fail
      "deriving writes the instances of Eq, Show and the like, which take no types; \
      \deriving newtype (MonadState Int) takes the instance of the type a newtype wraps"
    _ -> pure (how, classes)
  where
    classesOf = unzip <$> ((pure <$> ((,) <$> getPosition <*> bare)) <|> parens (((,) <$> getPosition <*> applied) `sepBy` special ","))
    bare = (,,) <$> here <*> conId <*> pure []
    applied = (,,) <$> here <*> conId <*> many (aType <?> "")

-- | The word after deriving that says how, but for via, which a clause has
-- after its classes.
strategyWord :: Parser Strategy
strategyWord = (Stock <$ tokEq (TVarId "stock")) <|> (OfNewtype <$ key "newtype") <|> refuse (tokEq (TVarId "anyclass"))
  "deriving anyclass is not Hago's: an instance with no methods of its own is written instance C T"

viaType :: Parser Strategy
viaType = Via <$> (tokEq (TVarId "via") *> (pType <?> "the type whose instances to take"))

-- | What the clauses of a data type derive from its constructors, and the
-- other instances, as declarations.
derivings :: Name -> [Name] -> [(Strategy, [(Loc, Name, [SType])])] -> ([Name], [Decl])
derivings name params clauses =
  ( [c | (Stock, cs) <- clauses, (_, c, _) <- cs]
  , concat [[DVia l Nothing c (ts ++ [STCon name (map STVar params)]) via | (l, c, ts) <- cs] | (how, cs) <- clauses, Just via <- [viaOf how]] )

-- | The type after via, if there is one, of a strategy that takes instances.
viaOf :: Strategy -> Maybe (Maybe SType)
viaOf = \case
  Stock -> Nothing
  OfNewtype -> Just Nothing
  Via t -> Just (Just t)

typeDecl :: Parser Decl
typeDecl = do
  key "type"
  name <- conId <?> "the type's name"
  params <- many varId
  key "="
  DType name params <$> (forallType <|> pType)

-- | forall f. Functor f => (a -> f b) -> s -> f t, a synonym's body or a
-- signature's type.
forallType :: Parser SType
forallType = do
  tokEq (TVarId "forall") <?> ""
  vs <- many1 varId
  dot
  ctx <- context
  STForall vs ctx <$> (forallType <|> pType)
  where
    dot = key "." <?> "a dot after the variables"

-- | What goes after a signature's ::, its context apart; the one after a
-- forall stays in it until Hago.Expand takes it out.
sigType :: Parser (Context, SType)
sigType = ((,) [] <$> forallType) <|> ((,) <$> context <*> pType)

contextInExpr :: String
contextInExpr = "a signature in an expression has no context in Hago: give the type itself, as in (3 :: Int), \
  \or put the signature, context and all, on a definition"

-- | An optional context, as in @(Eq a, Show b) =>@.
context :: Parser Context
context = option [] (try (preds <* key "=>"))
  where
    preds = group <|> (concat <$> parens (group `sepBy` special ","))
    group = fields <|> (pure <$> predicate)
    predicate = (,) <$> conId <*> many1 aType
    -- { name :: String, age :: Int } r: r has those fields
    fields = do
      special "{"
      groups <- fieldGroup `sepBy1` special ","
      special "}"
      r <- aType
      pure [(fieldClass n, [r, t]) | (ns, t) <- groups, n <- ns]
    fieldGroup = do
      ns <- varId `sepBy1` special ","
      key "::"
      t <- pType
      pure (ns, t)

classDecl :: Parser Decl
classDecl = do
  key "class"
  supers <- context
  cls <- conId <?> "the class's name"
  v <- varId
  vs <- many (varId <?> "")
  deps <- option [] ((key "|" <?> "") >> funDep `sepBy1` special ",")
  body <- option [] (key "where" >> localDecls)
  pure (DClass supers cls (v : vs) deps body)
  where
    funDep = (,) <$> many1 varId <* key "->" <*> many1 varId

-- | deriving instance Show a => Show (T a) (StandaloneDeriving): what a
-- deriving clause makes, with the context and the type written out. And
-- deriving newtype instance, and deriving via (Sum Int) instance.
derivingDecl :: Parser Decl
derivingDecl = do
  l <- here
  key "deriving"
  how <- option Stock (strategyWord <|> viaType)
  key "instance"
  ctx <- context
  cls <- conId
  case viaOf how of
    Nothing -> DDeriving (Just l) ctx cls <$> aType
    Just via -> (\ts -> DVia l (Just ctx) cls ts via) <$> many1 aType

instanceDecl :: Parser Decl
instanceDecl = do
  l <- here
  key "instance"
  ctx <- context
  cls <- conId
  t <- aType
  ts <- many (aType <?> "")
  body <- option [] (key "where" >> localDecls)
  pure (DInstance (Just l) ctx cls (t : ts) body)

-- | The ! of a strict field: Hago's fields are strict, so it changes nothing.
-- After a space it is a prefix occurrence (see 'Hago.Lexer.prefixMarks').
strictMark :: Parser ()
strictMark = tokEq (TVarSym "!") <|> key "!"

conDecl :: Parser ConDecl
conDecl = hiding <|> try infixCon <|> recordCon <|> prefixCon
  where
    hiding = refuse (tokEq (TVarId "forall"))
      "a constructor that hides a type is declared by its signature: data Shape where Shape :: HasArea a => a -> Shape"
    prefixCon = ConDecl <$> (conId <|> try (parens conSym)) <*> many field <*> pure []
    -- a :+: Chain a: each side is a type applied to arguments
    infixCon = do
      l <- infixField
      op <- conSym
      r <- infixField
      pure (ConDecl op [l, r] [])
    infixField = tilde <|> (lazyField <$> (optional strictMark *> bType))
    field = tilde <|> (lazyField <$> (optional strictMark *> aType))
    -- C { x, y :: Int, next :: Lazy (Stream a) }
    recordCon = do
      -- after the brace it is a record: an error inside is its own
      k <- try (conId <* special "{")
      groups <- fieldGroup `sepBy` special ","
      special "}"
      pure (ConDecl k [f | (ns, f) <- groups, _ <- ns] (concatMap fst groups))
    fieldGroup = do
      ns <- varId `sepBy1` special ","
      key "::"
      f <- tilde <|> (lazyField <$> (optional strictMark *> pType))
      pure (ns, f)
    -- GHC's StrictData marks a lazy field with ~; Hago writes it as a type
    tilde = key "~" *> fail "a lazy field is written Lazy T, as in Cons a (Lazy (List a)): Hago marks laziness \
                            \with the type Lazy, in fields as in parameters, not with GHC's ~"

-- | A field of type Lazy t is a lazy field of type t: what is put in it is
-- suspended, and reading it forces it, as for a Lazy parameter.
lazyField :: SType -> (Bool, SType)
lazyField = \case
  STCon "Lazy" [t] -> (True, t)
  t -> (False, t)

foreignDecl :: Parser Decl
foreignDecl = do
  l <- here
  key "foreign"
  -- foreign export go "Total" total :: ... (see withExports)
  (exporting *> foreignExport l) <|> foreignImport l
  where
    exporting = tokEq (TVarId "export")

foreignExport :: Loc -> Parser Decl
foreignExport l = do
  lang <- varId
  unless (lang == "go") (fail "only `foreign export go` is supported")
  sym <- optionMaybe (satisfyT (\t -> case t of TStr s -> Just s; _ -> Nothing))
  name <- var
  key "::"
  let goName = fromMaybe (map toUpper (take 1 name) ++ drop 1 name) sym
  DExport l goName name <$> pType

foreignImport :: Loc -> Parser Decl
foreignImport l = do
  key "import"
  lang <- varId
  unless (lang == "go") (fail "only `foreign import go` is supported")
  isType <- option False (True <$ key "type")
  -- foreign import go sequential "hog_run" run :: ... (see Hago.Core.Foreign)
  sequential <- option False (True <$ try (tokEq (TVarId "sequential")))
  -- foreign import go embed "page.html" page :: String (see Hago.Files)
  embed <- if isType || sequential then pure False else option False (True <$ try (tokEq (TVarId "embed")))
  at <- here
  sym <- satisfyT (\t -> case t of TStr s -> Just s; _ -> Nothing)
  if isType
    then do
      -- foreign import go type "*net/http.Request" Request
      name <- conId
      params <- many varId
      pure (DData (DataDecl name params [] [] False l (Just sym) [] []))
    else do
      name <- var
      key "::"
      (if embed then DEmbed at sym name else DForeign sequential sym name) <$> pType

-- | Declarations allowed in let/where and at the top: signatures, fixity
-- declarations, function clauses and pattern bindings.
decl :: Parser [Decl]
decl = fixity <|> sig <|> (optional (key "!") *> (patBinding <|> (pure <$> binding)))
  where
    -- after the ::, what is wrong is in the type
    sig = do
      (l, names) <- try ((,) <$> here <*> (var `sepBy1` special ",") <* key "::")
      (ctx, t) <- sigType
      pure [DSig l names ctx t]
    fixity = do
      assoc <- (AssocL <$ key "infixl") <|> (AssocR <$ key "infixr") <|> (AssocN <$ key "infix")
      prec <- option 9 (satisfyT (\t -> case t of TInt n -> Just (fromInteger n); _ -> Nothing))
      ops <- operator `sepBy1` special ","
      pure [DFixity assoc prec ops]

-- | (a, b) = e, or Just x = e: one hidden binding for the value, and one per
-- variable that takes it out with a case. (<>) = e and (x) = e have the look
-- of a pattern, and define a name as any other: a method of an instance is.
patBinding :: Parser [Decl]
patBinding = do
  (_, line, col) <- here
  p <- try $ do
    _ <- lookAhead (special "(" <|> special "[" <|> (() <$ conId))
    p <- pat
    _ <- lookAhead (key "=" <|> key "|")
    pure p
  r <- rhs (key "=")
  let n = "_pb" ++ show line ++ "_" ++ show col
      takeOut v = Rhs [(Nothing, ECase (EVar n) [Alt p (Rhs [(Nothing, EVar v)] [])])] []
      only = \case
        PLoc _ q -> only q
        PVar v -> Just v
        _ -> Nothing
  pure $ case only p of
    Just v -> [DBind v [Clause [] r]]
    Nothing -> DBind n [Clause [] r] : [DBind v [Clause [] (takeOut v)] | v <- patVars p]

binding :: Parser Decl
binding = do
  (name, ps) <- funLhs
  r <- rhs (key "=")
  pure (DBind name [Clause ps r])

-- | What is being defined, and its arguments, as in the Report's funlhs:
-- @f x y@, @x <+> y@, @x `op` y@, or one of those in parentheses with more
-- arguments after it, as in @(f >=> g) x@.
funLhs :: Parser (Name, [Pat])
funLhs = try parenthesised <|> try infixLhs <|> prefixLhs
  where
    prefixLhs = (,) <$> var <*> many (locP aPat <?> "")
    infixLhs = do
      l <- pat
      op <- varSym <|> (special "`" *> varId <* special "`")
      r <- pat
      pure (op, [l, r])
    parenthesised = do
      (name, ps) <- special "(" *> funLhs <* special ")"
      more <- many1 (locP aPat)
      pure (name, ps ++ more)

rhs :: Parser () -> Parser Rhs
rhs sep = do
  alts <- guardedAlts sep <|> (pure . (,) Nothing <$> (sep *> expr))
  wh <- option [] (key "where" >> localDecls)
  pure (Rhs alts wh)

-- | | g = e | h = f, with sep for =.
guardedAlts :: Parser () -> Parser [(Maybe Expr, Expr)]
guardedAlts sep = many1 $ do
  key "|"
  qs <- (qualifier <?> "a condition") `sepBy1` special ","
  sep
  e <- expr
  pure (guardOf qs e)

-- | A guard of qualifiers, as Haskell 2010's: conditions, patterns that the
-- value of an expression must match (binding its variables for what
-- follows), and lets. A guard of one condition is that condition; one with
-- more becomes a condition that the qualifiers hold in turn, and the body
-- is put where they bind their variables:
--
--   | Just x <- lookup k m, x > 3 = x
--
-- is the condition (case lookup k m of Just x -> x > 3; _ -> False) and the
-- body (case lookup k m of Just x -> x). Code generation sees the two and
-- computes lookup k m once (see genRow in Hago.CodeGen); if the guard
-- fails, the next one is tried, and then the next clause, as for any guard.
guardOf :: [Qualifier] -> Expr -> (Maybe Expr, Expr)
guardOf qs body = case qs of
  [QGuard b] -> (Just b, body)
  _ -> (Just (holds qs), within qs)
  where
    holds = \case
      [] -> ECon "True"
      QGuard b : rest -> EIf b (holds rest) (ECon "False")
      QGen p e : rest -> ECase e [Alt p (Rhs [(Nothing, holds rest)] []), Alt PWild (Rhs [(Nothing, ECon "False")] [])]
      QLet ds : rest -> ELet ds (holds rest)
    within = \case
      [] -> body
      QGuard _ : rest -> within rest
      QGen p e : rest -> ECase e [Alt p (Rhs [(Nothing, within rest)] []), Alt PWild (Rhs [(Nothing, unreachable)] [])]
      QLet ds : rest -> ELet ds (within rest)
    unreachable = EApp (EVar "Prelude.error") (ELit (LStr "a pattern guard that held no longer holds"))

-- | Consecutive clauses of the same function become one binding.
groupClauses :: [Decl] -> [Decl]
groupClauses = map merge . groupBy same
  where
    same (DBind a _) (DBind b _) = a == b
    same _ _ = False
    merge ds@(DBind n _ : _) = DBind n (concat [cs | DBind _ cs <- ds])
    merge [d] = d
    merge ds = error ("groupClauses: " ++ show ds)

-- Types ------------------------------------------------------------------------

pType, bType, aType :: Parser SType
pType = pTypeWith False
bType = bTypeWith False
aType = aTypeWith False

-- | A type argument, @t, and where the t is.
typeArg :: Parser (Loc, SType)
typeArg = tokEq TTypeArg *> ((,) <$> here <*> (aTypeWith True <?> "a type"))

-- | A type, in which a _ may be a type to infer: in a type argument.
pTypeWith :: Bool -> Parser SType
pTypeWith inferred = (<?> "a type") $ do
  t <- bTypeWith inferred
  option t (STFun t <$> (key "->" *> pTypeWith inferred))

bTypeWith :: Bool -> Parser SType
bTypeWith inferred = do
  h <- aTypeWith inferred
  args <- many (aTypeWith inferred <?> "")
  pure $ case (h, args) of
    (_, []) -> h
    (STCon c xs, _) -> STCon c (xs ++ args)
    _ -> STApp h args

aTypeWith :: Bool -> Parser SType
aTypeWith inferred = choice $
  [STVar "_" <$ key "_" | inferred] ++
  [refuse (tokEq (TVarId "forall")) "a forall goes only at the start of a definition's signature or of a type synonym, as in f :: forall a. [a] -> Int: \
      \anywhere else it makes a rank-2 type, and Hago has none. What an argument or a field that works for every type \
      \does, a class method with type variables of its own does"] ++
  [ STVar <$> varId
  , (\c -> STCon c []) <$> conId
  , special "[" *> ((STCon "[]" [] <$ special "]") <|> (STCon "[]" . pure <$> pTypeWith inferred <* special "]"))
  , special "(" *> tupleType
  ]
  where
    tupleType = (STCon "()" [] <$ special ")")
      <|> try (STCon "->" [] <$ (key "->" >> special ")"))
      <|> try (do n <- many1 (special ","); special ")"; flip STCon [] <$> tupleOf (length n + 1))
      <|> do
      ts <- pTypeWith inferred `sepBy1` special ","
      special ")"
      case ts of
        [t] -> pure t
        _ -> flip STCon ts <$> tupleOf (length ts)

-- | A tuple of n elements. The type checker refuses those past the largest,
-- where it knows where the tuple is.
tupleOf :: Int -> Parser Name
tupleOf = pure . tupleCon

-- Patterns -------------------------------------------------------------------

pat :: Parser Pat
pat = do
  l <- lPat
  option l $ do
    op <- conSym <?> ""
    r <- pat
    pure (PCon op [l, r])

-- | A pattern that may say its type, where nothing after it could be taken
-- for a part of it: in brackets, and before the arrow of a generator.
sigPat :: Parser Pat
sigPat = do
  l <- here
  p <- pat
  option p (PLoc l . PSig p <$> ((key "::" <?> "") *> refuseContext contextInExpr *> pType))

-- | The pattern of an alternative: one, or several separated by ; or each in
-- a line of its own, of which any will do (OrPatterns).
altPat :: Parser Pat
altPat = pat >>= \p -> option p (orPat p)

-- | A pattern and those that follow it, at least one.
orPat :: Pat -> Parser Pat
orPat p = POr . (p :) <$> many1 ((semi <?> "") *> pat)

lPat :: Parser Pat
lPat = (locP (try (PCon <$> conId <*> many1 aPat) <|> negLit) <|> aPat) <?> "a pattern"
  where negLit = do
          tokEq (TVarSym "-")
          satisfyT $ \case
            TInt i -> Just (PLit (LInt (negate i)))
            TFloat d -> Just (PLit (LDouble (negate d)))
            _ -> Nothing

aPat :: Parser Pat
aPat = locP $ choice
  [ key "!" *> aPat -- a bang pattern: Hago is strict, so it changes nothing
  , refuse (key "~") "a lazy pattern (~p) is not Hago's: Hago is strict, and a pattern is matched when the function \
      \is called; to match later, take the value whole and match it with case or let where it is used"
  , try (PAs <$> varId <* key "@") <*> aPat
  , PVar <$> var
  , PWild <$ key "_"
  , conId >>= \k -> option (PCon k []) (PRec k <$> recordPat)
  , PLit <$> literal
  , listPat <$> brackets (sigPat `sepBy` special ",")
  , special "(" *> tuplePat
  ]
  where
    tuplePat = (PCon "()" [] <$ special ")") <|> do
      p <- sigPat
      choice
        [ p <$ special ")"
        , orPat p <* special ")"
        , do ps <- (p :) <$> many1 (special "," *> sigPat)
             special ")"
             flip PCon ps <$> tupleOf (length ps) ]
    listPat = foldr (\p acc -> PCon ":" [p, acc]) (PCon "[]" [])
    -- { x = p, y }: y alone binds a variable named like the field
    recordPat = between (special "{") (special "}") $ flip sepBy (special ",") $ do
      l <- fieldId
      option (l, PVar l) ((,) l <$> (key "=" *> pat))

literal :: Parser Lit
literal = satisfyT f <?> "literal"
  where f (TInt n) = Just (LInt n)
        f (TFloat d) = Just (LDouble d)
        f (TChar c) = Just (LChar c)
        f (TStr s) = Just (LStr s)
        f _ = Nothing

-- Expressions ----------------------------------------------------------------

expr :: Parser Expr
expr = do
  e0 <- operand
  -- an operator needs an operand after it, unless a parenthesis closes a
  -- section there, (x +); what may continue an expression is left out of
  -- what an error says was expected, which would list every token
  rest <- many ((,) <$> (try (opAt <* notFollowedBy (special ")" <?> "")) <?> "") <*> operand)
  let e = if null rest then unmarked e0 else EOpSeq e0 rest
  option e (EAnn e <$> ((key "::" <?> "") *> refuseContext contextInExpr *> pType))
  where
    opAt = here >>= \l -> operator >>= \op -> pure (op, l)
    -- an operand, which a minus before it negates, at the start or after an
    -- operator: x < -0.4 (see 'resolveFixity')
    operand = (<?> "an expression") $ do
      neg <- optionMaybe (tokEq (TVarSym "-"))
      e <- expr10
      pure (maybe e (const (EApp (EVar negated) e)) neg)
    unmarked = \case
      EApp (EVar m) e | m == negated -> negateE "Prelude.negate" e
      e -> e

-- | The mark of an operand with a minus before it, until fixities are
-- resolved: a name no source can write.
negated :: Name
negated = "-negated"

-- | An operand negated by the function given. An integer literal too big for
-- an Int is the negative literal at once, since what negate would take cannot
-- be made: -9223372036854775808 is the least Int. Smaller ones are negated, as
-- in Haskell, which a Num of the program's own can tell.
negateE :: Name -> Expr -> Expr
negateE f = \case
  e | Just lit <- tooBig e -> lit
  e -> EApp (EVar f) e
  where
    tooBig = \case
      ELoc l e -> ELoc l <$> tooBig e
      ELit (LInt n) | n > toInteger (maxBound :: Int) -> Just (ELit (LInt (negate n)))
      _ -> Nothing

expr10 :: Parser Expr
expr10 = locE (blockExpr <|> fexpr)

-- | The expressions that start with a keyword and reach as far right as
-- they can, which may also be the last argument of an application
-- (BlockArguments): when c do ..., forM_ xs \x -> ...
blockExpr :: Parser Expr
blockExpr = choice
  [ lambdaCase
  , lambda
  , letIn
  , try multiWayIf
  , ifThen
  , caseOf
  , EDo . patBinds <$> (key "do" *> block stmt)
  ]
  where
    lambda = do
      key "\\"
      p <- aPat <?> "a pattern"
      ps <- many (aPat <?> "")
      key "->"
      ELam (p : ps) <$> expr
    -- \case, a function of one argument that is a case of it, and \cases, one
    -- of as many as its clauses have (LambdaCase)
    lambdaCase = (key "\\case" *> (ELam [PVar "lcase'"] . ECase (EVar "lcase'") <$> block alternative)) <|> do
      key "\\cases"
      cs <- block (Clause <$> many (aPat <?> "") <*> rhs (key "->"))
      when (null cs) (fail "\\cases needs a clause, which says how many arguments it takes")
      pure (ELamCases cs)
    alternative = Alt <$> altPat <*> rhs (key "->")
    -- if | c -> e | d -> f (MultiWayIf): a case of () with those guards, which
    -- must cover every case as any guards must
    multiWayIf = do
      key "if"
      alts <- guardedAlts (key "->")
      pure (ECase (ECon "()") [Alt PWild (Rhs alts [])])
    letIn = do
      key "let"
      ds <- localDecls
      key "in"
      ELet ds <$> expr
    ifThen = do
      key "if"
      c <- expr
      optional (semi <?> "")
      key "then"
      t <- expr
      optional (semi <?> "")
      key "else"
      EIf c t <$> expr
    caseOf = do
      key "case"
      s <- expr
      key "of"
      ECase s <$> block alternative

stmt :: Parser Stmt
stmt = bind <|> patBind <|> try letStmt <|> (SExpr <$> expr)
  where
    -- after the arrow, what is missing is the action
    bind = do
      x <- try ((var <|> ("_" <$ key "_")) <* key "<-")
      SBind x <$> expr
    patBind = do
      p <- try (sigPat <* key "<-")
      SBindPat p <$> expr
    letStmt = do
      key "let"
      ds <- localDecls
      notFollowedBy (key "in")
      pure (SLet ds)

-- | @p <- e; rest@ binds a variable and matches it: @x <- e; case x of p -> do rest@.
patBinds :: [Stmt] -> [Stmt]
patBinds = \case
  SBindPat p e : rest@(_ : _) ->
    [SBind "_pat" e, SExpr (ECase (EVar "_pat") [Alt p (Rhs [(Nothing, EDo (patBinds rest))] [])])]
  s : rest -> s : patBinds rest
  [] -> []

fexpr :: Parser Expr
fexpr = do
  f <- aExpr
  fs <- many ((Right <$> aExpr <?> "") <|> (Left <$> typeArg <?> ""))
  -- a do, a lambda, a case, an if or a let as the last argument
  final <- optionMaybe (locE blockExpr <?> "")
  pure (foldl apply f (fs ++ maybe [] (pure . Right) final))
  where
    apply g = \case
      Right x -> EApp g x
      Left (l, t) -> ETypeApp g l t

-- | An atom followed by field accesses (@p.pos.x@) and record braces
-- (@C { x = 1 }@ builds, @p { x = 1 }@ updates), which bind tighter than
-- application.
aExpr :: Parser Expr
aExpr = do
  l <- here
  a <- locE $ choice
    [ EVar <$> varId
    -- a hole: the type checker says what goes there
    , (EVar "_" <$ key "_") <?> "identifier"
    , ECon <$> conId
    , fieldLens <$> fieldLabel
    , ELit <$> literal
    , special "[" *> listExpr
    , special "(" *> parenExpr
    ]
  postfix l a
  where
    postfix l a =
      ((here >>= \lf -> proj >>= \f -> postfix l (ELoc lf (EField a f []))) <?> "")
        <|> ((recordBraces <?> "") >>= recordExpr a >>= postfix l . ELoc l)
        <|> pure a

-- | @{ x = e, y, pos.x = e }@: a field without a value is the variable of
-- that name; a path updates a field of a field.
recordBraces :: Parser [([Name], Expr)]
recordBraces = between (special "{") (special "}") $ flip sepBy (special ",") $ do
  l <- here
  x <- fieldId
  path <- (x :) <$> many proj
  v <- optionMaybe (key "=" *> expr)
  case v of
    Just e -> pure (path, e)
    Nothing
      | null (drop 1 path) -> pure (path, ELoc l (EVar x))
      | otherwise -> fail "a field path needs a value"

recordExpr :: Expr -> [([Name], Expr)] -> Parser Expr
recordExpr a fs = case unLoc a of
  ECon k
    | all ((== 1) . length . fst) fs -> pure (ERecCon k [(l, v) | ([l], v) <- fs])
    | otherwise -> fail "field paths are for updates; build the inner record instead"
  _
    | null fs -> fail "an update must change at least one field"
    | otherwise -> update (0 :: Int) a fs
  where
    -- p { pos.x = 1, name = n } is let u = p in u { pos = u.pos { x = 1 }, name = n }
    update depth e paths
      | all ((== 1) . length . fst) paths = pure (ERecUpd e [(l, v) | ([l], v) <- paths] [])
      | otherwise = do
          let u = "_upd" ++ show depth
          fields <- forM (nub [l | (l : _, _) <- paths]) $ \l ->
            case [(rest, v) | (l' : rest, v) <- paths, l' == l] of
              [([], v)] -> pure (l, v)
              subs
                | any (null . fst) subs -> fail ("field " ++ l ++ " is changed twice")
                | otherwise -> (,) l <$> update (depth + 1) (EField (EVar u) l []) subs
          pure (ELet [DBind u [Clause [] (Rhs [(Nothing, e)] [])]] (ERecUpd (EVar u) fields []))

listExpr :: Parser Expr
listExpr = (ECon "[]" <$ special "]") <|> do
  e <- expr
  choice
    [ do key ".."
         hi <- optionMaybe expr
         special "]"
         pure $ maybe (EApp (EVar "Prelude.enumFrom") e) (EApp (EApp (EVar "Prelude.enumFromTo") e)) hi
    , do key "|"
         qs <- qualifier `sepBy1` special ","
         special "]"
         pure (comprehension e qs)
    , do es <- many (special "," *> expr)
         let items = foldr (\x acc -> EApp (EApp (ECon ":") x) acc) (ECon "[]") (e : es)
         case es of
           [next] -> (items <$ special "]") <|> do
             key ".."
             hi <- optionMaybe expr
             special "]"
             pure $ maybe (app2 "Prelude.enumFromThen" e next) (EApp (app2 "Prelude.enumFromThenTo" e next)) hi
           _ -> items <$ special "]"
    ]
  where
    app2 f a b = EApp (EApp (EVar f) a) b

data Qualifier = QGen Pat Expr | QLet [Decl] | QGuard Expr

qualifier :: Parser Qualifier
qualifier = gen <|> letQ <|> (QGuard <$> expr)
  where
    gen = do
      p <- try (sigPat <* key "<-")
      QGen p <$> expr
    letQ = try $ do
      key "let"
      ds <- localDecls
      notFollowedBy (key "in")
      pure (QLet ds)

-- | The translation GHC makes, which means what the Haskell report's does
-- (generators are concatMap, guards are if, and an element that does not
-- match a generator's pattern is skipped) without lists of one element
-- joined with ++: a generator is a foldr whose step is given the rest of
-- the list, puts an element before it or skips to it, and
-- [b | (k, b) <- xs, p k] is foldr (\x r -> case x of (k, b) -> if p k then
-- b : r else r; _ -> r) [] xs. Hago's foldr computes its end first, so a
-- generator inside another is a list of its own followed by the rest with
-- ++, which would otherwise be computed before the inner list is visited.
comprehension :: Expr -> [Qualifier] -> Expr
comprehension e qs0 = go (0 :: Int) Nothing qs0
  where
    -- the list that follows, a variable, or [] for the outermost generator
    end = maybe (ECon "[]") EVar
    go n tl = \case
      [] -> EApp (EApp (ECon ":") e) (end tl)
      QGuard b : qs -> EIf b (go n tl qs) (end tl)
      QLet ds : qs -> ELet ds (go n tl qs)
      QGen p l : qs ->
        let r = "_lr" ++ show n
            body = go (n + 1) (Just r) qs
            step = case unLocP p of
              PVar _ -> ELam [p, PVar r] body
              _ ->
                let x = "_lc" ++ show n
                 in ELam [PVar x, PVar r] (ECase (EVar x) [Alt p (Rhs [(Nothing, body)] []), Alt PWild (Rhs [(Nothing, EVar r)] [])])
            fold = EApp (EApp (EApp (EVar "Prelude.foldr") step) (ECon "[]")) l
         in case tl of
              Nothing -> fold
              Just t -> EApp (EApp (EVar "Prelude.append") fold) (EVar t)

-- | After an opening parenthesis: unit, a tuple constructor, an operator as a
-- value, a section, a parenthesised expression or a tuple.
parenExpr :: Parser Expr
parenExpr = choice
  [ ECon "()" <$ special ")"
  -- (,), (,x), (,x,): a tuple section whose first element is missing
  , do special ","
       rest <- optionMaybe expr `sepBy1` special ","
       special ")"
       tupleSection (Nothing : rest)
  , selector
  , try (opValue <* special ")")
  , try rightSection
  , do
      e <- expr
      choice
        [ do op <- operator <?> ""
             special ")"
             -- marked, so that resolving fixities can check it (see
             -- 'sectionIssue'), and then unmarked
             pure (EApp leftSectionMark (EApp (opExpr op) e))
        -- an operator expression in parentheses stays one operand, which a
        -- section's check can tell from operators side by side: (+ (a + b))
        , special ")" >> pure (case e of
            EOpSeq {} -> EOpSeq e []
            _ -> e)
        , do es <- many1 (special "," *> optionMaybe expr)
             special ")"
             tupleSection (Just e : es)
        ]
  ]
  where
    -- a tuple, or a function of the elements left out (TupleSections):
    -- (x,) is \a -> (x, a)
    tupleSection items = do
      k <- tupleOf (length items)
      let names = ["tsec'" ++ show i | (i, Nothing) <- zip [0 :: Int ..] items]
          args = [maybe (EVar ("tsec'" ++ show i)) id it | (i, it) <- zip [0 :: Int ..] items]
      pure $ if null names then foldl EApp (ECon k) args
        else if length names == length items then ECon k
        else ELam (map PVar names) (foldl EApp (ECon k) args)
    opValue = opExpr <$> (varSym <|> conSym)
    -- (.name) and (.pos.x): the function that reads that field
    selector = do
      fs <- many1 proj
      special ")"
      pure (ELam [PVar "_sel"] (foldl (\x f -> EField x f []) (EVar "_sel") fs))
    rightSection = do
      op <- operator
      when (op == "-") (fail "negation")
      e <- expr
      special ")"
      pure (ELam [PVar "sec'"] (EApp (EApp (opExpr op) (EVar "sec'")) e))

opExpr :: Name -> Expr
opExpr op = if isConName op then ECon op else EVar op

-- | What a left section (e op) is wrapped in until fixities are resolved.
leftSectionMark :: Expr
leftSectionMark = ELam [PVar "lsec'"] (EVar "lsec'")

-- Fixity resolution --------------------------------------------------------

type Fixities = M.Map Name (Assoc, Int)

-- | Resolves operators with the fixities a module declares and those of the
-- modules before it.
resolveFixity :: [(Name, (Assoc, Int))] -> [Decl] -> [Decl]
resolveFixity before ds = map (rDecl (fixitiesWith before ds)) ds

fixitiesWith :: [(Name, (Assoc, Int))] -> [Decl] -> Fixities
fixitiesWith before ds = M.fromList ((":", (AssocR, 5)) : before ++ fixitiesOf ds)

-- | Two operators of one precedence side by side (every operator between
-- them binding tighter) that cannot be grouped, as Haskell says: of
-- different associativities, or neither associative. a <| b |> c could be
-- (a <| b) |> c or a <| (b |> c), and a == b == c means nothing; Haskell
-- refuses both, and so does Hago, instead of guessing.
fixityConflict :: [(Name, (Assoc, Int))] -> [Decl] -> Maybe String
fixityConflict before ds = case concatMap seqConflicts (scopedSeqs fx0 ds) ++ [m | (f, e) <- scopedExprs fx0 ds, Just m <- [sectionIssue f e]] of
  msg : _ -> Just msg
  [] -> Nothing
  where
    fx0 = fixitiesWith before ds
    seqConflicts (fx, ops) =
      let fixOf op = fromMaybe (AssocL, 9) (M.lookup op fx)
          shown op = "`" ++ unqualOp op ++ "' [" ++ assocName (fst (fixOf op)) ++ " " ++ show (snd (fixOf op)) ++ "]"
       in
      [ showLoc l1 ++ ": cannot mix " ++ shown o1 ++ " and " ++ shown o2 ++ " in the same infix expression: add parentheses"
      | (i, (o1, l1)) <- zip [0 :: Int ..] ops
      , (o2, _) <- take 1 [x | (j, x) <- zip [0 ..] ops, j > i, snd (fixOf (fst x)) <= snd (fixOf o1)]
      , let (a1, p1) = fixOf o1
            (a2, p2) = fixOf o2
      , p1 == p2, a1 /= a2 || a1 == AssocN ]
    assocName = \case
      AssocL -> "infixl"
      AssocR -> "infixr"
      AssocN -> "infix"
    unqualOp op = reverse (takeWhile (/= '.') (reverse op)) `orIfEmpty` op
    orIfEmpty a b = if null a then b else a

-- | Every expression, with the fixities where it is: a let or a where may
-- declare its own.
scopedExprs :: Data a => Fixities -> a -> [(Fixities, Expr)]
scopedExprs fx0 x0 = go fx0 x0 []
  where
    -- with what follows, so that no list is appended to again
    go :: Data b => Fixities -> b -> [(Fixities, Expr)] -> [(Fixities, Expr)]
    go fx x acc = case (cast x, cast x) of
      (Just e@(ELet ds b), _) -> let fx' = withLocal ds fx in (fx, e) : go fx' ds (go fx' b acc)
      (Just e@(EDo ss), _) -> (fx, e) : stmts fx ss acc
      (Just e, _) -> (fx, e) : children fx (e :: Expr) acc
      (_, Just (Rhs alts w)) -> let fx' = withLocal w fx in go fx' alts (go fx' w acc)
      _ | Just s <- cast x, const True (s :: String) -> acc
        | otherwise -> children fx x acc
    children :: Data b => Fixities -> b -> [(Fixities, Expr)] -> [(Fixities, Expr)]
    children fx x acc = gmapQr (\f rest -> f rest) acc (go fx) x
    stmts f ss acc = case ss of
      [] -> acc
      SLet ds : rest -> let f' = withLocal ds f in go f' ds (stmts f' rest acc)
      st : rest -> go f st (stmts f rest acc)

-- | The operators of every unresolved operator expression, in order, each
-- with the fixities where it is.
scopedSeqs :: Data a => Fixities -> a -> [(Fixities, [(Name, Loc)])]
scopedSeqs fx x = [(f, map fst rest) | (f, EOpSeq _ rest) <- scopedExprs fx x]

-- | A section whose operand does not bind tighter than its operator, which
-- Haskell refuses: (+ 1 + 2) is not x + (1 + 2), as it would be read
-- written out, and neither is (1 + 2 *) (1 + 2) * x.
sectionIssue :: Fixities -> Expr -> Maybe String
sectionIssue fx e = case e of
  ELam [PVar "sec'"] (EApp (EApp o (EVar "sec'")) operand) -> check o operand AssocR
  EApp mark (EApp o operand) | mark == leftSectionMark -> check o operand AssocL
  _ -> Nothing
  where
    fixOf op = fromMaybe (AssocL, 9) (M.lookup op fx)
    nameOf = \case
      EVar n -> Just n
      ECon n -> Just n
      _ -> Nothing
    check o operand side = do
      op <- nameOf o
      (_, rest) <- opSeq operand
      let (a, p) = fixOf op
      ((o2, l), _) : _ <- Just [r | r@((o2, _), _) <- rest, let (a2, p2) = fixOf o2, not (p2 > p || (p2 == p && a == side && a2 == side))]
      let un n = reverse (takeWhile (/= '.') (reverse n)) `orElse` n
          (written, meant)
            | side == AssocR = ("(" ++ un op ++ " ...)", "x " ++ un op ++ " (...)")
            | otherwise = ("(... " ++ un op ++ ")", "(...) " ++ un op ++ " x")
      pure (showLoc l ++ ": in the section " ++ written ++ ", " ++ un o2 ++ " does not bind tighter than " ++ un op
        ++ ", so it is not " ++ meant ++ ", as a section must be: put the operand in parentheses")
    opSeq = \case
      EOpSeq e0 rest -> Just (e0, rest)
      ELoc _ x -> opSeq x
      _ -> Nothing
    orElse a b = if null a then b else a

-- | The fixities a module declares for its own names: at the top, and in a
-- class for its methods. Those of a let or a where hold there only.
fixitiesOf :: [Decl] -> [(Name, (Assoc, Int))]
fixitiesOf ds = [(op, (a, p)) | DFixity a p ops <- ds ++ concat [b | DClass _ _ _ _ b <- ds], op <- ops]

-- | The fixities in scope in a let or a where: its own, over those around.
withLocal :: [Decl] -> Fixities -> Fixities
withLocal ds fx = M.union (M.fromList [(op, (a, p)) | DFixity a p ops <- ds, op <- ops]) fx

rDecl :: Fixities -> Decl -> Decl
rDecl fx (DBind n cs) = DBind n [Clause ps (rRhs fx r) | Clause ps r <- cs]
rDecl fx (DClass sup c vs deps ds) = DClass sup c vs deps (map (rDecl fx) ds)
rDecl fx (DInstance l ctx c t ds) = DInstance l ctx c t (map (rDecl fx) ds)
rDecl _ d = d

rRhs :: Fixities -> Rhs -> Rhs
rRhs fx0 (Rhs alts w) = Rhs [(rExpr fx <$> g, rExpr fx e) | (g, e) <- alts] (map (rDecl fx) w)
  where fx = withLocal w fx0

rExpr :: Fixities -> Expr -> Expr
rExpr fx = go
  where
    go e = case e of
      EApp mark x | mark == leftSectionMark -> go x
      EApp a b -> EApp (go a) (go b)
      ELam ps b -> ELam ps (go b)
      ELamCases cs -> ELamCases [Clause ps (rRhs fx r) | Clause ps r <- cs]
      ELet ds b -> let fx' = withLocal ds fx in ELet (map (rDecl fx') ds) (rExpr fx' b)
      EIf a b c -> EIf (go a) (go b) (go c)
      ECase s alts -> ECase (go s) [Alt p (rRhs fx r) | Alt p r <- alts]
      EDo ss -> EDo (stmtsR fx ss)
      EOpSeq e0 rest -> climb (go e0) [(op, go x) | (op, x) <- rest]
      EAnn x t -> EAnn (go x) t
      ETypeApp x l t -> ETypeApp (go x) l t
      EField x f c -> EField (go x) f c
      ERecCon k fs -> ERecCon k [(l, go v) | (l, v) <- fs]
      ERecUpd x fs c -> ERecUpd (go x) [(l, go v) | (l, v) <- fs] c
      ELoc l x -> ELoc l (go x)
      _ -> e
    -- a let in a do holds in the statements after it
    stmtsR f = \case
      [] -> []
      SBind x e : rest -> SBind x (rExpr f e) : stmtsR f rest
      SBindPat p e : rest -> SBindPat p (rExpr f e) : stmtsR f rest
      SLet ds : rest -> let f' = withLocal ds f in SLet (map (rDecl f') ds) : stmtsR f' rest
      SExpr e : rest -> SExpr (rExpr f e) : stmtsR f rest
    fixOf (op, _) = fromMaybe (AssocL, 9) (M.lookup op fx)
    prec = snd . fixOf
    climb lhs0 rest0 = let (lhs, rest) = unneg lhs0 rest0 in fst (loop 0 lhs rest)
    -- A minus is negation, of precedence 6, as in Haskell: a negated
    -- operand takes the operators after it that bind tighter (7 and up,
    -- as * and ^) before negate applies, so -2 ^ 2 is -(2 ^ 2) and - a + b
    -- is (-a) + b. After any operator it negates what follows it too:
    -- x < -0.4, and a * -b (which Haskell refuses) is a * (-b).
    unneg x rest =
      let (x', rest1) = operandWith x rest
       in case rest1 of
            [] -> (x', [])
            (op, y) : more -> let (y', more') = unneg y more in (x', (op, y') : more')
    operandWith x rest = case x of
      -- after renaming: the Prelude's names are their own
      EApp (EVar m) operand | m == negated ->
        let (tight, after) = span ((> 6) . prec . fst) rest
            (operand', tight') = unneg operand tight
         in (negateE "negate" (fst (loop 0 operand' tight')), after)
      _ -> (x, rest)
    -- precedence climbing over e0 op1 e1 op2 e2 ...
    loop minP lhs ((op, r) : rest)
      | prec op >= minP =
          let (r', rest') = inner op r rest
           in loop minP (bin op lhs r') rest'
    loop _ lhs rest = (lhs, rest)
    inner op r rest@((op2, _) : _)
      | prec op2 > prec op || (prec op2 == prec op && fst (fixOf op2) == AssocR) =
          let (r', rest') = loop (if prec op2 > prec op then prec op + 1 else prec op) r rest
           in inner op r' rest'
    inner _ r rest = (r, rest)
    -- an operator's application is where the operator is, so that what
    -- it asks of its operands' types is reported there
    bin (op, l) a b = ELoc l (EApp (EApp (opExpr op) a) b)

localDecls :: Parser [Decl]
localDecls = groupClauses . concat <$> block (decl <?> "a declaration")
