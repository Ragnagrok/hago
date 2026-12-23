# The stack

Go 1.27, with its standard library. It is installed.

    go vet ./...           # types and more
    go test -race ./...    # the tests, with the race detector
    go build -o shop .     # an executable

An executable script, `run`, in this directory, starts the program with the port and the exchange it is given: `./run 8123 http://127.0.0.1:9000`. Building is up
to you, before: `run` only starts what is built.
