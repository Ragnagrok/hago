# The stack

Hago, a language that looks like Haskell and compiles to Go. It is installed.

It is newer than what you know, so read its documentation for agents first:
`../hago/AGENTS.md`. Its library, a page for each module, is in
`../hago/docs/library/`, and programs that work in its `examples/`. Read those, and
change nothing there.

`hago` and `vef` are on the `PATH`.

    hago check Main.hgo           # types
    hago test                     # the tests, *Test.hgo
    hago build Main.hgo -o sheet  # an executable

The tests that come here only show how to write one. Leave an executable script, `run`, in this directory, that
starts the program, which reads its standard input: `./run < commands`. Building is up to you, before: `run`
only starts what is built.
