# The stack

Go 1.27, with its standard library. It is installed.

    go vet ./...           # types and more
    go test -race ./...    # the tests, with the race detector
    go build -o bank .     # an executable

An executable script, `run`, in this directory, starts the program with the port it is given: `./run 8123`. Building is up
to you, before: `run` only starts what is built.
