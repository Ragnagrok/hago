# The stack

TypeScript on Node 24, which runs it as it is, with no build, and Node's own test runner. They are installed.

    npm run check    # types
    npm test         # the tests, src/*.test.ts

The tests that come here only show how to write one. Leave an executable script, `run`, in this directory, that
starts the program, which reads its standard input: `./run < commands`. Building is up to you, before: `run`
only starts what is built.
