# The stack

Lisette, a language inspired by Rust that compiles to Go. It is installed.

It is newer than what you know, so read its documentation for agents first: `AGENTS.md`, in this directory, and the
chapters of `target/.lisette/docs/` that it names.

    lis check     # types and lints
    lis test      # the tests, src/*.test.lis
    lis build     # an executable, target/.lisette/bin/shop

An executable script, `run`, in this directory, starts the program, which reads its standard input: `./run < commands`. Building
is up to you, before: `run` only starts what is built.
