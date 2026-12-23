# A bank that many clients use at once

What the other benchmarks did not measure: whether Hago's guarantees catch what Go lets through. The shop of
[long](../long) runs one command after another, and there the types caught nothing that the agents' tests did not. A program
that serves many clients at once is where Go is said to be weak: two goroutines that write the same map, a total read in the
middle of a transfer, a timer that fires while a request changes the same thing. In Hago none of these can be written
without an `MVar` or an `IORef`, and an `IORef` is atomic.

The bank serves HTTP, and two sessions write it, each another agent, as in the shop:

| | |
| --- | --- |
| [1](SPEC-1.md) | accounts, deposits, withdrawals, transfers, a total and counts: every answer as if the requests came one after another |
| [2](SPEC-2.md) | holds, which keep money aside and end in one of three ways: a capture, a release, or by themselves after T milliseconds |

[judge.py](judge.py) builds the program with Go's race detector, the Hago one too (its Go), serves it, and checks it by hand and
then under load, with 24 to 64 clients at once: deposits that none may lose, transfers while others read the total, 64
withdrawals from an account that has money for 50 of them, 32 clients that make the same account, captures and releases that
race the expiry of their hold, a capture and a release of the same hold at the same moment. It counts the races the detector
sees, the answers that are 500, and whether the program died. [ref](ref) is a bank with one lock around everything, which
passes; with the lock left out of the expiry timer, the judge sees 26 races and a count that lost one.

The stack of Go has `go test -race ./...` as its test command, which is what a careful team runs: the comparison is with Go at
its best, not without its detector.

## On 2026-12-23

Two chains of two sessions in each language, with Claude Opus 5.5 and with Claude Haiku 5.5, at the effort Claude Code gives a
subagent. **All sixteen were right in everything,** 8 checks in the first session and 13 in the second, **with no race, no 500
and no failure, in Go as in Hago.** The cost is that of [cost.py](../cost.py), in thousands:

| | Session 1 | Session 2 | Both | Turns | The program at the end |
| --- | --- | --- | --- | --- | --- |
| Go, Opus | 155, 176 | 254, 238 | 411 | 17 | 495 and 552 lines, 589 and 548 of tests |
| Hago, Opus | 197, 193 | 336, 279 | 503 | 23 | 349 and 328 lines, 287 and 398 of tests |
| Go, Haiku | 225, 242 | 414, 417 | 649 | 28 | |
| Hago, Haiku | 435, 365 | 499, 481 | 890 | 37.5 | |

- **Go let nothing through.** Every agent, in Go and in Hago, with either model, put the whole bank behind one lock (a mutex,
  or one `MVar`), and every one expired holds lazily: each request, inside the lock, first ends the holds whose time has
  passed. No agent used a timer, which is where the races would have been. The design that is safe in Go is also the obvious
  one, and the models know it.
- **So the guarantee that Hago adds did not show here.** It costs 1.22 times Go with Opus and 1.37 with Haiku, as in the shop,
  and buys nothing that this task can see. A task where the obvious design in Go is not the safe one would be another test:
  work that one lock would make too slow, so that the program needs finer locks, channels or a pool of workers.
- **Hago's programs are shorter,** two thirds of Go's, and their tests too.
