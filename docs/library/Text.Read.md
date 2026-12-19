# Text.Read

Reading values from text, under the names of Haskell's Text.Read: the
Prelude's read gives a Maybe already, so readMaybe is the same.

Its source is [`lib/Text/Read.hgo`](../../lib/Text/Read.hgo).

```haskell
readMaybe :: Read a => String -> Maybe a
```

```haskell
readEither :: Read a => String -> Either String a
```

The value, or that the text is not one.

## Re-exported

- From [Prelude](Prelude.md): `read`, `Read`.
