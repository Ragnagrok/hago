# The same program, written by agents

This is one program, at once. [long](long/README.md) is one that grows in five sessions, each by another agent.

[SPEC.md](SPEC.md) is a spreadsheet for the terminal: formulas, ranges, errors, cycles, rows that are inserted, undo.
An agent gets it with the page of a stack (`stack-*.md`) and a directory with a program that does nothing and one
test. Then `python3 cases.py DIR`, which it has not seen, runs 61 scripts: 31 by hand and 30 at random, whose
answers are those of `ref.py`.

On 2026-12-19, with Claude Opus 5.5 at high effort, the same prompt and two runs of each:

| | Right, of 61 | Context at the end | Turns | Cost | Seconds | Lines, characters of the program |
| --- | --- | --- | --- | --- | --- | --- |
| Go | 61, 61 | 84k, 79k | 4.5 | 272k | 295, 210 | 1166, 1152; 26.5k |
| TypeScript | 61, 61 | 80k, 82k | 4.5 | 264k | 218, 227 | 741, 777; 29.5k |
| Hago | 61, 61 | 121k, 115k | 10 | 386k | 258, 320 | 660, 691; 21.7k |
| Hago, after | 61, 61 | 107k, 102k | 10.5 | 354k | 305, 234 | 708, 626; 21.2k |
| Hago, with `hago verify` | 61, 61 | 103k, 98k | 7 | 334k | 423, 278 | 686, 701; 23.0k |

The cost is what `cost.py` counts, in tokens of input. "After" is with every error of a check at once, `AGENTS.md`
saying the library is `base` but for what it lists, and the names of `containers` that were missing. The last one is
with what stopped those: `hago verify`, `hago api`, the errors of every module at once, and a name being the nearest.

- **Everybody gets there,** so this says what each one costs and not which is more right.
- **The difference is reading.** An agent writes as many tokens in the three, some 30k, though Hago's program is the
  shortest. What Hago adds is its documentation, and turns, each of which reads the context again.
- **What an agent looks for is in what it does not know:** `Text.Parser`, `Data.String`, `Numeric`. A library as that of Haskell
  is not looked up.
- **They find bugs.** One of them found that `floor` of a large `Rational` gave another number and said nothing.

## Sonnet and Haiku

The same day, with Sonnet 5.5 and Haiku 5.5 at high effort, the same prompt and two runs of each:

| | Sonnet: right, of 61 | Turns | Cost | Haiku: right, of 61 | Turns | Cost |
| --- | --- | --- | --- | --- | --- | --- |
| Go | 61, 61 | 9.5 | 365k | 61, 59 | 15.5 | 1191k |
| TypeScript | 61, 61 | 11.5 | 425k | 59, 61 | 26 | 1313k |
| Hago | 61, 61 | 19.5 | 568k | 59, 59 | 20 | 1148k |

- **The cost is of one model's tokens,** and those of another have another price: compare inside a column.
- **What Haiku gets wrong is the same in every language:** which of two errors wins when one is in an operand. It is a reading of
  SPEC.md that four of its six runs had, and no type says it.
- **With Haiku, Hago is not dearer.** It writes some 130k tokens in any language, so what it reads of a language weighs less.
- **With Sonnet it is, by half.** It takes twice the turns: a module at a time, and then what it wrote is tried by hand. In one of its
  two runs most errors were that a `String` is not a list.

Two runs of each say how big a difference is, not more: those of one stack differ by as much as a sixth.
