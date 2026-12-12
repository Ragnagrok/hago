# Control.Lens

Lenses and the rest of the optics, as Haskell's lens library has them, by
name (view, over, set), without its operators.

A lens is a function, as in van Laarhoven's encoding: given what to do
with a part (a -> f b), it does it to the whole (s -> f t). Which f says
what is done: reading (Const), changing (Id), collecting (Const of a
Monoid). So lenses compose with (.), outermost first:

  over (#center . #x) (+ 1) circle
  toListOf (traversed . #name) people
  set (ix 2 . _1) 'z' [('a', 1), ('b', 2), ('c', 3)]

\#name is the lens of the field name, of any record that has it, made by
the compiler. Each optic is a function with a class constraint, which
Hago copies for each functor it is used at, so a lens costs what the
code it stands for would: over (#center . #x) (+ 1) c is
c { center = c.center { x = c.center.x + 1 } }.

Hago has no rank-2 types, so a function that takes an optic takes it at
the functor it uses (view takes a Getting, over an ASetter), and one that
would use it two ways takes two.

Its source is [`lib/Control/Lens.hgo`](../../lib/Control/Lens.hgo).

## The kinds of optics

```haskell
type Lens s t a b = forall f. Functor f => (a -> f b) -> s -> f t
```

Reads one a in an s and changes it into a b, which makes the s a t: a
field, say. Most are Lens' s a, which change a part into one of its type.

```haskell
type Lens' s a = Lens s s a a
```

```haskell
type Traversal s t a b = forall f. Applicative f => (a -> f b) -> s -> f t
```

Any number of a in an s, in order: every element of a list, the element
at an index if there is one.

```haskell
type Traversal' s a = Traversal s s a a
```

```haskell
type Iso s t a b = forall p f. (Profunctor p, Functor f) => p a (f b) -> p s (f t)
```

An s is an a, both ways: a temperature in Celsius and in Fahrenheit.

```haskell
type Iso' s a = Iso s s a a
```

```haskell
type Prism s t a b = forall p f. (Choice p, Applicative f) => p a (f b) -> p s (f t)
```

An s may be an a, and an a is an s: the Just of a Maybe, a constructor of
a type of several.

```haskell
type Prism' s a = Prism s s a a
```

```haskell
type Getter s a = forall r. (a -> Const r a) -> s -> Const r s
```

Reads an a from an s, and only reads: to fst.

```haskell
type Fold s a = forall r. Monoid r => (a -> Const r a) -> s -> Const r s
```

Reads any number of a from an s, and only reads.

```haskell
type Setter s t a b = (a -> Id b) -> s -> Id t
```

Changes the a in an s, and only changes: mapped, sets.

```haskell
type Setter' s a = Setter s s a a
```

```haskell
type Getting r s a = (a -> Const r a) -> s -> Const r s
```

What a function that reads takes: any optic, at the functor that reads.

```haskell
type ASetter s t a b = (a -> Id b) -> s -> Id t
```

What a function that changes takes: any optic, at the functor that changes.

```haskell
type ASetter' s a = ASetter s s a a
```

```haskell
type AReview t b = Tagged b (Id b) -> Tagged t (Id t)
```

What review takes: a prism or an iso, the other way round.

```haskell
type AnIso s t a b = Exchange a b a (Id b) -> Exchange a b s (Id t)
```

What from and withIso take: an iso, taken apart.

```haskell
type APrism s t a b = Market a b a (Id b) -> Market a b s (Id t)
```

What withPrism and matching take: a prism, taken apart.

```haskell
newtype Id a

instance Applicative Id
instance Functor Id
```

The functor that changes: what is done to the part is done.

```haskell
runId :: Id a -> a
```

```haskell
class Profunctor p where
  dimap :: (a -> b) -> (c -> d) -> p b c -> p a d
```

Something that goes from a to b, which can be given what comes before
and after it: functions, and the profunctors prisms and isos are made of.

```haskell
class Profunctor p => Choice p where
  right' :: p a b -> p (Either c a) (Either c b)
```

One that can also go through the Right of an Either, leaving the Left.

```haskell
newtype Tagged s b = Tagged b

instance Choice Tagged
instance Profunctor Tagged
```

A b, as if made from an s: a prism used backwards, to build (review).

```haskell
data Exchange a b s t = Exchange (s -> a) (b -> t)

instance Profunctor (Exchange a b)
```

An iso's two ways, as functions (withIso, from).

```haskell
data Market a b s t = Market (b -> t) (s -> Either t a)

instance Choice (Market a b)
instance Profunctor (Market a b)
```

A prism's two ways, as functions (withPrism, matching): how to build,
and how to take apart.

## Making them

```haskell
lens :: Functor f => (s -> a) -> (s -> b -> t) -> (a -> f b) -> s -> f t
```

From a function that reads the part and one that puts it back.

  lens (.x) (\p v -> p { x = v }) is #x

```haskell
iso :: (Profunctor p, Functor f) => (s -> a) -> (b -> t) -> p a (f b) -> p s (f t)
```

From the two ways.

  iso (\c -> c * 9 / 5 + 32) (\f -> (f - 32) * 5 / 9)

```haskell
prism :: (Choice p, Applicative f) => (b -> t) -> (s -> Either t a) -> p a (f b) -> p s (f t)
```

From how to build an s, and how to take an a out of one, or say what
the s is when it has none (as a t).

```haskell
prism' :: (Choice p, Applicative f) => (b -> s) -> (s -> Maybe a) -> p a (f b) -> p s (f s)
```

The same, for a prism that keeps the type.

```haskell
to :: (s -> a) -> (a -> Const r a) -> s -> Const r s
```

A getter of what the function gives.

  view (_1 . to length) ("abc", 'x')   -- 3

```haskell
folded :: (Foldable t, Monoid r) => (a -> Const r a) -> t a -> Const r (t a)
```

Every element of a Foldable, as a fold.

```haskell
sets :: ((a -> b) -> s -> t) -> (a -> Id b) -> s -> Id t
```

A setter from a function that changes the parts with the one given, as
fmap does.

## Reading

```haskell
view :: ((a -> Const a a) -> s -> Const a s) -> s -> a
```

The part: of a lens, the one there is; of a traversal or a fold, all of
them joined with <> (so of a Monoid).

```haskell
views :: ((a -> Const r a) -> s -> Const r s) -> (a -> r) -> s -> r
```

The function, on the part.

```haskell
toListOf :: ((a -> Const [a] a) -> s -> Const [a] s) -> s -> [a]
```

Every part, in order.

```haskell
preview :: ((a -> Const (First a) a) -> s -> Const (First a) s) -> s -> Maybe a
```

The first part, if there is one.

```haskell
firstOf :: ((a -> Const (First a) a) -> s -> Const (First a) s) -> s -> Maybe a
lastOf :: ((a -> Const (Last a) a) -> s -> Const (Last a) s) -> s -> Maybe a
```

```haskell
has :: ((a -> Const (First a) a) -> s -> Const (First a) s) -> s -> Bool
```

Whether there is a part.

```haskell
hasn't :: ((a -> Const (First a) a) -> s -> Const (First a) s) -> s -> Bool
foldMapOf :: ((a -> Const r a) -> s -> Const r s) -> (a -> r) -> s -> r
foldrOf :: ((a -> Const [a] a) -> s -> Const [a] s) -> (a -> b -> b) -> b -> s -> b
sumOf :: Num a => ((a -> Const [a] a) -> s -> Const [a] s) -> s -> a
productOf :: Num a => ((a -> Const [a] a) -> s -> Const [a] s) -> s -> a
lengthOf :: ((a -> Const [a] a) -> s -> Const [a] s) -> s -> Int
nullOf :: ((a -> Const (First a) a) -> s -> Const (First a) s) -> s -> Bool
anyOf :: ((a -> Const [a] a) -> s -> Const [a] s) -> (a -> Bool) -> s -> Bool
allOf :: ((a -> Const [a] a) -> s -> Const [a] s) -> (a -> Bool) -> s -> Bool
elemOf :: Eq a => ((a -> Const [a] a) -> s -> Const [a] s) -> a -> s -> Bool
```

```haskell
findOf :: ((a -> Const [a] a) -> s -> Const [a] s) -> (a -> Bool) -> s -> Maybe a
```

The first part that is such.

```haskell
maximumOf :: Ord a => ((a -> Const [a] a) -> s -> Const [a] s) -> s -> Maybe a
minimumOf :: Ord a => ((a -> Const [a] a) -> s -> Const [a] s) -> s -> Maybe a
```

## Changing

```haskell
over :: ((a -> Id b) -> s -> Id t) -> (a -> b) -> s -> t
```

The function, on every part.

```haskell
set :: ((a -> Id b) -> s -> Id t) -> b -> s -> t
```

Every part, this value.

```haskell
traverseOf :: ((a -> f b) -> s -> f t) -> (a -> f b) -> s -> f t
```

An action on every part, in order, and the whole with what they give:
traverseOf traversed is traverse.

```haskell
forOf :: ((a -> f b) -> s -> f t) -> s -> (a -> f b) -> f t
```

## Building

```haskell
review :: (Tagged b (Id b) -> Tagged t (Id t)) -> b -> t
```

An s, built from an a through a prism or an iso: review _Just 3 is Just 3.

```haskell
from :: (Profunctor p, Functor f) => (Exchange a b a (Id b) -> Exchange a b s (Id t)) -> p t (f s) -> p b (f a)
```

The iso the other way round.

```haskell
withIso :: (Exchange a b a (Id b) -> Exchange a b s (Id t)) -> ((s -> a) -> (b -> t) -> r) -> r
```

An iso's two ways, given to the function.

```haskell
withPrism :: (Market a b a (Id b) -> Market a b s (Id t)) -> ((b -> t) -> (s -> Either t a) -> r) -> r
```

A prism's two ways, given to the function.

```haskell
matching :: (Market a b a (Id b) -> Market a b s (Id t)) -> s -> Either t a
```

The a, if the prism's s has one, or the s as a t.

## Optics

```haskell
_1 :: Functor f => (a -> f b) -> (a, c) -> f (b, c)
```

A pair's first and second.

```haskell
_2 :: Functor f => (a -> f b) -> (c, a) -> f (c, b)
```

```haskell
both :: Applicative f => (a -> f b) -> (a, a) -> f (b, b)
```

Both of a pair of one type.

```haskell
traversed :: (Traversable t, Applicative f) => (a -> f b) -> t a -> f (t b)
```

Every element of a Traversable.

```haskell
mapped :: Functor g => (a -> Id b) -> g a -> Id (g b)
```

Every element of a Functor, to change.

```haskell
filtered :: Applicative f => (a -> Bool) -> (a -> f a) -> a -> f a
```

The parts that are such: over (traversed . filtered even) (* 10).

```haskell
_head :: Applicative f => (a -> f a) -> [a] -> f [a]
```

The first element of a list, and the last, if there is one.

```haskell
_last :: Applicative f => (a -> f a) -> [a] -> f [a]
_Just :: (Choice p, Applicative f) => p a (f b) -> p (Maybe a) (f (Maybe b))
_Nothing :: (Choice p, Applicative f) => p () (f ()) -> p (Maybe a) (f (Maybe a))
_Left :: (Choice p, Applicative f) => p a (f b) -> p (Either a c) (f (Either b c))
_Right :: (Choice p, Applicative f) => p a (f b) -> p (Either c a) (f (Either c b))
```

```haskell
non :: (Eq a, Profunctor p, Functor f) => a -> p a (f a) -> p (Maybe a) (f (Maybe a))
```

A Maybe a as an a, with Nothing as this value, both ways: in a map of
counts, over (at k . non 0) (+ 1) adds one to a count that may not be
there, and a count of 0 leaves the map.

```haskell
class Ixed m k a | m -> k a where
  ix :: Applicative f => k -> (a -> f a) -> m -> f m
```

The element at an index or key, if there is one.

```haskell
class At m k a | m -> k a where
  at :: Functor f => k -> (Maybe a -> f (Maybe a)) -> m -> f m
```

The value at a key, there or not: set (at k) Nothing deletes it.

## In a state monad

```haskell
use :: MonadState s m => ((a -> Const a a) -> s -> Const a s) -> m a
```

The part of the state.

```haskell
uses :: MonadState s m => ((a -> Const r a) -> s -> Const r s) -> (a -> r) -> m r
```

```haskell
assign :: MonadState s m => ((a -> Id b) -> s -> Id s) -> b -> m ()
```

The part of the state, this value.

```haskell
modifying :: MonadState s m => ((a -> Id b) -> s -> Id s) -> (a -> b) -> m ()
```

The function, on the part of the state.

## Instances for the types the language has

```haskell
instance Choice ->
instance Ixed [a] Int a
instance Profunctor ->
```
