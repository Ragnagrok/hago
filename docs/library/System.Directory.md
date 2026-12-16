# System.Directory

Files and directories: listing, making, moving, copying and removing
them, as Haskell's directory package does, over Go's os. The names of
files are taken apart and joined with System.FilePath, and what is in
them is read with the Prelude's readFile, System.IO and Data.ByteString.

What can fail gives its error as a value, an IOError, as readFile does,
so a program can tell a file that is not there from one it may not touch:

  r <- removeFile "cache.db"
  case r of
    Left e | e.kind /= NotFound -> putStrLn e.message
    _ -> pure ()

The questions (doesFileExist and the others like it) give a Bool, which
is False too when the path cannot be looked at. And between a question
and what is done after it, another program may make or remove the file:
trying, and looking at the error's kind, has no such gap.

Its source is [`lib/System/Directory.hgo`](../../lib/System/Directory.hgo).

## Listing

```haskell
listDirectory :: String -> IO (Either IOError [String])
```

The names in a directory, in order, without "." and "..": the names
alone, so dir &lt;/> name is the path of each.

```haskell
listFilesRecursive :: String -> IO (Either IOError [String])
```

The paths of all the files under a directory, in the directories inside
it too, a directory's in order. They start with the directory given:
listFilesRecursive "src" has "src/Main.hgo". (It is listFilesRecursive of
Haskell's extra package.) A link is listed as a file, and not followed.

```haskell
listFilesInside :: (String -> IO Bool) -> String -> IO (Either IOError [String])
```

listFilesRecursive, going only into the directories for which the action,
given their paths, gives True.

  listFilesInside (\d -> pure (takeFileName d /= ".git")) "."

## Directories

```haskell
createDirectory :: String -> IO (Either IOError ())
```

Makes a directory, in one that is there. It is an error, AlreadyExists, if
there is something with that name.

```haskell
createDirectoryIfMissing :: Bool -> String -> IO (Either IOError ())
```

Makes a directory if it is not there, and with True, those it is in too.

```haskell
removeDirectory :: String -> IO (Either IOError ())
```

Removes a directory, which must be empty: one that is not is an error,
AlreadyExists, the kind Go gives it.

```haskell
removeDirectoryRecursive :: String -> IO (Either IOError ())
```

Removes a directory and all that is in it. Links in it are removed, and
not what they lead to.

```haskell
removePathForcibly :: String -> IO (Either IOError ())
```

Removes whatever is there, a file or a directory with all that is in it;
nothing there is not an error.

```haskell
renameDirectory :: String -> String -> IO (Either IOError ())
```

## Files

```haskell
removeFile :: String -> IO (Either IOError ())
```

Removes a file, or a link; a directory is an error, IsADirectory.

```haskell
renameFile :: String -> String -> IO (Either IOError ())
```

Gives a file another name, or another directory in the same disk, in one
step, in the place of the file that had that name, if there was one.

```haskell
renamePath :: String -> String -> IO (Either IOError ())
```

renameFile or renameDirectory, whichever it is.

```haskell
copyFile :: String -> String -> IO (Either IOError ())
```

Copies a file, with its permissions, in the place of the one that had
that name, if there was one, which stays as it was if the copy fails.

```haskell
getFileSize :: String -> IO (Either IOError Int)
```

The size in bytes.

```haskell
getModificationTime :: String -> IO (Either IOError Time)
```

When what is in the file last changed.

```haskell
setModificationTime :: String -> Time -> IO (Either IOError ())
```

## Questions

```haskell
doesPathExist :: String -> IO Bool
```

Whether there is a file or a directory there. These look at what a link
leads to.

```haskell
doesFileExist :: String -> IO Bool
doesDirectoryExist :: String -> IO Bool
```

## Where things are

```haskell
getCurrentDirectory :: IO (Either IOError String)
```

The directory that paths without a "/" at the start are in.

```haskell
setCurrentDirectory :: String -> IO (Either IOError ())
```

Changes it, for the whole program, every thread included.

```haskell
withCurrentDirectory :: String -> IO a -> IO (Either IOError a)
```

Runs the action in another directory, and goes back to the one it was in
whether it ends, fails or exits.

```haskell
getHomeDirectory :: IO (Either IOError String)
```

```haskell
getTemporaryDirectory :: IO String
```

Where temporary files go: $TMPDIR, or /tmp.

```haskell
makeAbsolute :: String -> IO (Either IOError String)
```

The path from the root, normalised; the file need not be there.

```haskell
canonicalizePath :: String -> IO (Either IOError String)
```

The path from the root with every link followed and no "..", so that two
paths to a file give the same one. The file has to be there: where
Haskell's gives a path for one that is not, this gives an error, NotFound.

## Temporary files and directories

```haskell
withSystemTempFile :: String -> (String -> Handle -> IO a) -> IO (Either IOError a)
```

Makes an empty file with a name no other has, gives its path and a handle
to write to it, and removes it whether the action ends, fails or exits. An
error writing to it is the Left, as with withFile; to read it, or have
another program read it, close the handle first.

The name is the one given with some digits in the place of its last "*",
as Go has it, or at its end if it has none: "report-*.csv" gives
"report-1840125.csv".

```haskell
withSystemTempDirectory :: String -> (String -> IO a) -> IO (Either IOError a)
```

A new directory, as withSystemTempFile's file, which is removed with all
that was left in it.

  withSystemTempDirectory "build" $ \dir ->
    writeFile (dir &lt;/> "main.go") source >> compile dir

```haskell
withTempFile :: String -> String -> (String -> Handle -> IO a) -> IO (Either IOError a)
```

withSystemTempFile, in the directory given: renameFile needs the file to
be in the disk it goes to.

```haskell
withTempDirectory :: String -> String -> (String -> IO a) -> IO (Either IOError a)
```

```haskell
createTempDirectory :: String -> String -> IO (Either IOError String)
```

A new directory in the one given, which stays until it is removed.
