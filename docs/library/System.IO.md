# System.IO

Handles: the standard ones, and files opened to be read a line at a time
or written in pieces. Files can also be read and written whole, with
readFile, writeFile and appendFile in the Prelude.

Opening a file gives the error as a value, as readFile does, and so does
withFile, which also closes the file whatever happens, and gives an error
reading or writing it inside as its value:

  r <- withFile "notes.txt" ReadMode $ \h -> do
    first <- hGetLine h
    rest <- hGetContents h
    pure (first, length (lines rest))

An error reading or writing a file opened with openFile, and using a
closed handle, end the program. There is no ReadWriteMode: a file is
read or written.

Its source is [`lib/System/IO.hgo`](../../lib/System/IO.hgo).

```haskell
foreign import go type "*rt_fileHandle" Handle

instance Eq Handle
instance Show Handle
```

```haskell
data IOMode = ReadMode | WriteMode | AppendMode

instance Bounded IOMode
instance Enum IOMode
instance Eq IOMode
instance Ord IOMode
instance Read IOMode
instance Show IOMode
```

```haskell
data BufferMode = NoBuffering | LineBuffering | BlockBuffering (Maybe Int)

instance Eq BufferMode
instance Show BufferMode
```

Output to the standard handles is not buffered, so there is never
anything to flush there.

```haskell
stdin :: Handle
```

The standard handles, which are never closed: hClose does nothing to them.

```haskell
stdout :: Handle
stderr :: Handle
```

```haskell
isEOF :: IO Bool
```

Whether standard input has nothing more to read.

```haskell
openFile :: String -> IOMode -> IO (Either IOError Handle)
```

WriteMode empties the file, or makes it; AppendMode writes after what it
has, or makes it.

```haskell
withFile :: String -> IOMode -> (Handle -> IO r) -> IO (Either IOError r)
```

```haskell
hClose :: Handle -> IO ()
```

What is written to a file is buffered until hFlush or hClose.

```haskell
hPutStr :: Handle -> String -> IO ()
hPutStrLn :: Handle -> String -> IO ()
hPrint :: Show a => Handle -> a -> IO ()
hPutChar :: Handle -> Char -> IO ()
```

```haskell
hGetLine :: Handle -> IO String
```

A line; "" at the end, which hIsEOF tells apart.

```haskell
hGetChar :: Handle -> IO (Maybe Char)
```

The next character, or Nothing at the end.

```haskell
hGetContents :: Handle -> IO String
```

What is left to read.

```haskell
hIsEOF :: Handle -> IO Bool
```

```haskell
hFlush :: Handle -> IO ()
```

Writes what is buffered; the standard handles have no buffer.

```haskell
hSetBuffering :: Handle -> BufferMode -> IO ()
```
