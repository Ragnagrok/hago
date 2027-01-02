# Hago for VS Code

Highlighting for `.hgo` files, comments, brackets and indentation, and what `hago lsp` says: the
errors of what is being typed, types and comments, definitions, completion, missing imports and signatures,
the layout of `hago fmt`, and the outline of a file.

## Installing

The extension is plain JavaScript with no dependencies and no build step, so VS Code can load
this folder as it is. Link it into VS Code's extensions folder and restart VS Code (or run
*Developer: Reload Window*):

```sh
ln -s "$PWD/editors/vscode" ~/.vscode/extensions/ragnagrok.hago-0.2.0
```

On Windows the folder is `%USERPROFILE%\.vscode\extensions`. For VSCodium it is
`~/.vscode-oss/extensions`. A link keeps the extension up to date with the repository; copying the
folder works too.

To install it as a package instead, `npx @vscode/vsce package` in this folder makes a `.vsix`,
which *Extensions: Install from VSIX...* installs.

## What it does in the editor

The extension starts `hago lsp`, and tells it what is typed. What `hago check` would say of the open
files is shown a moment after the last key, without saving them: every error, each in its place, also
in the modules that the open ones import. *Format Document* is `hago fmt`, and the outline has the
definitions, types, classes and instances of the file.

The pointer over a name shows its type, the one it has in that place, and its comment. *Go to Definition*
(F12) opens where it is defined, also in the library. Completion puts first what has the type that is missing
there, and after a dot the fields of what is before it. The light bulb (*Quick Fix*) has the import that is
missing, the name that was meant, and the signature of a definition that has none.

It needs [`hago`](https://github.com/Ragnagrok/hago#installing) in the `PATH`, or its full path in the setting
`hago.path`.

| Setting | Default | |
| --- | --- | --- |
| `hago.path` | `hago` | the hago command: a name on the `PATH`, or the binary's full path |
| `hago.include` | `[]` | other directories to look for modules in, as `-i` |

*Hago: Restart the server* starts it again, as after installing another version. What goes wrong with it
is in the *Hago* output panel. Other editors use the same server: see [`editors`](../README.md).

## Highlighting

`syntaxes/hago.tmLanguage.json` is a TextMate grammar (scope `source.hago`), based on Haskell's,
with Hago's own forms:

- `foreign import go "strings.Repeat" repeatString :: ...` and `foreign import go type "[]" Vector a`:
  the Go symbol is a string scoped `string.quoted.double.go-symbol.hago`, and the name declared
  is a function or a type; in `foreign import go embed "logo.png" logo :: ...`, `embed` is
  `keyword.other.embed.hago`;
- `Lazy` and the `~` of a lazy field (`a : ~[a]`, `tailS :: ~(Stream a)`) are
  `storage.modifier.lazy.hago`, so a theme shows where laziness is;
- a field read with a dot, `p.name`, `p.home.x` and the section `(.name)`, is
  `variable.other.member.hago`, while `f . g`, with spaces, is the composition operator;
- qualified names (`Map.insert`), record fields in declarations, `deriving` lists, signatures
  and type annotations;
- type arguments (`read @Int`, `traverse @[] @Maybe`), whose `@` has a space before it, unlike
  the one of `x@(Just _)`;
- numbers in every base and with underscores (`0xFF`, `0b1010`, `0x1.8p3`, `1_000_000`), every escape
  (`'\SOH'`, `'\^A'`, `\&`), gaps in strings, and strings over several lines in `"""`.

Other tools that read TextMate grammars can use the same file. Those built on vscode-textmate,
such as Shiki, and GitHub's Linguist read the JSON as it is. TextMate, Sublime Text and syntect
(and so `bat`) read the property-list form, which Python makes from the JSON:

```sh
python3 -c 'import json, plistlib, sys; plistlib.dump(json.load(open(sys.argv[1])), open(sys.argv[2], "wb"))' \
  syntaxes/hago.tmLanguage.json hago.tmLanguage
```

`language-configuration.json` has the comments (`--` and `{- -}`, which *Toggle Line Comment*
uses), the brackets, folding by indentation, and indentation that goes in after a line that
ends in `where`, `do`, `of`, `let`, `=`, `->` or an open bracket. Tabs are off for `.hgo`
files and the indentation is two spaces: the layout rule counts a tab as up to eight columns,
so spaces keep the blocks where they look.
