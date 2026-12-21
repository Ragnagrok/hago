# The stack

Haskell, with GHC 9.12 and cabal, and the packages `base`, `containers`, `mtl` and `QuickCheck`, which are installed.

    cabal build                        # types, with -Wall
    cabal test                         # the tests
    cp "$(cabal list-bin shop)" shop   # an executable

An executable script, `run`, in this directory, starts the program, which reads its standard input: `./run < commands`. Building
is up to you, before: `run` only starts what is built.
