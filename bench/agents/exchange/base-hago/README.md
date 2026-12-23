# The stack

Hago, a language that looks like Haskell and compiles to Go. It is installed.

It is newer than what you know, so read its documentation for agents first:
`/var/home/sawa/workspace/Ragnagrok/hago/AGENTS.md`. Programs that work are in its `examples/`. Read those, and
change nothing there.

Before any command: `export PATH=/home/sawa/.cache/hago-long/bin:$PATH`

    hago verify -o shop          # lays out, checks, tests and builds an executable
    hago api Network.HTTP.Server  # what a module of the library has

An executable script, `run`, in this directory, starts the program with the port and the exchange it is given: `./run 8123 http://127.0.0.1:9000`. Building is up
to you, before: `run` only starts what is built.
