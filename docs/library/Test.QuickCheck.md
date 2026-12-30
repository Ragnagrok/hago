# Test.QuickCheck

Properties tested on random values, as Haskell's QuickCheck (Claessen and
Hughes, "QuickCheck: a lightweight tool for random testing of Haskell
programs", 2000). A property is a function whose result says whether it
holds; quickCheck gives it a hundred random arguments, and if one makes
it fail, shrinks that argument to a smaller one that still does:

  prop_reverse :: [Int] -> Bool
  prop_reverse xs = reverse (reverse xs) == xs

  quickCheck prop_reverse      -- +++ OK, passed 100 tests.

A type gives its random values and how to shrink one with Arbitrary; a
property can pick its own with forAll. A property that fails with an
error, a division by zero or the like does not hold, and is shrunk too.
One without arguments is an example, and is tested once. One that has to
run an action is made with ioProperty.

hago test finds the properties of a project, in the modules whose file is
named as QueueTest.hgo, and runs them. runTests checks a list of them by
name and ends the program with status 1 if one does not hold, for a test
suite that is a program.

What is not here: CoArbitrary (random functions), labels and coverage,
modifiers but Positive, NonNegative, NonZero and NonEmptyList,
and Template Haskell's quickCheckAll, which hago test stands for.

Its source is [`lib/Test/QuickCheck.hgo`](../../lib/Test/QuickCheck.hgo).

## Generators

```haskell
newtype Gen a

instance Applicative Gen
instance Functor Gen
instance Monad Gen
```

A random value, given a size (how large a list or a number may be) and a
generator of random numbers.

```haskell
generate :: Gen a -> IO a
```

A value, at size 30.

```haskell
sample :: Show a => Gen a -> IO ()
```

Eleven values, at sizes from 0 to 20, printed.

```haskell
choose :: Random a => (a, a) -> Gen a
```

A value from lo to hi, both included.

```haskell
elements :: [a] -> Gen a
```

One of the values, which must not be none.

```haskell
oneof :: [Gen a] -> Gen a
```

One of the generators, which must not be none.

```haskell
frequency :: [(Int, Gen a)] -> Gen a
```

One of the generators, each as often as its weight says.

```haskell
sized :: (Int -> Gen a) -> Gen a
```

A generator that depends on the size.

```haskell
getSize :: Gen Int
```

```haskell
resize :: Int -> Gen a -> Gen a
```

The generator at another size.

```haskell
listOf :: Gen a -> Gen [a]
```

A list as long as the size at most.

```haskell
listOf1 :: Gen a -> Gen [a]
```

The same, not empty.

```haskell
vectorOf :: Int -> Gen a -> Gen [a]
```

A list of k values.

```haskell
suchThat :: Gen a -> (a -> Bool) -> Gen a
```

A value for which p holds, trying again, at a larger size, until one does.

## Arbitrary values

```haskell
class Arbitrary a where
  arbitrary :: Gen a
  shrink :: a -> [a]
```

A type's random values, and the smaller values to try in place of one
that makes a property fail, smallest first.

Methods with a default definition: `shrink`.

```haskell
newtype Positive a = Positive { getPositive :: a }

instance Eq a => Eq (Positive a)
instance Ord a => Ord (Positive a)
instance Show a => Show (Positive a)
instance (Num a, Ord a, Arbitrary a) => Arbitrary (Positive a)
```

Arguments that only have some of a type's values, as in Haskell's
QuickCheck: a property of a (Positive n) is tested with an n above 0.

```haskell
newtype NonNegative a = NonNegative { getNonNegative :: a }

instance Eq a => Eq (NonNegative a)
instance Ord a => Ord (NonNegative a)
instance Show a => Show (NonNegative a)
instance (Num a, Ord a, Arbitrary a) => Arbitrary (NonNegative a)
```

```haskell
newtype NonZero a = NonZero { getNonZero :: a }

instance Eq a => Eq (NonZero a)
instance Ord a => Ord (NonZero a)
instance Show a => Show (NonZero a)
instance (Num a, Eq a, Arbitrary a) => Arbitrary (NonZero a)
```

```haskell
newtype NonEmptyList a = NonEmpty { getNonEmpty :: [a] }

instance Eq a => Eq (NonEmptyList a)
instance Ord a => Ord (NonEmptyList a)
instance Show a => Show (NonEmptyList a)
instance Arbitrary a => Arbitrary (NonEmptyList a)
```

```haskell
shrinkIntegral :: Integral a => a -> [a]
```

0, then numbers between it and x, closer to x each time; and -x for a
negative x.

```haskell
shrinkList :: (a -> [a]) -> [a] -> [[a]]
```

Lists without chunks of half their length, then a quarter, down to one
element; then with one element shrunk.

## Properties

```haskell
newtype Property

instance Testable Property
```

```haskell
class Testable p where
  property :: Lazy p -> Property
```

What can be tested: a Bool, a Property, and a function of an argument
that is Arbitrary to one of them. What it is given is computed when the
test runs, so in property (parse "1+" === Right 1) a parse that fails with
an error is a test that does not hold, and the others of runTests still run.

```haskell
forAll :: (Show a, Testable b) => Gen a -> (a -> b) -> Property
```

The property, for values of the generator, which are not shrunk.

```haskell
forAllShrink :: (Show a, Testable b) => Gen a -> (a -> [a]) -> (a -> b) -> Property
```

The property, for values of the generator, shrunk with shr.

```haskell
infixr 0 ==>
(==>) :: Testable p => Bool -> Lazy p -> Property
```

The property, tested only where the condition holds: the others are
discarded, and do not count. The property is Lazy, as && takes its
second argument, so that it is not computed where the condition does not
hold (y /= 0 ==> div x y > 0).

```haskell
infix 4 ===
(===) :: (Eq a, Show a) => a -> a -> Property
```

Equal, and both shown if they are not.

```haskell
infix 4 =/=
(=/=) :: (Eq a, Show a) => a -> a -> Property
```

Different, and both shown if they are equal.

```haskell
infixr 1 .&&.
(.&&.) :: (Testable p, Testable q) => Lazy p -> Lazy q -> Property
```

Both hold. The second is not tested when the first fails, and what is
shown is the one that failed: a === b .&&. c === d.

```haskell
infixr 1 .||.
(.||.) :: (Testable p, Testable q) => Lazy p -> Lazy q -> Property
```

One of them holds: the second is tried only if the first does not.

```haskell
conjoin :: Testable p => [p] -> Property
```

All of them hold.

```haskell
counterexample :: Testable p => Lazy String -> p -> Property
```

The property, with a line to show when it fails.

```haskell
ioProperty :: Testable p => Lazy (IO p) -> Property
```

What an action finds, for a test of a program's actions:

  savedIsRead :: String -> Property
  savedIsRead s = ioProperty $ do
    got <- withSystemTempFile "notes" (\path h -> do
      hPutStr h s
      hClose h
      readFile path)
    pure (got === Right (Right s))

The action runs once for each test, and again for each smaller argument
tried after a failure. If it fails, with an error, the property does not
hold. The arguments of a property it gives are not shrunk, since the
action would not run again for them: take them outside.

```haskell
withMaxSuccess :: Testable p => Int -> p -> Property
```

As many tests as these are enough, and not a hundred: for a property that takes long, as one with a database.

## Running them

```haskell
data Args
  = Args { maxSuccess :: Int, maxSize :: Int, maxShrinks :: Int, replay :: Maybe Int, chatty :: Bool }
```

How many tests pass for a property with arguments to hold, the largest
size, how many smaller arguments to try at most, a seed to repeat a run
with (a run that fails gives its seed), and whether to print what was
found, which the Result has anyway.

```haskell
stdArgs :: Args
```

```haskell
data Result
  = Success { numTests :: Int, output :: String }
  | GaveUp { numTests :: Int, output :: String }
  | Failure { numTests :: Int, output :: String }

instance Eq Result
instance Show Result
```

Held, gave up (too many tests discarded by ==>), or failed, with how many
tests passed, or with the one that failed, and what quickCheck prints.

```haskell
isSuccess :: Result -> Bool
quickCheck :: Testable p => p -> IO ()
quickCheckWith :: Testable p => Args -> p -> IO ()
quickCheckResult :: Testable p => p -> IO Result
quickCheckWithResult :: Testable p => Args -> p -> IO Result
```

```haskell
runTests :: [(String, Property)] -> IO ()
```

Each property, by name, and the program ends with status 1 if one of them
does not hold: a test suite.

  main = runTests
    [ ("reverse twice", property prop_reverse)
    , ("sort keeps the length", property prop_sortLength) ]

## Instances for the types the language has

```haskell
instance Arbitrary ()
instance (Arbitrary a, Arbitrary b) => Arbitrary (a, b)
instance (Arbitrary a, Arbitrary b, Arbitrary c) => Arbitrary (a, b, c)
instance (Arbitrary a, Arbitrary b, Arbitrary c, Arbitrary d) => Arbitrary (a, b, c, d)
instance Arbitrary Bool
instance Arbitrary Char
instance Arbitrary Double
instance Arbitrary Float
instance Arbitrary Int
instance Arbitrary Integer
instance Arbitrary String
instance Arbitrary a => Arbitrary [a]
instance (Arbitrary a, Show a, Testable b) => Testable (a -> b)
instance Testable Bool
```
