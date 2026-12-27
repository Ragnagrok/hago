# Test.Model

Models explored whole, as TLC does with those of TLA+: a
state to start in, the steps that can be taken from each, and a rule that
every state must keep. Where a property of Test.QuickCheck tries a hundred
random cases, this goes through every state that the steps reach, so a
rule that holds is proved, for that model, and one that does not is shown
broken by one of the shortest ways there:

  airlock :: Model Doors Move
  airlock = Model
    { start = Doors {inner = False, outer = False}
    , steps = \d ->
        [(Inner, d {inner = not d.inner}) | d.inner || not d.outer]
          ++ [(Outer, d {outer = not d.outer}) | d.outer || not d.inner]
    , holds = \d -> not (d.inner && d.outer)
    }

  neverBothOpen :: Property
  neverBothOpen = always airlock

It is for what goes wrong in an order that nobody thought of: a protocol,
a lock, orders that are paid and cancelled. A step is one of the things
that may happen next, whoever does it, so two threads are a model whose
steps are those of both. That a state is never stuck is a rule too:
holds = \s -> finished s || not (null (...)), with the steps from s.

States are compared with Ord, and kept in a set: a model that counts
without end has no last state, and needs a bound of its own.

Its source is [`lib/Test/Model.hgo`](../../lib/Test/Model.hgo).

```haskell
data Model s a = Model { start :: s, steps :: s -> [(a, s)], holds :: s -> Bool }
```

A state s to start in, what can happen in each (a says what, and the
state it leaves), and what must be true of every one.

```haskell
data Outcome s a = Proved Int | Broken [(a, s)] | Unknown Int

instance (Eq s, Eq a) => Eq (Outcome s a)
instance (Show s, Show a) => Show (Outcome s a)
```

What exploring a model finds. Proved: the rule holds in every state, and
there are so many. Broken: a state breaks it, and these are the steps to
it from the start, each with the state it leaves; there are none if it is
the start, and no way there is shorter. Unknown: the rule held in that
many states, and there are more.

```haskell
explore :: Ord s => Int -> Model s a -> Outcome s a
```

Goes through the states of a model, the nearest to the start first, and
stops at one that breaks the rule, or having looked at so many.

```haskell
always :: (Ord s, Show s, Show a) => Model s a -> Property
```

The rule of a model as a property, which hago test finds. One that fails
shows the steps to the state that breaks it. It looks at a million states
at most, and fails if there are more: explore takes another limit.
