module Shim.Data.ByteString (module Data.ByteString, module Shim.Data.ByteString) where

import Data.ByteString hiding (breakEnd, head, init, isValidUtf8, last, maximum, minimum, tail)
import qualified Data.ByteString as B
import qualified Data.Text as T
import qualified Data.Text.Encoding as T
import qualified Data.Text.Encoding.Error as T
import Data.Word
import Prelude (Bool, Either (..), Maybe (..), String, const, either, (.))

some :: (ByteString -> b) -> ByteString -> Maybe b
some f b = if B.null b then Nothing else Just (f b)

head, last, maximum, minimum :: ByteString -> Maybe Word8
head = some B.head
last = some B.last
maximum = some B.maximum
minimum = some B.minimum

tail, init :: ByteString -> Maybe ByteString
tail = some B.tail
init = some B.init

breakEnd :: (Word8 -> Bool) -> ByteString -> (ByteString, ByteString)
breakEnd = B.breakEnd

encodeUtf8 :: String -> ByteString
encodeUtf8 = T.encodeUtf8 . T.pack

decodeUtf8 :: ByteString -> Maybe String
decodeUtf8 = either (const Nothing) (Just . T.unpack) . T.decodeUtf8'

decodeUtf8Lenient :: ByteString -> String
decodeUtf8Lenient = T.unpack . T.decodeUtf8With T.lenientDecode

isValidUtf8 :: ByteString -> Bool
isValidUtf8 = B.isValidUtf8
