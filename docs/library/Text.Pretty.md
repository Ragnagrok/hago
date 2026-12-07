# Text.Pretty

Wadler's pretty printer, in the form Lindig gave it for strict languages
("Strictly Pretty", 2000): a group is printed flat when it fits in what is
left of the line, and the choice is made by measuring instead of by building
both layouts lazily.

  list ds = group (nest 2 (text "[" <> linebreak <> vsep (punctuate (text ",") ds)) <> linebreak <> text "]")
  render 80 (list (map text ["1", "2", "3"]))   -- "[1, 2, 3]"
  render 4 (list (map text ["1", "2", "3"]))    -- "[\n  1,\n  2,\n  3\n]"

Its source is [`lib/Text/Pretty.hgo`](../../lib/Text/Pretty.hgo).

```haskell
data Doc

instance Monoid Doc
instance Semigroup Doc
```

Line s is a line break, or s where its group is printed flat.

```haskell
text :: String -> Doc
```

```haskell
line :: Doc
```

A line break, or a space.

```haskell
linebreak :: Doc
```

A line break, or nothing.

```haskell
nest :: Int -> Doc -> Doc
group :: Doc -> Doc
```

```haskell
softline :: Doc
```

A space, or a line break where the line is full.

```haskell
softbreak :: Doc
```

Nothing, or a line break where the line is full.

```haskell
infixr 6 <+>
(<+>) :: Doc -> Doc -> Doc
```

Side by side, with a space between.

```haskell
hsep :: [Doc] -> Doc
```

On one line, with spaces between.

```haskell
vsep :: [Doc] -> Doc
```

One under the other, or, in a group that fits on the line, side by side
with spaces between.

```haskell
sep :: [Doc] -> Doc
```

On one line with spaces between if they all fit, else one under the other.

```haskell
hcat :: [Doc] -> Doc
```

On one line, nothing between.

```haskell
vcat :: [Doc] -> Doc
```

One under the other, or, in a group that fits on the line, side by side.

```haskell
cat :: [Doc] -> Doc
```

On one line, nothing between, if they all fit, else one under the other.

```haskell
enclose :: Doc -> Doc -> Doc -> Doc
```

d between l and r.

```haskell
parens :: Doc -> Doc
brackets :: Doc -> Doc
braces :: Doc -> Doc
punctuate :: Doc -> [Doc] -> [Doc]
```

```haskell
layout :: Int -> Doc -> [String]
```

The pieces of the text, in order; the list is built as it is consumed.

```haskell
render :: Int -> Doc -> String
```
