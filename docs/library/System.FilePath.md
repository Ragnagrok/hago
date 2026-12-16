# System.FilePath

The names of files as Haskell's filepath takes them apart and puts them
together: "src" &lt;/> "Main" <.> "hgo" is "src/Main.hgo". These functions
only read the text of a path, and never look at the disk: that is
System.Directory's.

  takeDirectory "/home/ada/notes.txt"   -- "/home/ada"
  takeFileName "/home/ada/notes.txt"    -- "notes.txt"
  takeExtension "/home/ada/notes.txt"   -- ".txt"

Where Haskell's functions and those of Go's path/filepath differ, these
do what Haskell's do, so that a path taken apart gives the same path when
it is put together again:

  * a &lt;/> b is b when b starts with "/", as a shell's cd would have it;
    Go's Join("a", "/b") is "a/b". So a path that comes from outside, in
    dir &lt;/> path, can leave dir, with "/" or with "..".
  * normalise keeps "..", since a/../b is not b when a is a link to
    another directory; Go's Clean takes a/.. out, as do Join and Dir.
    System.Directory's canonicalizePath follows the links.
  * takeFileName "a/b/" is "", the name after the last "/", and
    takeDirectory "a/b/" is "a/b"; Go's Base gives "b".

"/" separates the parts of a path, and ":" the paths of a search path,
on every system. Windows takes "/" too, but a path written there with
"\" or a drive's letter is not taken apart at them.

Its source is [`lib/System/FilePath.hgo`](../../lib/System/FilePath.hgo).

```haskell
pathSeparator :: Char
isPathSeparator :: Char -> Bool
extSeparator :: Char
isExtSeparator :: Char -> Bool
```

```haskell
infixr 5 </>
(</>) :: String -> String -> String
```

A path inside a directory, with a "/" between them if there is none.

  "src" &lt;/> "Main.hgo"   -- "src/Main.hgo"
  "src/" &lt;/> "Main.hgo"  -- "src/Main.hgo"
  "src" &lt;/> "/etc"       -- "/etc"

```haskell
combine :: String -> String -> String
```

(&lt;/>), by name.

```haskell
splitFileName :: String -> (String, String)
```

The directory, with its "/", and the name of the file in it.

  splitFileName "/etc/hosts"  -- ("/etc/", "hosts")
  splitFileName "hosts"       -- ("./", "hosts")

```haskell
takeFileName :: String -> String
```

The name after the last "/": "" if the path ends with it.

```haskell
replaceFileName :: String -> String -> String
dropFileName :: String -> String
```

```haskell
takeDirectory :: String -> String
```

The directory the file is in, without a "/" at its end.

  takeDirectory "/etc/hosts"  -- "/etc"
  takeDirectory "/etc/"       -- "/etc"
  takeDirectory "/etc"        -- "/"
  takeDirectory "hosts"       -- "."

```haskell
replaceDirectory :: String -> String -> String
```

```haskell
takeBaseName :: String -> String
```

The name of the file, without its directory or its last extension.

```haskell
replaceBaseName :: String -> String -> String
```

```haskell
splitPath :: String -> [String]
```

The parts of a path, each with the "/"s after it: joining them gives the
path back.

  splitPath "/usr/lib/go"  -- ["/", "usr/", "lib/", "go"]

```haskell
joinPath :: [String] -> String
```

```haskell
splitDirectories :: String -> [String]
```

splitPath, without the "/"s: ["/", "usr", "lib", "go"].

```haskell
infixr 7 <.>
(<.>) :: String -> String -> String
```

Adds an extension, with a "." between them if it does not start with one.

  "archive" <.> "tar" <.> "gz"  -- "archive.tar.gz"

```haskell
addExtension :: String -> String -> String
```

(<.>), by name.

```haskell
splitExtension :: String -> (String, String)
```

The path up to the last "." of the file's name, and from it on.

  splitExtension "notes.txt"    -- ("notes", ".txt")
  splitExtension "src.d/notes"  -- ("src.d/notes", "")

```haskell
takeExtension :: String -> String
```

The last extension, with its ".", or "" if there is none.

```haskell
infixr 7 -<.>
(-<.>) :: String -> String -> String
```

Another extension in place of the last one, with or without its ".".

  "Main.hgo" -<.> "go"  -- "Main.go"

```haskell
replaceExtension :: String -> String -> String
```

(-<.>), by name.

```haskell
dropExtension :: String -> String
hasExtension :: String -> Bool
```

```haskell
isExtensionOf :: String -> String -> Bool
```

Whether the file has this extension, or ends with these, with or without
the first ".".

  "gz" `isExtensionOf` "archive.tar.gz"      -- True
  "tar.gz" `isExtensionOf` "archive.tar.gz"  -- True
  "ar.gz" `isExtensionOf` "archive.tar.gz"   -- False

```haskell
stripExtension :: String -> String -> Maybe String
```

The path without this extension, if it ends with it.

```haskell
splitExtensions :: String -> (String, String)
```

The path up to the first "." of the file's name, and from it on.

  splitExtensions "a.d/archive.tar.gz"  -- ("a.d/archive", ".tar.gz")

```haskell
takeExtensions :: String -> String
replaceExtensions :: String -> String -> String
dropExtensions :: String -> String
hasTrailingPathSeparator :: String -> Bool
addTrailingPathSeparator :: String -> String
```

```haskell
dropTrailingPathSeparator :: String -> String
```

The path without the "/"s at its end; "/" stays.

```haskell
isAbsolute :: String -> Bool
```

Whether the path starts at the root.

```haskell
isRelative :: String -> Bool
```

```haskell
normalise :: String -> String
```

The path without its "." parts and repeated "/"s. It keeps "..", and a
"/" at its end.

  normalise "./src//Main.hgo"  -- "src/Main.hgo"
  normalise "src/./lib/"       -- "src/lib/"
  normalise "src/../lib"       -- "src/../lib"

```haskell
equalFilePath :: String -> String -> Bool
```

Whether two paths are the same one when normalised, with or without a "/"
at the end. Two paths that are not may still lead to the same file.

```haskell
makeRelative :: String -> String -> String
```

The path from a directory that contains it, or the path as it is if the
directory does not: it never uses "..".

  makeRelative "/usr" "/usr/lib/go"  -- "lib/go"
  makeRelative "/home" "/usr/lib"    -- "/usr/lib"

```haskell
searchPathSeparator :: Char
```

```haskell
splitSearchPath :: String -> [String]
```

The directories of a search path, as $PATH is: "/bin:/usr/bin" is
["/bin", "/usr/bin"]. An empty one is ".".

## Re-exported

- From [Prelude](Prelude.md): `FilePath`.
