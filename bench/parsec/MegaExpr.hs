-- The expressions of expr-input.go, parsed with megaparsec on Text and
-- evaluated (the numbers with L.decimal).
import qualified Data.Text.IO as T
import System.Environment (getArgs)
import Text.Megaparsec
import Text.Megaparsec.Char
import qualified Text.Megaparsec.Char.Lexer as L
import Data.Void (Void)
import qualified Data.Text as T
type Parser = Parsec Void T.Text

data Expr = Num !Int | Var String | Bin !Char Expr Expr | Let String Expr Expr

lexeme :: Parser a -> Parser a
lexeme p = p <* space

symbol :: Char -> Parser Char
symbol c = lexeme (char c)

keyword :: String -> Parser T.Text
keyword k = lexeme (try (string (T.pack k) <* notFollowedBy alphaNumChar)) <?> show k

identifier :: Parser String
identifier = lexeme (try (notFollowedBy (keyword "let" <|> keyword "in") *> some letterChar)) <?> "a name"

number :: Parser Int
number = lexeme (L.decimal)

expr :: Parser Expr
expr = letE <|> sumE

letE :: Parser Expr
letE = do
  _ <- keyword "let"
  v <- identifier
  _ <- symbol '='
  a <- expr
  _ <- keyword "in"
  Let v a <$> expr

sumE, prodE, powE, atom :: Parser Expr
sumE = chainl1 prodE (Bin <$> (symbol '+' <|> symbol '-'))
prodE = chainl1 powE (Bin <$> symbol '*')
powE = chainr1 atom (Bin <$> symbol '^')
atom = (Num <$> number) <|> (Var <$> identifier) <|> between (symbol '(') (symbol ')') expr

program :: Parser [Expr]
program = space *> endBy expr (symbol ';') <* eof

modulus :: Int
modulus = 1000003

eval :: [(String, Int)] -> Expr -> Int
eval env e = case e of
  Num n -> n
  Var v -> maybe 7 id (lookup v env)
  Bin '+' a b -> (eval env a + eval env b) `mod` modulus
  Bin '-' a b -> (eval env a - eval env b) `mod` modulus
  Bin '*' a b -> (eval env a * eval env b) `mod` modulus
  Bin _ a b -> power (eval env a) (eval env b `mod` 4)
  Let v a b -> let x = eval env a in x `seq` eval ((v, x) : env) b

power :: Int -> Int -> Int
power b n = if n == 0 then 1 else (b * power b (n - 1)) `mod` modulus

main :: IO ()
main = do
  [file] <- getArgs
  src <- T.readFile file
  case parse program file src of
    Left err -> putStrLn (errorBundlePretty err)
    Right es -> do
      print (length es)
      print (foldl (\acc x -> (acc + eval [("x", 1), ("y", 2)] x) `mod` modulus) 0 es)

-- megaparsec has no chainl1 and chainr1: Parsec's definitions.
chainl1 :: Parser a -> Parser (a -> a -> a) -> Parser a
chainl1 p op = p >>= rest
  where rest x = (do f <- op; y <- p; rest (f x y)) <|> pure x

chainr1 :: Parser a -> Parser (a -> a -> a) -> Parser a
chainr1 p op = p >>= \x -> (do f <- op; y <- chainr1 p op; pure (f x y)) <|> pure x
