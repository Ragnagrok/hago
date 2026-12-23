# Data.Complex

Complex numbers, as Haskell's Data.Complex: x :+ y is x + iy, of any
RealFloat (Double or Float). They are Num, Fractional and Floating, with
Haskell's formulas; abs and signum, which need an order here, are
magnitude and z / magnitude z instead. magnitude is sqrt (x*x + y*y),
without the scaling GHC does, so that it may overflow where GHC's does
not, past 1e154.

Its source is [`lib/Data/Complex.hgo`](../../lib/Data/Complex.hgo).

```haskell
data Complex a = a :+ a

instance Eq a => Eq (Complex a)
instance RealFloat a => Floating (Complex a)
instance RealFloat a => Fractional (Complex a)
instance RealFloat a => Num (Complex a)
instance Read a => Read (Complex a)
instance Show a => Show (Complex a)
```

```haskell
realPart :: Complex a -> a
imagPart :: Complex a -> a
conjugate :: Num a => Complex a -> Complex a
```

```haskell
mkPolar :: Floating a => a -> a -> Complex a
```

The number of a magnitude and a phase.

```haskell
cis :: Floating a => a -> Complex a
```

The number of magnitude 1 and phase theta: cos theta :+ sin theta.

```haskell
polar :: RealFloat a => Complex a -> (a, a)
```

```haskell
magnitude :: RealFloat a => Complex a -> a
```

How far from 0: sqrt (x * x + y * y), and where a square would be too
large, or too small, for its type, the same of x and y made smaller.

```haskell
phase :: RealFloat a => Complex a -> a
```

The angle from the real axis, in (-pi, pi]; 0 for 0.
