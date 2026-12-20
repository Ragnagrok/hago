# Records and lenses

```haskell
data Point = Point { x, y :: Double }
data Person = Person { name :: String, age :: Int, home :: Point }
data Company = Company { name :: String, staff :: [Person] }   -- name again: fine

ana = Person { name = "Ana", age = 30, home = Point { x = 1.0, y = 2.0 } }

ana.name                      -- "Ana"
map (.age) acme.staff         -- a field as a function
ana { age = 31 }              -- an update
ana { home.x = 3.5 }          -- an update of a field of a field
area (Circle { radius }) = 3.0 * radius * radius   -- match some fields
```

Haskell's records have well-known problems. Hago avoids each of them:

- **Fields are not functions.** In Haskell a field declares a top-level function, so two types
  in the same module cannot both have a `name`, and no one else can use that name. In Hago a
  field belongs to its type. You read it with `p.name`, and the type of `p` says which `name` it
  is. When you need a function, `(.name)` is one.
- **Reading a field cannot fail.** Haskell accepts `radius s` for a `Square` and fails at run
  time. Hago accepts `s.radius`, and an update of `radius`, only if every constructor of the type
  has that field. Otherwise it asks you to match on the constructor.
- **Building a record requires every field.** Haskell only warns about a missing field and
  leaves an error in its place. Hago refuses to compile it.
- **Fields respect abstraction.** A type exported without `(..)` keeps its fields hidden too. One
  whose module exports the constructors has its fields everywhere: a module that gets such a value
  reads `item.size` with nothing to import, as Go does. Where the type is not known, as in
  `\x -> x.size` alone, it is looked for among those whose constructors are imported, and if
  none has the field, among the rest.
- **Nested updates are short.** `p { home.x = 3.5 }` instead of
  `p { home = (home p) { x = 3.5 } }`.

Field puns work in patterns and when building (`Person { name, age }`), and `C {}` matches any
`C`. As in GHC's `OverloadedRecordDot`, a dot with no space on either side is a field access, so
`f.g` is no longer a composition; write `f . g`.

## Functions over every record with a field

A function that reads or updates a field of a value whose type it does not know works for every
record type that has the field. Its type says which fields it needs, in braces before the type
that has them:

```haskell
greet p = "hi " ++ p.name           -- greet :: { name :: String } r => r -> String

describe :: { name :: String, age :: Int } r => r -> String
describe p = p.name ++ " (" ++ show p.age ++ ")"

birthday p = p { age = p.age + 1 }   -- birthday :: { age :: Int } r => r -> r

greet ana; greet acme                -- a Person and a Company
```

This is not a class to write, nor a string at the type level as in GHC's `HasField`, and records
stay what they are, nominal types; only the functions are general. The type of each call chooses
the field when the program is compiled, as specialisation chooses every instance, so `greet ana`
calls the `greet` for `Person`, which reads the field of a Go struct: there is no dictionary and
no lookup when the program runs. A type has the field when every constructor of it has it, and
only where its fields are visible: a type exported without `(..)` does not have them for a
function from elsewhere either. The errors say which type lacks which field, which function
needs it, and which types have it:

```
main.hgo:12:13: in main: Company has no field age
   |
12 |   putStrLn (describe (Company "Acme" []))
   |             ^^^^^^^^

describe needs it:

    describe :: { name :: String, age :: Int } a => a -> String

Person has it.
```

When only one type in scope has the field, a value whose type is not known yet is of that type,
as it is without this. When several do and nothing ever says which (`map (.name) []`), the
compiler asks for an annotation. Arguments that are lambdas are checked after the others: in
`map (.name) people`, the type of `people` is known before `(.name)` is checked, and the field
is that type's. An update through a function over every record keeps the record's type; one that
changes a type parameter (below) needs the type to be known.

As in Haskell 98, an update can change a type parameter that only the updated fields mention:
setting the `item` of a `Box Int` to a string gives a `Box String`.

## Lenses

`Control.Lens` has the optics of Haskell's lens library, by name and without its operators:
lenses, traversals, folds, getters, setters, prisms and isos, all of them functions that compose
with `(.)`, outermost first. `#name` is the lens of the field `name`, of any record that has it,
so no `makeLenses` is needed:

```haskell
import Control.Lens

over (#center . #x) (+ 1) circle             -- circle { center = circle.center { x = ... } }
toListOf (traversed . #name) people          -- every name
set (ix 2 . _1) 'z' [('a', 1), ('b', 2), ('c', 3)]
over (#players . at "ana" . non 0) (+ 1) game -- a count that may not be there yet
preview (traversed . #tags . _head) shapes   -- the first tag of all, if there is one
review _Just 3                               -- Just 3
modifying #score (+ 10)                      -- in a state monad: use, assign, modifying
zoom #hero (modifying #hp (subtract 1))      -- an action on a part of the state
iover itraversed (\i x -> i * x) [10, 20, 30] -- indexed: [0, 20, 60]
over _3 show (1, 2, 3)                       -- _1 to _5, and each: over each negate (1, 2)
set (partsOf (traversed . _2)) ['x', 'y'] ps -- a traversal's parts as one list
```

They are van Laarhoven's: `type Lens s t a b = forall f. Functor f => (a -> f b) -> s -> f t`.
A synonym like that is a type with a `forall`, which Hago takes only as a signature's whole
type or what its arrows give in the end (`ix :: Int -> Traversal' [a] a`), where its variable
and context go to the signature's; so a lens is an ordinary function with a `Functor`
constraint, of rank 1. A function that takes one takes it at the functor it uses, as the lens
library's do: `view` takes a `Getting`, `over` an `ASetter`, `zoom` a `LensLike` of
`Focusing`. One that uses it both ways takes an `ALens` or an `ATraversal`, the optic at a
functor that takes it apart, and `cloneLens` or `cloneTraversal` gives it back.

Indexed optics (`itraversed`, `iix`, `iat`, `indexing`) take a `p a (f b)` with
`Indexable i p`: a plain function, and they are plain optics, or an `Indexed i`, which `iover`,
`itoListOf` and the rest give, and which goes through the prisms and isos after them. `_1` to
`_5` and `each` are classes over tuples of up to five, and change types as lens's do.

Each optic is copied for the functor it is used at (`Const` to read, `Id` to change), whose
constructors are erased, and copied into the code that uses it, so a lens costs what the update
it stands for does: moving 5,000 particles 2,000 times with `over traversed` and two lenses each
takes the time of the same updates written with record syntax and `map`
([`bench/lens-particles.hgo`](https://github.com/Ragnagrok/hago/blob/main/bench/lens-particles.hgo)).

`#name` is a `#` touching the name after it and not what comes before; `a # b` and `a#b` stay an
operator `#`.
[`examples/lenses.hgo`](https://github.com/Ragnagrok/hago/blob/main/examples/lenses.hgo) uses
everything.
