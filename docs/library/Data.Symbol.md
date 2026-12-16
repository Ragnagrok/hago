# Data.Symbol

Symbols: strings compared by pointer. intern gives the one Symbol of a
string, so two symbols are equal when their pointers are, however long
the strings, and as the key of a Data.HashTable a symbol is hashed in the
same time. For names that are compared, or looked up, many more times
than they are made: a compiler's identifiers, the tags of a document.

intern itself hashes the string and looks it up in a table the whole
program shares (Go's unique), so it costs a little more than one lookup
in a hash table of strings. The table does not keep a symbol alive: one
that nothing holds any more is freed.

The order (compare, <, sort, the keys of a Data.Map) is the strings',
not the pointers', which would change from run to run: it is the same in
every run, and compares characters, unless the two are equal. Where the
order does not matter, a Data.HashTable is what makes symbols pay.

Its source is [`lib/Data/Symbol.hgo`](../../lib/Data/Symbol.hgo).

```haskell
foreign import go type "rt_Symbol" Symbol

instance Key Symbol  -- in Data.HashTable
instance Eq Symbol
instance Ord Symbol
instance Read Symbol
instance Show Symbol
```

```haskell
intern :: String -> Symbol
```

The symbol of a string.

```haskell
unintern :: Symbol -> String
```

The string of a symbol.
