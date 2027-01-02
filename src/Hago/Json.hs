{-# LANGUAGE LambdaCase #-}

-- | JSON, as much as the protocol of editors needs (see "Hago.Lsp").
module Hago.Json (Json (..), parseJson, writeJson, (.:), textOf, intOf, listOf) where

import Data.Char (chr, isDigit, isHexDigit, isSpace, ord)
import Numeric (readHex, showHex)

data Json = Null | Bool Bool | Number Double | Text String | List [Json] | Object [(String, Json)]
  deriving (Eq, Show)

-- | The value under a key, or Null: what is not there is as what is null.
(.:) :: Json -> String -> Json
Object kvs .: k = maybe Null id (lookup k kvs)
_ .: _ = Null

infixl 9 .:

textOf :: Json -> Maybe String
textOf = \case
  Text s -> Just s
  _ -> Nothing

intOf :: Json -> Maybe Int
intOf = \case
  Number d -> Just (round d)
  _ -> Nothing

listOf :: Json -> [Json]
listOf = \case
  List xs -> xs
  _ -> []

parseJson :: String -> Maybe Json
parseJson s = case value (blank s) of
  Just (v, rest) | null (blank rest) -> Just v
  _ -> Nothing

blank :: String -> String
blank = dropWhile isSpace

value :: String -> Maybe (Json, String)
value = \case
  'n' : 'u' : 'l' : 'l' : r -> Just (Null, r)
  't' : 'r' : 'u' : 'e' : r -> Just (Bool True, r)
  'f' : 'a' : 'l' : 's' : 'e' : r -> Just (Bool False, r)
  '"' : r -> (\(t, r') -> (Text t, r')) <$> string r
  '[' : r -> case blank r of
    ']' : r' -> Just (List [], r')
    r' -> items [] r'
  '{' : r -> case blank r of
    '}' : r' -> Just (Object [], r')
    r' -> members [] r'
  s@(c : _) | c == '-' || isDigit c -> number s
  _ -> Nothing
  where
    items done s = value s >>= \(v, r) -> case blank r of
      ',' : r' -> items (v : done) (blank r')
      ']' : r' -> Just (List (reverse (v : done)), r')
      _ -> Nothing
    members done s = case s of
      '"' : r -> string r >>= \(k, r1) -> case blank r1 of
        ':' : r2 -> value (blank r2) >>= \(v, r3) -> case blank r3 of
          ',' : r4 -> members ((k, v) : done) (blank r4)
          '}' : r4 -> Just (Object (reverse ((k, v) : done)), r4)
          _ -> Nothing
        _ -> Nothing
      _ -> Nothing

number :: String -> Maybe (Json, String)
number s = case reads (fixed ++ expo) of
  [(d, "")] -> Just (Number (if negative then negate d else d), rest2)
  _ -> Nothing
  where
    (negative, s0) = case s of
      '-' : r -> (True, r)
      _ -> (False, s)
    (whole, rest0) = span isDigit s0
    (fraction, rest1) = case rest0 of
      '.' : r -> let (ds, r') = span isDigit r in ('.' : ds, r')
      _ -> ("", rest0)
    (expo, rest2) = case rest1 of
      e : r | e `elem` "eE" ->
        let (sign, r1) = case r of
              '-' : r' -> ("-", r')
              '+' : r' -> ("", r')
              _ -> ("", r)
            (ds, r2) = span isDigit r1
         in ("e" ++ sign ++ ds, r2)
      _ -> ("", rest1)
    fixed = whole ++ (if null fraction then ".0" else fraction)

-- | The rest of a string, after its first quote.
string :: String -> Maybe (String, String)
string = go []
  where
    go done = \case
      '"' : r -> Just (reverse done, r)
      '\\' : 'u' : r | Just (n, r') <- unit r -> case r' of
        -- a character out of the first 65536 is written as two
        '\\' : 'u' : r2 | n >= 0xD800, n < 0xDC00, Just (m, r3) <- unit r2, m >= 0xDC00, m < 0xE000 ->
          go (chr (0x10000 + (n - 0xD800) * 0x400 + (m - 0xDC00)) : done) r3
        _ -> go (chr n : done) r'
      '\\' : c : r | Just v <- lookup c escapes -> go (v : done) r
      '\\' : _ -> Nothing
      c : r -> go (c : done) r
      [] -> Nothing
    unit r = case splitAt 4 r of
      (h, r') | length h == 4, all isHexDigit h -> Just (fst (head' (readHex h)), r')
      _ -> Nothing
    head' = \case
      x : _ -> x
      [] -> (0, "")
    escapes = [('"', '"'), ('\\', '\\'), ('/', '/'), ('b', '\b'), ('f', '\f'), ('n', '\n'), ('r', '\r'), ('t', '\t')]

writeJson :: Json -> String
writeJson v = write v ""

write :: Json -> ShowS
write = \case
  Null -> showString "null"
  Bool b -> showString (if b then "true" else "false")
  Number d | d == fromIntegral (round d :: Int) -> shows (round d :: Int)
           | otherwise -> shows d
  Text s -> quoted s
  List xs -> showChar '[' . separated (map write xs) . showChar ']'
  Object kvs -> showChar '{' . separated [quoted k . showChar ':' . write x | (k, x) <- kvs] . showChar '}'
  where
    separated = \case
      [] -> id
      x : xs -> x . foldr (\y r -> showChar ',' . y . r) id xs

quoted :: String -> ShowS
quoted s = showChar '"' . foldr (\c r -> char c . r) id s . showChar '"'
  where
    char = \case
      '"' -> showString "\\\""
      '\\' -> showString "\\\\"
      '\n' -> showString "\\n"
      '\r' -> showString "\\r"
      '\t' -> showString "\\t"
      c | c < ' ' -> showString ("\\u" ++ replicate (4 - length (hex c)) '0' ++ hex c)
        | otherwise -> showChar c
    hex c = showHex (ord c) ""
