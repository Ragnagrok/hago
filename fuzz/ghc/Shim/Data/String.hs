-- | Hago's Data.String by its definition: Data.List's and Data.Text's.
module Shim.Data.String where

import qualified Data.Char as C
import qualified Data.List as L
import qualified Data.Text as T
import Prelude hiding (concat)
import qualified Prelude as P

text :: (T.Text -> T.Text) -> String -> String
text f = T.unpack . f . T.pack

both :: (T.Text, T.Text) -> (String, String)
both (a, b) = (T.unpack a, T.unpack b)

length :: String -> Int
length = P.length

concat :: [String] -> String
concat = P.concat

uncons :: String -> Maybe (Char, String)
uncons = L.uncons

null :: String -> Bool
null = P.null

elem :: Char -> String -> Bool
elem = P.elem

isPrefixOf, isSuffixOf, isInfixOf :: String -> String -> Bool
isPrefixOf = L.isPrefixOf
isSuffixOf = L.isSuffixOf
isInfixOf = L.isInfixOf

stripPrefix, stripSuffix :: String -> String -> Maybe String
stripPrefix = L.stripPrefix
stripSuffix p = fmap P.reverse . L.stripPrefix (P.reverse p) . P.reverse

strip, stripStart, stripEnd, toLower, toUpper, reverse :: String -> String
strip = text T.strip
stripStart = text T.stripStart
stripEnd = text T.stripEnd
toLower = P.map C.toLower
toUpper = P.map C.toUpper
reverse = P.reverse

take, drop, takeEnd, dropEnd :: Int -> String -> String
take = P.take
drop = P.drop
takeEnd n = text (T.takeEnd n)
dropEnd n = text (T.dropEnd n)

map :: (Char -> Char) -> String -> String
map = P.map

filter, takeWhile, dropWhile, takeWhileEnd, dropWhileEnd :: (Char -> Bool) -> String -> String
filter = P.filter
takeWhile = P.takeWhile
dropWhile = P.dropWhile
takeWhileEnd f = text (T.takeWhileEnd f)
dropWhileEnd f = text (T.dropWhileEnd f)

any, all :: (Char -> Bool) -> String -> Bool
any = P.any
all = P.all

intercalate :: String -> [String] -> String
intercalate = L.intercalate

replicate :: Int -> String -> String
replicate n s = P.concat (P.replicate n s)

replace :: String -> String -> String -> String
replace a b = text (T.replace (T.pack a) (T.pack b))

splitOn :: String -> String -> [String]
splitOn a = P.map T.unpack . T.splitOn (T.pack a) . T.pack

span, break :: (Char -> Bool) -> String -> (String, String)
span = P.span
break = P.break

justifyLeft, justifyRight :: Int -> Char -> String -> String
justifyLeft n c = text (T.justifyLeft n c)
justifyRight n c = text (T.justifyRight n c)

breakOn :: String -> String -> (String, String)
breakOn p = both . T.breakOn (T.pack p) . T.pack

count :: String -> String -> Int
count p = T.count (T.pack p) . T.pack
