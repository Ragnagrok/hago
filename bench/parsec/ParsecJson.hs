-- The JSON of bench/json-input.go parsed with Parsec on Text, with
-- Data.Json's grammar, and its values counted.
import Data.Char (chr, isDigit, isHexDigit, digitToInt)
import Data.List (foldl')
import qualified Data.Text as T
import qualified Data.Text.IO as T
import System.Environment (getArgs)
import Text.Parsec
import Text.Parsec.Text (Parser)

data Json = JNull | JBool !Bool | JNumber !Double | JString !T.Text | JArray [Json] | JObject [(T.Text, Json)]

document :: Parser Json
document = spaces *> value <* eof

value :: Parser Json
value = (object <|> array <|> (JString <$> stringLiteral) <|> number <|> constant) <* spaces <?> "a value"

symbol :: Char -> Parser Char
symbol c = char c <* spaces

object :: Parser Json
object = JObject <$> between (symbol '{') (symbol '}') (sepBy member (symbol ','))
  where member = (,) <$> (stringLiteral <* spaces <* symbol ':') <*> value

array :: Parser Json
array = JArray <$> between (symbol '[') (symbol ']') (sepBy value (symbol ','))

constant :: Parser Json
constant = (JNull <$ string "null") <|> (JBool True <$ string "true") <|> (JBool False <$ string "false")

number :: Parser Json
number = do
  s <- option "" (string "-")
  i <- string "0" <|> ((:) <$> oneOf "123456789" <*> many digit)
  f <- option "" ((:) <$> (char '.' <?> "a fraction") <*> many1 digit)
  e <- option "" (do c <- oneOf "eE" <?> "an exponent"; sg <- option "" (pure <$> oneOf "+-"); ds <- many1 digit; pure (c : sg ++ ds))
  pure (JNumber (read (s ++ i ++ f ++ e)))

stringLiteral :: Parser T.Text
stringLiteral = T.pack <$> (char '"' *> many piece <* (char '"' <?> "the closing quote"))
  where
    piece = (char '\\' *> escape) <|> satisfy plain <?> "a character"
    plain c = c /= '"' && c /= '\\' && c >= ' '
    escape = simple <|> (char 'u' *> unicode) <?> "an escape"
    simple = do
      c <- oneOf "\"\\/bfnrt"
      pure (case c of 'b' -> '\b'; 'f' -> '\f'; 'n' -> '\n'; 'r' -> '\r'; 't' -> '\t'; _ -> c)
    unicode = do
      hi <- hex4
      if hi >= 55296 && hi < 56320
        then do
          lo <- string "\\u" *> hex4
          if lo >= 56320 && lo < 57344
            then pure (chr (65536 + (hi - 55296) * 1024 + (lo - 56320)))
            else fail "the second half of a surrogate pair"
        else pure (chr hi)
    hex4 = foldl' (\n d -> n * 16 + d) 0 <$> count 4 (digitToInt <$> satisfy isHexDigit <?> "a hex digit")

countJ :: Json -> (Int, Int)
countJ j = case j of
  JArray xs -> foldl' (\(n, s) x -> let (a, b) = countJ x in (n + a, s + b)) (1, 0) xs
  JObject kvs -> foldl' (\(n, s) (_, x) -> let (a, b) = countJ x in (n + a, s + b + 1)) (1, 0) kvs
  JString _ -> (1, 1)
  _ -> (1, 0)

main :: IO ()
main = do
  [file] <- getArgs
  src <- T.readFile file
  case parse document file src of
    Left err -> print err
    Right j -> print (countJ j)
