-- The JSON of bench/json-input.go parsed with megaparsec on Text, with
-- Data.Json's grammar (runs of plain characters with takeWhile1P, the
-- number's text with match, as Data.Json does), and its values counted.
import Data.Char (chr, isDigit, isHexDigit, digitToInt, isSpace)
import Data.List (foldl')
import qualified Data.Text as T
import qualified Data.Text.IO as T
import Data.Void (Void)
import System.Environment (getArgs)
import Text.Megaparsec
import Text.Megaparsec.Char

type Parser = Parsec Void T.Text

data Json = JNull | JBool !Bool | JNumber !Double | JString !T.Text | JArray [Json] | JObject [(T.Text, Json)]

document :: Parser Json
document = space *> value <* eof

value :: Parser Json
value = (object <|> array <|> (JString <$> stringLiteral) <|> number <|> constant) <* space <?> "a value"

symbol :: Char -> Parser Char
symbol c = char c <* space

object :: Parser Json
object = JObject <$> between (symbol '{') (symbol '}') (sepBy member (symbol ','))
  where member = (,) <$> (stringLiteral <* space <* symbol ':') <*> value

array :: Parser Json
array = JArray <$> between (symbol '[') (symbol ']') (sepBy value (symbol ','))

constant :: Parser Json
constant = (JNull <$ string (T.pack "null")) <|> (JBool True <$ string (T.pack "true")) <|> (JBool False <$ string (T.pack "false"))

number :: Parser Json
number = do
  (txt, _) <- match (optional (char '-') *> int *> optional frac *> optional ex)
  pure (JNumber (read (T.unpack txt)))
  where
    digits = takeWhileP (Just "a digit") isDigit
    int = (() <$ char '0') <|> (oneOf "123456789" *> (() <$ digits))
    frac = (char '.' <?> "a fraction") *> takeWhile1P (Just "a digit") isDigit
    ex = (oneOf "eE" <?> "an exponent") *> optional (oneOf "+-") *> takeWhile1P (Just "a digit") isDigit

stringLiteral :: Parser T.Text
stringLiteral = T.concat <$> (char '"' *> many piece <* (char '"' <?> "the closing quote"))
  where
    piece = (T.singleton <$> (char '\\' *> escape)) <|> takeWhile1P Nothing plain <?> "a character"
    plain c = c /= '"' && c /= '\\' && c >= ' '
    escape = simple <|> (char 'u' *> unicode) <?> "an escape"
    simple = do
      c <- oneOf "\"\\/bfnrt"
      pure (case c of 'b' -> '\b'; 'f' -> '\f'; 'n' -> '\n'; 'r' -> '\r'; 't' -> '\t'; _ -> c)
    unicode = do
      hi <- hex4
      if hi >= 55296 && hi < 56320
        then do
          lo <- string (T.pack "\\u") *> hex4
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
    Left err -> putStrLn (errorBundlePretty err)
    Right j -> print (countJ j)
