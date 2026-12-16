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
the functor it uses (view takes a Getting, over an ASetter, zoom a
LensLike of Focusing), as lens does. One that uses it two ways takes it
at a functor that does both, ALens or ATraversal, and cloneLens and
cloneTraversal give the optic back.

An indexed optic also tells where each part is: the position in a list,
the key in a map. It takes a p a (f b), where p is either a function,
and it is a plain optic, or an Indexed i, a function also given the
index, which iover, itoListOf and the rest pass:

  iover itraversed (\i x -> i * x) [10, 20, 30]   -- [0, 20, 60]

The index goes through prisms and isos after the optic that gives it,
and lenses and traversals after it drop it, as in lens: itraversed .
_Just has the list's index, itraversed . _1 none.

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
type LensLike f s t a b = (a -> f b) -> s -> f t
```

An optic at the functor f, which is what a function that uses it at one
functor takes: zoom takes a LensLike of Focusing.

```haskell
type LensLike' f s a = LensLike f s s a a
```

```haskell
type ALens s t a b = LensLike (Context a b) s t a b
```

What a function that uses a lens two ways takes: cloneLens gives back the
lens, withLens its two ways.

```haskell
type ALens' s a = ALens s s a a
```

```haskell
type ATraversal s t a b = LensLike (Bazaar a b) s t a b
```

What a function that uses a traversal two ways takes: cloneTraversal
gives back the traversal, and partsOf takes one.

```haskell
type ATraversal' s a = ATraversal s s a a
```

```haskell
type IndexedLens i s t a b = forall p f. (Indexable i p, Functor f) => p a (f b) -> s -> f t
```

Indexed optics: a lens, a traversal, a fold, a getter or a setter that
also tells each part's index i.

```haskell
type IndexedLens' i s a = IndexedLens i s s a a
```

```haskell
type IndexedTraversal i s t a b = forall p f. (Indexable i p, Applicative f) => p a (f b) -> s -> f t
```

```haskell
type IndexedTraversal' i s a = IndexedTraversal i s s a a
```

```haskell
type IndexedFold i s a = forall p r. (Indexable i p, Monoid r) => p a (Const r a) -> s -> Const r s
```

```haskell
type IndexedGetter i s a = forall p r. Indexable i p => p a (Const r a) -> s -> Const r s
```

```haskell
type IndexedSetter i s t a b = forall p. Indexable i p => p a (Id b) -> s -> Id t
```

```haskell
type IndexedGetting i r s a = Indexed i a (Const r a) -> s -> Const r s
```

What the indexed functions that read take, and those that change.

```haskell
type AnIndexedSetter i s t a b = Indexed i a (Id b) -> s -> Id t
```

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

```haskell
newtype Indexed i a b = Indexed (i -> a -> b)

instance Choice (Indexed i)
instance Indexable i (Indexed i)
instance Profunctor (Indexed i)
```

A function also given the index.

```haskell
class Indexable i p | p -> i where
  indexed :: p a b -> i -> a -> b
```

What an indexed optic is given: a function, which does not want the
index, or an Indexed i, which does.

```haskell
data Context a b t = Context (b -> t) a

instance Functor (Context a b)
```

A lens taken apart: the part, and how to put another back (cloneLens).

```haskell
data Bazaar a b t = Bazaar [a] ([b] -> (t, [b]))

instance Applicative (Bazaar a b)
instance Functor (Bazaar a b)
```

A traversal taken apart: the parts in order, and how to put as many back
(cloneTraversal, partsOf), giving those left over.

```haskell
newtype Focusing m c s = Focusing (m (c, s))

instance (Monad m, Monoid c) => Applicative (Focusing m c)
instance Monad m => Functor (Focusing m c)
```

What zoom runs the action in, for each part: the action's result and the
new part, in the monad under the state.

```haskell
newtype Effect m c = Effect (m c)

instance (Monad m, Monoid c) => Monoid (Effect m c)
instance (Monad m, Semigroup c) => Semigroup (Effect m c)
```

What magnify runs the action in, for each part: the results joined.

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

```haskell
indexing :: Indexable Int p => ((a -> Indexing f b) -> s -> Indexing f t) -> p a (f b) -> s -> f t
```

A traversal (or a lens) whose parts are indexed by their position, from
0: itoListOf (indexing both) ('a', 'b') is [(0, 'a'), (1, 'b')].

## Optics used two ways

```haskell
cloneLens :: Functor f => ((a -> Context a b b) -> s -> Context a b t) -> (a -> f b) -> s -> f t
```

The lens back, from one taken at the functor that takes it apart: a
function given an ALens uses it, through cloneLens, both to read and to
change.

  swapWith :: ALens' s a -> ALens' s a -> s -> s
  swapWith l m s = set (cloneLens l) (view (cloneLens m) s) (set (cloneLens m) (view (cloneLens l) s) s)

```haskell
withLens :: ((a -> Context a b b) -> s -> Context a b t) -> ((s -> a) -> (s -> b -> t) -> r) -> r
```

A lens's two ways, given to the function.

```haskell
cloneTraversal :: Applicative f => ((a -> Bazaar a b b) -> s -> Bazaar a b t) -> (a -> f b) -> s -> f t
```

The traversal back, from one taken at the functor that takes it apart.

```haskell
cloneIso :: (Profunctor p, Functor f) => (Exchange a b a (Id b) -> Exchange a b s (Id t)) -> p a (f b) -> p s (f t)
clonePrism :: (Choice p, Applicative f) => (Market a b a (Id b) -> Market a b s (Id t)) -> p a (f b) -> p s (f t)
```

```haskell
partsOf :: Functor f => ((a -> Bazaar a a a) -> s -> Bazaar a a t) -> ([a] -> f [a]) -> s -> f t
```

A traversal's parts as one list, to read or to change at once: set
(partsOf (traversed . _1)) "xyz" [('a', 1), ('b', 2)] is [('x', 1), ('y',
2)]. A shorter list changes the first parts; more are left out.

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

## Indexed

```haskell
class Traversable t => TraversableWithIndex i t | t -> i where
  itraverse :: Applicative f => (i -> a -> f b) -> t a -> f (t b)
```

A Traversable whose elements have an index: a list's or a Seq's or a
Vector's position, a map's key, a Maybe's ().

```haskell
imap :: TraversableWithIndex i t => (i -> a -> b) -> t a -> t b
```

The function, also given each element's index.

```haskell
ifoldMap :: (TraversableWithIndex i t, Monoid r) => (i -> a -> r) -> t a -> r
```

```haskell
itraversed :: (TraversableWithIndex i t, Indexable i p, Applicative f) => p a (f b) -> t a -> f (t b)
```

Every element of a TraversableWithIndex, with its index.

```haskell
imapped :: (TraversableWithIndex i t, Indexable i p) => p a (Id b) -> t a -> Id (t b)
```

```haskell
iix :: (Ixed m k a, Indexable k p, Applicative f) => k -> p a (f a) -> m -> f m
```

ix and at, with the index or the key as the index.

```haskell
iat :: (At m k a, Indexable k p, Functor f) => k -> p (Maybe a) (f (Maybe a)) -> m -> f m
```

```haskell
iover :: (Indexed i a (Id b) -> s -> Id t) -> (i -> a -> b) -> s -> t
```

The function, on every part and its index.

```haskell
iset :: (Indexed i a (Id b) -> s -> Id t) -> (i -> b) -> s -> t
```

Every part, the value for its index.

```haskell
iview :: (Indexed i a (Const (i, a) a) -> s -> Const (i, a) s) -> s -> (i, a)
```

The part and its index.

```haskell
iviews :: (Indexed i a (Const r a) -> s -> Const r s) -> (i -> a -> r) -> s -> r
```

```haskell
itoListOf :: (Indexed i a (Const [(i, a)] a) -> s -> Const [(i, a)] s) -> s -> [(i, a)]
```

Every part with its index, in order.

```haskell
ifoldMapOf :: (Indexed i a (Const r a) -> s -> Const r s) -> (i -> a -> r) -> s -> r
ifoldrOf :: (Indexed i a (Const [(i, a)] a) -> s -> Const [(i, a)] s) -> (i -> a -> b -> b) -> b -> s -> b
```

```haskell
ipreview :: (Indexed i a (Const (First (i, a)) a) -> s -> Const (First (i, a)) s) -> s -> Maybe (i, a)
```

The first part and its index, if there is one.

```haskell
itraverseOf :: (Indexed i a (f b) -> s -> f t) -> (i -> a -> f b) -> s -> f t
```

An action on every part and its index, in order.

```haskell
iforOf :: (Indexed i a (f b) -> s -> f t) -> s -> (i -> a -> f b) -> f t
```

## Optics

```haskell
class Field1 s t a b | s -> t a b where
  _1 :: Functor f => (a -> f b) -> s -> f t
```

A tuple's first, second, third, fourth and fifth, of tuples of up to
five: over _1 show (1, 'a') is ("1", 'a').

```haskell
class Field2 s t a b | s -> t a b where
  _2 :: Functor f => (a -> f b) -> s -> f t
```

```haskell
class Field3 s t a b | s -> t a b where
  _3 :: Functor f => (a -> f b) -> s -> f t
```

```haskell
class Field4 s t a b | s -> t a b where
  _4 :: Functor f => (a -> f b) -> s -> f t
```

```haskell
class Field5 s t a b | s -> t a b where
  _5 :: Functor f => (a -> f b) -> s -> f t
```

```haskell
class Each s t a b | s -> t a b where
  each :: Applicative f => (a -> f b) -> s -> f t
```

Every element of one type: of a tuple of one type, a list, a Maybe, an
Either of one type, a map's values, a Seq, a Vector.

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

## In a state or a reader monad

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

```haskell
zoom :: Monad m => ((t -> Focusing m c t) -> s -> Focusing m c s) -> StateT t m c -> StateT s m c
```

The action, on the part of the state: zoom #player (modifying #hp (+ 1)).
Through a traversal, on each part in turn, the results joined with <>.

```haskell
magnify :: Monad m => ((t -> Const (Effect m c) t) -> s -> Const (Effect m c) s) -> ReaderT t m c -> ReaderT s m c
```

The action, reading the part of the environment: magnify #config (asks
\#port). Through a fold, on each part, the results joined with <>.

## Instances for the types the language has

```haskell
instance Choice ->
instance Each (a, a) (b, b) a b
instance Each (a, a, a) (b, b, b) a b
instance Each (a, a, a, a) (b, b, b, b) a b
instance Each (a, a, a, a, a) (b, b, b, b, b) a b
instance Each [a] [b] a b
instance Field1 (a, x2) (b, x2) a b
instance Field1 (a, x2, x3) (b, x2, x3) a b
instance Field1 (a, x2, x3, x4) (b, x2, x3, x4) a b
instance Field1 (a, x2, x3, x4, x5) (b, x2, x3, x4, x5) a b
instance Field2 (x1, a) (x1, b) a b
instance Field2 (x1, a, x3) (x1, b, x3) a b
instance Field2 (x1, a, x3, x4) (x1, b, x3, x4) a b
instance Field2 (x1, a, x3, x4, x5) (x1, b, x3, x4, x5) a b
instance Field3 (x1, x2, a) (x1, x2, b) a b
instance Field3 (x1, x2, a, x4) (x1, x2, b, x4) a b
instance Field3 (x1, x2, a, x4, x5) (x1, x2, b, x4, x5) a b
instance Field4 (x1, x2, x3, a) (x1, x2, x3, b) a b
instance Field4 (x1, x2, x3, a, x5) (x1, x2, x3, b, x5) a b
instance Field5 (x1, x2, x3, x4, a) (x1, x2, x3, x4, b) a b
instance Indexable i ->
instance Ixed [a] Int a
instance Profunctor ->
instance TraversableWithIndex Int []
```
