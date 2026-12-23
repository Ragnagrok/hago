# The task

The program in this directory does what SPEC.md says. CHANGES.md says what the shop asks for now: make the program do it as well, and
write in SPEC.md what it now does, so that it says everything again. README.md says the stack, its commands and its documentation: use
that stack and add no dependencies.

When you finish, every behaviour of SPEC.md has to work: someone will start it with `./run PORT EXCHANGE` and send it many requests that you will
not see, many of them at the same moment, and compare every answer and what the answers say together. Rely on the type checker and on
the tests that you write with what the stack has.

Others will go on from your code: leave it so that it is easy to change, with its tests.
