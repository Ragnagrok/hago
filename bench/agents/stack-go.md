# The stack

Go 1.27, with its standard library. It is installed.

    go vet ./...          # types and more
    go test ./...         # the tests
    go build -o sheet .   # an executable

The tests that come here only show how to write one. Leave an executable script, `run`, in this directory, that
starts the program, which reads its standard input: `./run < commands`. Building is up to you, before: `run`
only starts what is built.
