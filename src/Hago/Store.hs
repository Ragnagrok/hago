{-# LANGUAGE DefaultSignatures #-}
{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE MagicHash #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeOperators #-}
{-# LANGUAGE UnboxedTuples #-}

-- | How the cache keeps a module: as the binary package would, but each name
-- and each type is written once, and what has it says which it is. A
-- module says the same few names and types thousands of times, so it is
-- a fraction as long, is read in a fraction of the time, and what is read
-- shares them in memory.
--
-- A file is its length and a sum of its bytes, which are looked at before
-- anything is read of it, the names, the types, and what is kept. What is
-- read of a file that has them right is not looked at again.
module Hago.Store (Store (..), Put, Get, later, laterGet, toBytes, fromBytes) where

import Data.Bits (shiftL, shiftR, xor, (.&.), (.|.))
import qualified Data.ByteString as B
import qualified Data.ByteString.Builder as BB
import qualified Data.ByteString.Lazy as BL
import Data.ByteString.Unsafe (unsafeIndex)
import Data.Char (ord)
import qualified Data.IntMap as IM
import qualified Data.Map as M
import qualified Data.Set as S
import Data.Word (Word64, Word8)
import GHC.Arr (Array, listArray, unsafeAt)
import GHC.Exts (Int (..), Int#)
import GHC.Float (castDoubleToWord64, castWord64ToDouble)
import GHC.Generics
import Hago.Core (Type (..))

class Store a where
  put :: a -> Put
  default put :: (Generic a, GStore (Rep a)) => a -> Put
  put = gput . from
  get :: Get a
  default get :: (Generic a, GStore (Rep a)) => Get a
  get = to <$> gget

-- Writing ---------------------------------------------------------------------------

newtype Put = Put (Written -> Written)

data Written = Written
  { wOut :: !BB.Builder
  , wNames :: !(M.Map String Int)
  , wNameList :: [String]          -- ^ the last first
  , wTypes :: !(M.Map Type Int)
  , wTypeList :: [BB.Builder]      -- ^ the last first; each says only those before it
  }

instance Semigroup Put where
  Put f <> Put g = Put (g . f)

instance Monoid Put where
  mempty = Put id

raw :: BB.Builder -> Put
raw b = Put (\w -> w {wOut = wOut w <> b})

toBytes :: Store a => a -> BL.ByteString
toBytes x = BB.toLazyByteString (BB.word64LE (fromIntegral (B.length body)) <> BB.word64LE (summed body)) <> BL.fromStrict body
  where
    Put f = put x
    w = f (Written mempty M.empty [] M.empty [])
    body = BL.toStrict (BB.toLazyByteString (table (map chars (reverse (wNameList w))) <> table (reverse (wTypeList w)) <> wOut w))
    chars = foldMap BB.charUtf8
    -- how many, where each ends, and all of them
    table items =
      let texts = map BB.toLazyByteString items
       in BB.word64LE (fromIntegral (length texts)) <> foldMap (BB.word64LE . fromIntegral) (drop 1 (scanl (+) 0 (map BL.length texts))) <> foldMap BB.lazyByteString texts

-- | Of eight bytes at a time.
summed :: B.ByteString -> Word64
summed b = go 14695981039346656037 0
  where
    n = B.length b
    go :: Word64 -> Int -> Word64
    go h i
      | i + 8 <= n = go ((h `xor` word b i) * 1099511628211 `xor` (h `shiftR` 32)) (i + 8)
      | i < n = go ((h `xor` fromIntegral (unsafeIndex b i)) * 1099511628211) (i + 1)
      | otherwise = h

word :: B.ByteString -> Int -> Word64
word b i = at 0 .|. at 1 .|. at 2 .|. at 3 .|. at 4 .|. at 5 .|. at 6 .|. at 7
  where at k = fromIntegral (unsafeIndex b (i + k)) `shiftL` (8 * k)

-- | What is decoded only if it is looked at, with its length before it.
later :: Put -> Put
later (Put f) = Put $ \w ->
  let w' = f w {wOut = mempty}
      bytes = BB.toLazyByteString (wOut w')
      Put size = put (fromIntegral (BL.length bytes) :: Int)
   in (size w' {wOut = wOut w}) `with` BB.lazyByteString bytes
  where with w b = w {wOut = wOut w <> b}

-- Reading ---------------------------------------------------------------------------

data File = File !B.ByteString !(Array Int String) !(Array Int Type)

newtype Get a = Get (File -> Int# -> (# Int#, a #))

instance Functor Get where
  fmap f (Get g) = Get (\e i -> case g e i of (# j, a #) -> case f a of b -> b `seq` (# j, b #))
  {-# INLINE fmap #-}

instance Applicative Get where
  pure a = Get (\_ i -> (# i, a #))
  {-# INLINE pure #-}
  Get f <*> Get g = Get (\e i -> case f e i of (# j, h #) -> case g e j of (# k, a #) -> case h a of b -> b `seq` (# k, b #))
  {-# INLINE (<*>) #-}

instance Monad Get where
  Get f >>= g = Get (\e i -> case f e i of (# j, a #) -> case g a of Get h -> h e j)
  {-# INLINE (>>=) #-}

-- | Nothing if it is not whole.
fromBytes :: Store a => B.ByteString -> Maybe a
fromBytes file
  | B.length file < 16 || fromIntegral (word file 0) /= B.length b || word file 8 /= summed b = Nothing
  | otherwise = case (get, start) of (Get g, I# i) -> case g env i of (# _, a #) -> Just a
  where
    b = B.drop 16 file
    env = File b names types
    (names, typesAt) = table 0 (text b)
    (types, start) = table typesAt (\(I# i) _ -> case getType of Get g -> case g env i of (# _, t #) -> t)
    table :: Int -> (Int -> Int -> a) -> (Array Int a, Int)
    table i item =
      let n = fromIntegral (word b i) :: Int
          base = i + 8 + 8 * n
          end k = if k < 0 then base else base + fromIntegral (word b (i + 8 + 8 * k))
       in (listArray (0, n - 1) [item (end (k - 1)) (end k) | k <- [0 .. n - 1]], end (n - 1))

text :: B.ByteString -> Int -> Int -> String
text b = go
  where
    go i end
      | i >= end = []
      | otherwise =
          let c = at i
           in if c < 0x80 then toEnum c : go (i + 1) end
              else if c < 0xE0 then toEnum ((c .&. 0x1F) `shiftL` 6 .|. more (i + 1)) : go (i + 2) end
              else if c < 0xF0 then toEnum ((c .&. 0x0F) `shiftL` 12 .|. more (i + 1) `shiftL` 6 .|. more (i + 2)) : go (i + 3) end
              else toEnum ((c .&. 0x07) `shiftL` 18 .|. more (i + 1) `shiftL` 12 .|. more (i + 2) `shiftL` 6 .|. more (i + 3)) : go (i + 4) end
    at i = fromIntegral (unsafeIndex b i) :: Int
    more i = at i .&. 0x3F

laterGet :: Get a -> Get a
laterGet (Get g) = case get of
  Get size -> Get $ \e i -> case size e i of
    (# j, n #) -> case I# j + n of
      I# k -> (# k, case g e j of (# _, a #) -> a #)

byte :: Get Word8
byte = Get (\(File b _ _) i -> case unsafeIndex b (I# i) of w -> w `seq` (case I# i + 1 of I# j -> (# j, w #)))
{-# INLINE byte #-}

-- What there is -----------------------------------------------------------------------

-- | Most are small.
instance Store Int where
  put n
    | n >= 0 && n < 254 = raw (BB.word8 (fromIntegral n))
    | n >= 0 && n < 65536 = raw (BB.word8 254 <> BB.word16LE (fromIntegral n))
    | otherwise = raw (BB.word8 255 <> BB.int64LE (fromIntegral n))
  get = Get (\(File b _ _) i0 ->
    let i = I# i0
        at k = fromIntegral (unsafeIndex b k) :: Int
        n = at i
     in if n < 254 then case i + 1 of I# j -> n `seq` (# j, n #)
        else if n == 254 then case at (i + 1) .|. at (i + 2) `shiftL` 8 of m -> case i + 3 of I# j -> m `seq` (# j, m #)
        else case fromIntegral (word b (i + 1)) of m -> case i + 9 of I# j -> m `seq` (# j, m #))

instance {-# OVERLAPPING #-} Store String where
  put s = Put $ \w -> case M.lookup s (wNames w) of
    Just i -> let Put f = put i in f w
    Nothing ->
      let i = M.size (wNames w)
          Put f = put i
       in f w {wNames = M.insert s i (wNames w), wNameList = s : wNameList w}
  get = Get (\e@(File _ names _) i -> case get of Get g -> case g e i of (# j, I# n #) -> (# j, unsafeAt names (I# n) #))

-- | Those inside it are written before it.
instance Store Type where
  put t = Put $ \w -> case M.lookup t (wTypes w) of
    Just i -> let Put f = put i in f w
    Nothing ->
      let Put inside = putType t
          w' = inside w {wOut = mempty}
          i = M.size (wTypes w')
          Put f = put i
       in f w' {wOut = wOut w, wTypes = M.insert t i (wTypes w'), wTypeList = wOut w' : wTypeList w'}
  get = Get (\e@(File _ _ types) i -> case get of Get g -> case g e i of (# j, I# n #) -> (# j, unsafeAt types (I# n) #))

putType :: Type -> Put
putType t = case t of
  TCon c ts -> raw (BB.word8 0) <> put c <> put ts
  TVar v -> raw (BB.word8 1) <> put v
  TFun a b -> raw (BB.word8 2) <> put a <> put b
  TApp a b -> raw (BB.word8 3) <> put a <> put b
  TMeta n -> raw (BB.word8 4) <> put n

getType :: Get Type
getType = byte >>= \k -> case k of
  0 -> TCon <$> get <*> get
  1 -> TVar <$> get
  2 -> TFun <$> get <*> get
  3 -> TApp <$> get <*> get
  _ -> TMeta <$> get

instance Store Integer where
  put n
    | n >= -1000000000 && n <= 1000000000 = put (0 :: Int) <> put (fromInteger n :: Int)
    | otherwise = put (1 :: Int) <> put (show n)
  get = (get :: Get Int) >>= \k -> if k == 0 then toInteger <$> (get :: Get Int) else read <$> get

instance Store Double where
  put d = raw (BB.word64LE (castDoubleToWord64 d))
  get = Get (\(File b _ _) i -> case castWord64ToDouble (word b (I# i)) of d -> case I# i + 8 of I# j -> d `seq` (# j, d #))

instance Store Char where
  put = put . ord
  get = toEnum <$> get

instance Store Bool
instance Store ()
instance Store a => Store (Maybe a)
instance (Store a, Store b) => Store (Either a b)
instance (Store a, Store b) => Store (a, b)
instance (Store a, Store b, Store c) => Store (a, b, c)
instance (Store a, Store b, Store c, Store d) => Store (a, b, c, d)

instance {-# OVERLAPPABLE #-} Store a => Store [a] where
  put xs = put (length xs) <> foldMap put xs
  get = get >>= times
    where
      times :: Int -> Get [a]
      times n = if n <= 0 then pure [] else (:) <$> get <*> times (n - 1)

instance (Store k, Store a) => Store (M.Map k a) where
  put = put . M.toAscList
  get = M.fromDistinctAscList <$> get

instance Store a => Store (IM.IntMap a) where
  put = put . IM.toAscList
  get = IM.fromDistinctAscList <$> get

instance Store a => Store (S.Set a) where
  put = put . S.toAscList
  get = S.fromDistinctAscList <$> get

-- Any data type ------------------------------------------------------------------------

-- | A constructor is its number, in a byte, and its fields.
class GStore f where
  gput :: f p -> Put
  gget :: Get (f p)

instance GStore V1 where
  gput _ = mempty
  gget = error "a type without values has been kept"

instance GStore U1 where
  gput _ = mempty
  gget = pure U1
  {-# INLINE gget #-}

instance Store a => GStore (K1 i a) where
  gput (K1 a) = put a
  gget = K1 <$> get
  {-# INLINE gget #-}

instance (GStore f, GStore g) => GStore (f :*: g) where
  gput (a :*: b) = gput a <> gput b
  gget = (:*:) <$> gget <*> gget
  {-# INLINE gget #-}

instance GStore f => GStore (C1 c f) where
  gput (M1 a) = gput a
  gget = M1 <$> gget
  {-# INLINE gget #-}

instance GStore f => GStore (S1 c f) where
  gput (M1 a) = gput a
  gget = M1 <$> gget
  {-# INLINE gget #-}

instance GStore (C1 c f) => GStore (D1 d (C1 c f)) where
  gput (M1 a) = gput a
  gget = M1 <$> gget
  {-# INLINE gget #-}

instance (GSum f, GSum g) => GStore (D1 d (f :+: g)) where
  gput (M1 a) = gsum 0 a
  gget = byte >>= \k -> M1 <$> gpick k
  {-# INLINE gget #-}

class GSum f where
  gsum :: Word8 -> f p -> Put
  gpick :: Word8 -> Get (f p)
  gcount :: f p -> Word8

instance (GSum f, GSum g) => GSum (f :+: g) where
  gsum k x = case x of
    L1 a -> gsum k a
    R1 b -> gsum (k + gcount (undefined :: f p)) b
  gpick k =
    let n = gcount (undefined :: f p)
     in if k < n then L1 <$> gpick k else R1 <$> gpick (k - n)
  {-# INLINE gpick #-}
  gcount _ = gcount (undefined :: f p) + gcount (undefined :: g p)
  {-# INLINE gcount #-}

instance GStore f => GSum (C1 c f) where
  gsum k (M1 a) = raw (BB.word8 k) <> gput a
  gpick _ = M1 <$> gget
  {-# INLINE gpick #-}
  gcount _ = 1
  {-# INLINE gcount #-}
