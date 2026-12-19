# The same program, written by agents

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

The cost is what `cost.py` counts, in tokens of input. "After" is with every error of a check at once, `AGENTS.md`
saying the library is `base` but for what it lists, and the names of `containers` that were missing.

- **Everybody gets there,** so this says what each one costs and not which is more right.
- **The difference is reading.** An agent writes as many tokens in the three, some 30k, though Hago's program is the
  shortest. What Hago adds is its documentation, 33k tokens after and 44k before, against 10k, and twice the turns, each of which
  reads the context again.
- **What an agent looks for is in what it does not know:** `Text.Parser`, `Data.String`, `Numeric`. A library as that of Haskell
  is not looked up.
- **They find bugs.** One of them found that `floor` of a large `Rational` gave another number and said nothing.

Two runs of each say how big a difference is, not more: those of one stack differ by as much as a sixth.
