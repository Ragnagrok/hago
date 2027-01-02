# Prelude

The Hago prelude, compiled together with every program.

The class hierarchy is Haskell's with its known mistakes fixed:
  * Functor => Applicative => Monad, and return is just pure.
  * Semigroup => Monoid, and <> is the only way to combine.
  * fail lives in MonadFail, not in Monad.
  * Folding and traversing work on any Foldable or Traversable;
    traverse_ only asks for Applicative, and mapM is traverse.
  * Num is a ring: abs and signum need an order, so they are functions
    on (Ord a, Num a). Decimal literals are overloaded through Fractional.
  * Fractional has fromDouble and Real has toDouble where Haskell has
    fromRational and toRational: a decimal literal is a Double, and
    realToFrac goes through one.
  * No partial functions: head, tail, !!, maximum and minimum return Maybe.
  * No Foldable instance for tuples, so length (1, 2) is a type error.
  * foldl is strict, because the language is.
  * Long monadic loops have MonadRec (tailRecM), and IO is trampolined,
    since a strict language cannot rely on laziness to keep the stack flat.

Its source is [`prelude/Prelude.hgo`](../../prelude/Prelude.hgo).

```haskell
data Maybe a = Nothing | Just a

instance Alternative Maybe
instance Applicative Maybe
instance Each (Maybe a) (Maybe b) a b  -- in Control.Lens
instance TraversableWithIndex () Maybe  -- in Control.Lens
instance MonadPlus Maybe  -- in Control.Monad
instance Hashable a => Hashable (Maybe a)  -- in Data.Hashable
instance FromJson a => FromJson (Maybe a)  -- in Data.Json
instance ToJson a => ToJson (Maybe a)  -- in Data.Json
instance Eq a => Eq (Maybe a)
instance Foldable Maybe
instance Functor Maybe
instance Monad Maybe
instance MonadFail Maybe
instance MonadRec Maybe
instance Semigroup a => Monoid (Maybe a)
instance Ord a => Ord (Maybe a)
instance Read a => Read (Maybe a)
instance Semigroup a => Semigroup (Maybe a)
instance Show a => Show (Maybe a)
instance Arbitrary a => Arbitrary (Maybe a)  -- in Test.QuickCheck
instance Traversable Maybe
```

```haskell
data Either a b = Left a | Right b

instance Applicative (Either e)
instance Each (Either a a) (Either b b) a b  -- in Control.Lens
instance MonadError e (Either e)  -- in Control.Monad.Except
instance Bifunctor Either  -- in Data.Bifunctor
instance (Hashable a, Hashable b) => Hashable (Either a b)  -- in Data.Hashable
instance (FromJson a, FromJson b) => FromJson (Either a b)  -- in Data.Json
instance (ToJson a, ToJson b) => ToJson (Either a b)  -- in Data.Json
instance (Eq a, Eq b) => Eq (Either a b)
instance Functor (Either e)
instance Monad (Either e)
instance MonadRec (Either e)
instance (Ord a, Ord b) => Ord (Either a b)
instance (Read a, Read b) => Read (Either a b)
instance (Show a, Show b) => Show (Either a b)
instance (Arbitrary a, Arbitrary b) => Arbitrary (Either a b)  -- in Test.QuickCheck
```

```haskell
data Ordering = LT | EQ | GT

instance Bounded Ordering
instance Hashable Ordering  -- in Data.Hashable
instance Ix Ordering  -- in Data.Ix
instance Enum Ordering
instance Eq Ordering
instance Monoid Ordering
instance Ord Ordering
instance Read Ordering
instance Semigroup Ordering
instance Show Ordering
instance Arbitrary Ordering  -- in Test.QuickCheck
```

## Functions

```haskell
id :: a -> a
const :: a -> b -> a
flip :: (a -> b -> c) -> b -> a -> c
infixr 9 .
(.) :: (b -> c) -> (a -> b) -> a -> c
infixr 0 $
($) :: (a -> b) -> a -> b
```

```haskell
infixl 1 |>
(|>) :: a -> (a -> b) -> b
```

Application the other way round, as Elm, F# and OCaml write it, for a
pipeline read from top to bottom: xs |> filter even |> sum. It is
Haskell's Data.Function.(&).

```haskell
curry :: ((a, b) -> c) -> a -> b -> c
uncurry :: (a -> b -> c) -> (a, b) -> c
undefined :: a
```

```haskell
infixr 3 &&
(&&) :: Bool -> Lazy Bool -> Bool
```

The second argument is suspended, so these short-circuit.

```haskell
infixr 2 ||
(||) :: Bool -> Lazy Bool -> Bool
not :: Bool -> Bool
otherwise :: Bool
fst :: (a, b) -> a
snd :: (a, b) -> b
maybe :: b -> (a -> b) -> Maybe a -> b
fromMaybe :: a -> Maybe a -> a
```

```haskell
infixr 1 ??
(??) :: Maybe a -> Lazy a -> a
```

What is there, or else the second, which is only computed if it is needed:
Map.lookup k prices ?? 0. Several may go in a row, as in a ?? b ?? 0.

```haskell
either :: (a -> c) -> (b -> c) -> Either a b -> c
```

## Equality, order, showing

```haskell
class Eq a where
  (==) :: a -> a -> Bool
  (/=) :: a -> a -> Bool
```

Methods with a default definition: `(/=)`, `(==)`.

```haskell
class Eq a => Ord a where
  compare :: a -> a -> Ordering
  (<) :: a -> a -> Bool
  (<=) :: a -> a -> Bool
  (>) :: a -> a -> Bool
  (>=) :: a -> a -> Bool
  max :: a -> a -> a
  min :: a -> a -> a
```

Methods with a default definition: `compare`, `(<)`, `(<=)`, `(>)`, `(>=)`, `max`, `min`.

```haskell
class Show a where
  show :: a -> String
  showsPrec :: Int -> a -> String
```

Methods with a default definition: `show`, `showsPrec`.

```haskell
type ShowS = String -> String
```

Text built from the right, as Haskell's: showString "x = " . shows 3 $ ""
is "x = 3". showsPrec gives a String here, so these are for code that
builds with them, and for Numeric's functions, which give a ShowS.

```haskell
shows :: Show a => a -> String -> String
showChar :: Char -> String -> String
showString :: String -> String -> String
showParen :: Bool -> (String -> String) -> String -> String
```

## Semigroups and monoids

```haskell
class Semigroup a where
  (<>) :: a -> Lazy a -> a
```

The right operand is lazy, as for ++.

```haskell
class Semigroup a => Monoid a where
  mempty :: a
  -- All of them, one after the other.
  mconcat :: [a] -> a
```

Methods with a default definition: `mconcat`.

```haskell
infixr 5 ++
(++) :: Semigroup a => a -> Lazy a -> a
```

One after the other: two lists, two Strings, or two values of any other
Semigroup. The second is only computed when it is needed.

```haskell
data Sum a = Sum a

instance Eq a => Eq (Sum a)
instance Num a => Monoid (Sum a)
instance Ord a => Ord (Sum a)
instance Num a => Semigroup (Sum a)
instance Show a => Show (Sum a)
```

```haskell
data Product a = Product a

instance Eq a => Eq (Product a)
instance Num a => Monoid (Product a)
instance Ord a => Ord (Product a)
instance Num a => Semigroup (Product a)
instance Show a => Show (Product a)
```

```haskell
data All = All Bool

instance Eq All
instance Monoid All
instance Ord All
instance Semigroup All
instance Show All
```

```haskell
data Any = Any Bool

instance Eq Any
instance Monoid Any
instance Ord Any
instance Semigroup Any
instance Show Any
```

```haskell
getSum :: Sum a -> a
getProduct :: Product a -> a
getAll :: All -> Bool
getAny :: Any -> Bool
```

## Numbers

```haskell
class Num a where
  (+) :: a -> a -> a
  (-) :: a -> a -> a
  (*) :: a -> a -> a
  negate :: a -> a
  fromInteger :: Int -> a
  -- one that may not fit in an Int, for fromIntegral
  fromBigInteger :: Integer -> a
```

A ring: no abs or signum, which only make sense with an order.

Methods with a default definition: `fromBigInteger`, `(-)`, `negate`.

```haskell
class (Num a, Ord a) => Integral a where
  div :: a -> a -> a
  mod :: a -> a -> a
  quot :: a -> a -> a
  rem :: a -> a -> a
  toInt :: a -> Int
  toInteger :: a -> Integer
  -- whether toInt gives the same number
  fitsInt :: a -> Bool
```

Methods with a default definition: `toInteger`, `fitsInt`.

```haskell
class Num a => Fractional a where
  (/) :: a -> a -> a
  fromDouble :: Double -> a
  recip :: a -> a
```

Methods with a default definition: `recip`.

```haskell
class Fractional a => Floating a where
  pi :: a
  sqrt :: a -> a
  exp :: a -> a
  log :: a -> a
  sin :: a -> a
  cos :: a -> a
  (**) :: a -> a -> a
  tan :: a -> a
  asin :: a -> a
  acos :: a -> a
  atan :: a -> a
  sinh :: a -> a
  cosh :: a -> a
  tanh :: a -> a
  asinh :: a -> a
  acosh :: a -> a
  atanh :: a -> a
```

The functions of analysis. An instance of one's own defines at least pi,
sqrt, exp, log, sin, cos, (**), and asin or atan; the others have
definitions in terms of those.

Methods with a default definition: `tan`, `asin`, `acos`, `atan`, `sinh`, `cosh`, `tanh`, `asinh`, `acosh`, `atanh`.

```haskell
class (Num a, Ord a) => Real a where
  toDouble :: a -> Double
```

The numbers that have a place on the line: what realToFrac converts.

```haskell
class (Real a, Fractional a) => RealFrac a where
  floorExactly :: a -> Maybe Integer
```

The fractions that truncate, round, floor and ceiling make whole. One that
is not exactly a Double says which is the whole number below it.

Methods with a default definition: `floorExactly`.

```haskell
realToFrac :: (Real a, Fractional b) => a -> b
```

One kind of number as another, through a Double: a Float as a Double, an
Int as a Float.

```haskell
abs :: (Ord a, Num a) => a -> a
signum :: (Ord a, Num a) => a -> a
fromIntegral :: (Integral a, Num b) => a -> b
```

```haskell
divMod :: Integral a => a -> a -> (a, a)
```

The quotient and the remainder together: div and mod, and quot and rem.

```haskell
quotRem :: Integral a => a -> a -> (a, a)
```

The quotient and the remainder together: div and mod, and quot and rem.

```haskell
divMaybe :: Integral a => a -> a -> Maybe a
```

div, mod, quot and rem, and Nothing when the divisor is 0, for a divisor
that comes from outside. A division by zero ends the program, as an index
out of range does: a divisor the program computes is not 0, or the
program is wrong.

```haskell
modMaybe :: Integral a => a -> a -> Maybe a
```

div, mod, quot and rem, and Nothing when the divisor is 0, for a divisor
that comes from outside. A division by zero ends the program, as an index
out of range does: a divisor the program computes is not 0, or the
program is wrong.

```haskell
quotMaybe :: Integral a => a -> a -> Maybe a
```

div, mod, quot and rem, and Nothing when the divisor is 0, for a divisor
that comes from outside. A division by zero ends the program, as an index
out of range does: a divisor the program computes is not 0, or the
program is wrong.

```haskell
remMaybe :: Integral a => a -> a -> Maybe a
```

div, mod, quot and rem, and Nothing when the divisor is 0, for a divisor
that comes from outside. A division by zero ends the program, as an index
out of range does: a divisor the program computes is not 0, or the
program is wrong.

```haskell
even :: Integral a => a -> Bool
odd :: Integral a => a -> Bool
subtract :: Num a => a -> a -> a
gcd :: Integral a => a -> a -> a
lcm :: Integral a => a -> a -> a
```

```haskell
asTypeOf :: a -> a -> a
```

x, at the type of y: asTypeOf 3 (1.5 :: Double) is 3.0.

```haskell
seq :: a -> b -> b
```

Haskell's, for code written for it. In Hago the arguments of a function
are computed before it is called, so seq a b is b, after a has been
computed as every argument is, and f $! x is f x; a Lazy value is not
forced by them.

```haskell
infixr 0 $!
($!) :: (a -> b) -> a -> b
```

```haskell
foldr1 :: Foldable t => (a -> a -> a) -> t a -> Maybe a
```

foldr and foldl without a starting value: the first (or last) element
is it, and an empty structure has none, as maximum.

```haskell
foldl1 :: Foldable t => (a -> a -> a) -> t a -> Maybe a
logBase :: Floating a => a -> a -> a
```

```haskell
infixr 8 ^
(^) :: (Num a, Integral b) => a -> b -> a
```

By squaring, in as many steps as n has binary digits; a negative n fails,
as in Haskell, where ^^ is the one that takes it.

```haskell
infixr 8 ^^
(^^) :: (Fractional a, Integral b) => a -> b -> a
```

x to an integer power that may be negative: 2 ^^ (-2) is 0.25.

```haskell
properFraction :: (RealFrac a, Integral b) => a -> (b, a)
```

Whole numbers: towards zero, down, up, and to the nearest, an even one
when it is halfway (round 2.5 is 2), as Haskell's.
The whole part of x, towards zero, and what is left: properFraction 3.75
is (3, 0.75), and properFraction (-3.75) is (-3, -0.75).

```haskell
truncate :: (RealFrac a, Integral b) => a -> b
floor :: (RealFrac a, Integral b) => a -> b
ceiling :: (RealFrac a, Integral b) => a -> b
round :: (RealFrac a, Integral b) => a -> b
```

```haskell
wholeOf :: Integral b => Double -> b
```

A Double with no decimals, of any size.

```haskell
class (RealFrac a, Floating a) => RealFloat a where
  isNaN :: a -> Bool
  isInfinite :: a -> Bool
  isNegativeZero :: a -> Bool
  floatDigits :: a -> Int
  -- The angle of the point (x, y) from the x axis, in (-pi, pi]: atan2 y x,
  -- y first, as in Haskell and Go.
  atan2 :: a -> a -> a
```

The floating-point numbers: NaN, the infinities and -0.0 are among their
values, and floatDigits is how many binary digits they keep (53 for a
Double, 24 for a Float).

Methods with a default definition: `atan2`.

## Functor, Applicative, Monad

```haskell
class Functor f where
  fmap :: (a -> b) -> f a -> f b
  (<$) :: a -> f b -> f a
```

Methods with a default definition: `(<$)`.

```haskell
infixl 4 <$>
(<$>) :: Functor f => (a -> b) -> f a -> f b
```

```haskell
class Functor f => Applicative f where
  pure :: a -> f a
  (<*>) :: f (a -> b) -> f a -> f b
  liftA2 :: (a -> b -> c) -> f a -> f b -> f c
  (*>) :: f a -> Lazy (f b) -> f b
  (<*) :: f a -> f b -> f a
```

Methods with a default definition: `(<*>)`, `liftA2`, `(*>)`, `(<*)`.

```haskell
class Applicative m => Monad m where
  (>>=) :: m a -> (a -> m b) -> m b
  -- A monad that can do better when nobody reads what the first one gives says
  -- so here, and then a line of do with no name for it, or with _, is this too.
  (>>) :: m a -> Lazy (m b) -> m b
```

Methods with a default definition: `(>>)`.

```haskell
class Monad m => MonadFail m where
  fail :: String -> m a
```

```haskell
class Applicative f => Alternative f where
  empty :: f a
  (<|>) :: f a -> Lazy (f a) -> f a
```

```haskell
return :: Monad m => a -> m a
infixr 1 =<<
(=<<) :: Monad m => (a -> m b) -> m a -> m b
join :: Monad m => m (m a) -> m a
when :: Applicative f => Bool -> Lazy (f ()) -> f ()
unless :: Applicative f => Bool -> Lazy (f ()) -> f ()
guard :: Alternative f => Bool -> f ()
```

```haskell
class Monad m => MonadRec m where
  tailRecM :: (a -> m (Either a b)) -> a -> m b
```

In a strict language a monadic loop grows the stack unless the monad can
run it as a loop. MonadRec is that promise (as in PureScript): tailRecM
runs in constant stack. IO is trampolined, so plain recursion in IO is
already safe; for other monads, write long loops with tailRecM.

```haskell
forever :: MonadRec m => m a -> m b
```

## Foldable and Traversable

```haskell
class Foldable t where
  foldr :: (a -> Lazy b -> b) -> b -> t a -> b
  foldMap :: Monoid m => (a -> m) -> t a -> m
  foldl :: (b -> a -> b) -> b -> t a -> b
  toList :: t a -> [a]
  null :: t a -> Bool
```

foldr's accumulator is lazy, so it can stop early on infinite structures.

Methods with a default definition: `foldMap`, `toList`, `foldl`, `null`.

```haskell
class (Functor t, Foldable t) => Traversable t where
  traverse :: Applicative f => (a -> f b) -> t a -> f (t b)
```

```haskell
length :: Foldable t => t a -> Int
sum :: (Foldable t, Num a) => t a -> a
product :: (Foldable t, Num a) => t a -> a
elem :: (Foldable t, Eq a) => a -> t a -> Bool
notElem :: (Foldable t, Eq a) => a -> t a -> Bool
and :: Foldable t => t Bool -> Bool
or :: Foldable t => t Bool -> Bool
any :: Foldable t => (a -> Bool) -> t a -> Bool
all :: Foldable t => (a -> Bool) -> t a -> Bool
maximum :: (Foldable t, Ord a) => t a -> Maybe a
minimum :: (Foldable t, Ord a) => t a -> Maybe a
find :: Foldable t => (a -> Bool) -> t a -> Maybe a
```

```haskell
foldl' :: Foldable t => (b -> a -> b) -> b -> t a -> b
```

foldl, under the name that Haskell gives the one that computes as it goes,
as this one does.

```haskell
concat :: Foldable t => t [a] -> [a]
concatMap :: Foldable t => (a -> [b]) -> t a -> [b]
traverse_ :: (Foldable t, Applicative f) => (a -> f b) -> t a -> f ()
for_ :: (Foldable t, Applicative f) => t a -> (a -> f b) -> f ()
sequenceA_ :: (Foldable t, Applicative f) => t (f a) -> f ()
```

```haskell
mapM_ :: (Foldable t, Monad m) => (a -> m b) -> t a -> m ()
```

The monadic versions keep the rest of the loop inside a continuation,
so it is only built as it runs: long loops stay flat in any monad whose
\>>= is (IO, and transformers over it).

```haskell
forM_ :: (Foldable t, Monad m) => t a -> (a -> m b) -> m ()
sequence_ :: (Foldable t, Monad m) => t (m a) -> m ()
sequenceA :: (Traversable t, Applicative f) => t (f a) -> f (t a)
mapM :: (Traversable t, Applicative f) => (a -> f b) -> t a -> f (t b)
forM :: (Traversable t, Applicative f) => t a -> (a -> f b) -> f (t b)
sequence :: (Traversable t, Applicative f) => t (f a) -> f (t a)
```

## Lists

```haskell
listFoldr :: (a -> Lazy b -> b) -> b -> [a] -> b
listFoldl :: (b -> a -> b) -> b -> [a] -> b
head :: [a] -> Maybe a
tail :: [a] -> Maybe [a]
```

```haskell
append :: [a] -> Lazy [a] -> [a]
```

What ++ means on lists. The second list is only demanded once the first runs out.

```haskell
map :: (a -> b) -> [a] -> [b]
filter :: (a -> Bool) -> [a] -> [a]
reverse :: [a] -> [a]
take :: Int -> [a] -> [a]
drop :: Int -> [a] -> [a]
splitAt :: Int -> [a] -> ([a], [a])
takeWhile :: (a -> Bool) -> [a] -> [a]
dropWhile :: (a -> Bool) -> [a] -> [a]
span :: (a -> Bool) -> [a] -> ([a], [a])
break :: (a -> Bool) -> [a] -> ([a], [a])
infixl 9 !!
(!!) :: [a] -> Int -> Maybe a
zip :: [a] -> [b] -> [(a, b)]
zipWith :: (a -> b -> c) -> [a] -> [b] -> [c]
unzip :: [(a, b)] -> ([a], [b])
zip3 :: [a] -> [b] -> [c] -> [(a, b, c)]
zipWith3 :: (a -> b -> c -> d) -> [a] -> [b] -> [c] -> [d]
unzip3 :: [(a, b, c)] -> ([a], [b], [c])
lookup :: Eq a => a -> [(a, b)] -> Maybe b
repeat :: a -> [a]
replicate :: Int -> a -> [a]
iterate :: (a -> a) -> a -> [a]
cycle :: [a] -> [a]
last :: [a] -> Maybe a
```

```haskell
init :: [a] -> Maybe [a]
```

Everything but the last element.

```haskell
scanl :: (b -> a -> b) -> b -> [a] -> [b]
scanl1 :: (a -> a -> a) -> [a] -> [a]
scanr :: (a -> b -> b) -> b -> [a] -> [b]
scanr1 :: (a -> a -> a) -> [a] -> [a]
until :: (a -> Bool) -> (a -> a) -> a -> a
words :: String -> [String]
lines :: String -> [String]
```

## Characters

```haskell
isSpace :: Char -> Bool
```

White space as Go sees it, and so words and Data.String's strip: what
Haskell's has, and the three ends of a line of Unicode (U+0085, U+2028
and U+2029).

```haskell
isAlpha :: Char -> Bool
isLower :: Char -> Bool
```

```haskell
isUpper :: Char -> Bool
```

A capital, or one of the few letters that are a capital and a small one
together, as 'ǅ'.

```haskell
isDigit :: Char -> Bool
```

```haskell
isAlphaNum :: Char -> Bool
```

A letter or a number of any kind: '٣' and '½' too, which isDigit leaves out.

## Read

```haskell
class Read a where
  readsPrec :: Int -> [Char] -> Maybe (a, [Char])
  -- The whole of a String as a value, with spaces around it: what read
  -- gives. The numbers read a plain one in one step, without readsPrec.
  readWhole :: String -> Maybe a
```

Values that can be read back from what show prints. readsPrec d reads
one at precedence d (11 is an argument of a constructor) from the start of
the text, and gives what is left. Unlike Haskell's read, read says Nothing
when the text is not a value of the type, instead of failing.

Methods with a default definition: `readWhole`.

```haskell
read :: Read a => String -> Maybe a
```

```haskell
expectToken :: String -> [Char] -> Maybe [Char]
```

The text after the token t, if t comes next.

```haskell
readParens :: (Int -> [Char] -> Maybe (a, [Char])) -> Int -> [Char] -> Maybe (a, [Char])
```

A reader that also takes its value in parentheses, at any precedence.

```haskell
rightToMaybe :: Either e a -> Maybe a
```

What is right, without the reason when it is not.

```haskell
readApply :: String -> a -> Int -> [Char] -> Maybe (a, [Char])
```

The constructor's name, at a precedence where an application needs no
parentheses.

```haskell
readArg :: Read a => Maybe (a -> b, [Char]) -> Maybe (b, [Char])
```

## Enum and Bounded

```haskell
class Enum a where
  fromEnum :: a -> Int
  toEnum :: Int -> Maybe a
  succ :: a -> Maybe a
  pred :: a -> Maybe a
  enumFrom :: a -> [a]
  enumFromThen :: a -> a -> [a]
  enumFromTo :: a -> a -> [a]
  enumFromThenTo :: a -> a -> a -> [a]
```

Values that can be counted, and so used in ranges: [a ..], [a, b ..],
[a .. c], [a, b .. c]. Unlike Haskell's, every method is total: toEnum,
succ and pred give Nothing past the ends, so a range of a bounded type
stops at its last value. Double is not an Enum, because a range of
floating-point numbers is not exact; map over a range of Int instead.

Methods with a default definition: `succ`, `pred`, `enumFrom`, `enumFromThen`, `enumFromTo`, `enumFromThenTo`.

```haskell
class Bounded a where
  minBound :: a
  maxBound :: a
```

```haskell
unwords :: [String] -> String
unlines :: [String] -> String
```

## IO

```haskell
print :: Show a => a -> IO ()
putChar :: Char -> IO ()
```

```haskell
getChar :: IO (Maybe Char)
```

The next character of standard input, or Nothing at its end.

```haskell
readLn :: Read a => IO (Maybe a)
```

The next line of standard input read as a value, or Nothing if it is not
one (or there is no line).

```haskell
type FilePath = String
```

A file's name, as Haskell calls it.

```haskell
getContents :: IO String
```

All of standard input.

```haskell
readFile :: String -> IO (Either IOError String)
```

Reading or writing a file can fail, so the error comes back as a value.

```haskell
writeFile :: String -> String -> IO (Either IOError ())
appendFile :: String -> String -> IO (Either IOError ())
```

```haskell
data IOError = IOError { kind :: IOErrorKind, path :: String, message :: String }

instance Eq IOError
instance Show IOError
```

The error of a file: what kind it is, the file, and Go's message, as
"open notes.txt: no such file or directory".

  r <- readFile "notes.txt"
  case r of
    Left e | e.kind == NotFound -> pure ""
    Left e -> putStrLn e.message >> pure ""
    Right s -> pure s

A Go function that returns (T, error) and is declared to give an
Either IOError T gives one too (see the guide's Calling Go).

```haskell
data IOErrorKind = NotFound | PermissionDenied | AlreadyExists | IsADirectory | OtherError

instance Eq IOErrorKind
instance Show IOErrorKind
```

The kind of an error of a file, as Go's errors.Is tells it: fs.ErrNotExist,
fs.ErrPermission, fs.ErrExist and syscall.EISDIR, and OtherError for the
rest, whose message says what it is. The runtime's rt_ioErrorKind gives
the place of each in this list, which has to stay in this order.

```haskell
interact :: (String -> String) -> IO ()
```

The whole of standard input, given to f, and what f gives printed. The
input is read in full first: Hago is strict.

## The compiler's own

Defined by the compiler, not in Hago, and exported as the rest.

```haskell
chr :: Int -> Char
error :: String -> a
getLine :: IO String
ord :: Char -> Int
pack :: [Char] -> String
putStr :: String -> IO ()
putStrLn :: String -> IO ()
unpack :: String -> [Char]
```

## Instances for the types the language has

Also for every tuple up to fifteen elements, as for pairs.

```haskell
instance Alternative []
instance Monoid w => Applicative ((,) w)
instance Applicative ((->) r)
instance Applicative IO
instance Applicative []
instance Bounded ()
instance (Bounded t1, Bounded t2) => Bounded (t1, t2)
instance Bounded Bool
instance Bounded Char
instance Bounded Int
instance Enum ()
instance Enum Bool
instance Enum Char
instance Enum Int
instance Enum Integer
instance Eq ()
instance (Eq t1, Eq t2) => Eq (t1, t2)
instance Eq Bool
instance Eq Char
instance Eq Double
instance Eq Float
instance Eq Int
instance Eq Integer
instance Eq String
instance Eq a => Eq [a]
instance Floating Double
instance Floating Float
instance Foldable []
instance Fractional Double
instance Fractional Float
instance Functor ((,) w)
instance Functor ((->) r)
instance Functor IO
instance Functor []
instance Integral Int
instance Integral Integer
instance Monoid w => Monad ((,) w)
instance Monad ((->) r)
instance Monad IO
instance Monad []
instance MonadFail IO
instance MonadFail []
instance MonadRec IO
instance Monoid ()
instance (Monoid a, Monoid b) => Monoid (a, b)
instance Monoid String
instance Monoid [a]
instance Num Double
instance Num Float
instance Num Int
instance Num Integer
instance Ord ()
instance (Ord t1, Ord t2) => Ord (t1, t2)
instance Ord Bool
instance Ord Char
instance Ord Double
instance Ord Float
instance Ord Int
instance Ord Integer
instance Ord String
instance Ord a => Ord [a]
instance Read ()
instance (Read t1, Read t2) => Read (t1, t2)
instance Read Bool
instance Read Char
instance Read Double
instance Read Float
instance Read Int
instance Read Integer
instance Read String
instance Read a => Read [a]
instance Real Double
instance Real Float
instance Real Int
instance Real Integer
instance RealFloat Double
instance RealFloat Float
instance RealFrac Double
instance RealFrac Float
instance Semigroup ()
instance (Semigroup a, Semigroup b) => Semigroup (a, b)
instance Semigroup String
instance Semigroup [a]
instance Show ()
instance (Show t1, Show t2) => Show (t1, t2)
instance Show Bool
instance Show Char
instance Show Double
instance Show Float
instance Show Int
instance Show Integer
instance Show String
instance Show a => Show [a]
instance Traversable []
```
