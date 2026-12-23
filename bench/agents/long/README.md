# A program that grows, written by agents

The program of a shop, in five sessions. Each is another agent, which gets the directory that the one before left, with what the
program does in `SPEC.md` and what the shop asks for now in `CHANGES.md`, and has not seen the rest. [SPEC-1.md](SPEC-1.md) is
products, stock and orders. Each of the others changes something that those before took for granted:

| | |
| --- | --- |
| [2](SPEC-2.md) | taxes, discounts by code and by quantity: what an order costs is no longer the sum of its lines |
| [3](SPEC-3.md) | several warehouses, and orders that leave in parts: the stock of a product is not a number |
| [4](SPEC-4.md) | returns, accounts and limits; the tax is rounded in another place |
| [5](SPEC-5.md) | products by the kilo, and orders that wait for stock: a quantity is not a whole number, and a command answers for others |

`python3 judge.py DIR STAGE` runs scripts that no agent has seen, some by hand and forty at random, and compares the answers with
those of [ref.py](ref.py). Those of the stages before run too, so it also says what a session broke.

On 2026-12-20, with Claude Opus 5.5 at high effort, two chains of five sessions in each language, thirty runs. **Every one was right
in everything,** from 47 scripts in the first session to 64 in the fifth. The cost is that of [cost.py](../cost.py), in thousands, the
average of the two:

| Session | 1 | 2 | 3 | 4 | 5 | All | Turns | The program at the end |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Go | 163 | 151 | 198 | 204 | 292 | 1008 | 25.5 | 1463 lines, 40k characters, and 952 of tests |
| TypeScript | 159 | 171 | 195 | 197 | 250 | 972 | 26 | 912 lines, 38k, and 737 |
| Hago | 251 | 244 | 272 | 259 | 391 | 1418 | 42 | 1033 lines, 41k, and 922 |

- **Hago costs some 45 % more, and it does not get cheaper as the program grows.** We thought that it would, since what is read of the language
  is the same each time.
- **What it adds is not only reading.** Of 410k that a chain in Hago costs over one in Go, 160k is writing, 154k reading what was read before, in
  each turn, and 98k reading for the first time.
- **Nothing broke, in any language.** The types caught no mistake that the tests of the agents did not.
- **An agent trusts less what it does not know.** In three of the ten sessions in Hago it wrote a model of the program in Python, to compare them with
  random scripts. In the twenty of Go and TypeScript, none did.
- **In Go and TypeScript nearly everything compiled at once,** and in Hago nine of the ten sessions lost a turn, or two, to what did not. Nearly all of it was four
  things: the fields of a type that was not imported, `foldl'`, `fromInteger`, and a name that `Data.String` did not have. None of them
  is an error any more.
- **They found what was slow.** `unlines` took a time that was quadratic, and two agents spent turns on it. `mapAccumL`, which both
  programs are built on, kept every state of the shop: in one of them, a script that took a gigabyte takes 54 MB.

The programs are as fast as those of the others in a script of 140,000 commands (Hago 0.9 s, Go 0.3, TypeScript 0.9), and ten times slower
than Go's in one where thousands of orders wait, since to look at each one makes lists.

Hago changed between the sessions, with the first things that they found: `unlines` from the third, and `foldl'` from the fourth.
Two chains of each say how big a difference is, not more.

## Again, with what they found

On 2026-12-21 two new chains in Hago did the first two sessions again, with what the thirty runs had found fixed, and with
`AGENTS.md` saying how fast Hago is (4f5cb14, 94058b8). All four were right in everything. No agent measured the speed any more,
but the cost did not come down: 241 and 286 for the first two sessions, against 251 and 244 before, and Go's 163 and 151.

The turns are what is left. An agent in Go or TypeScript writes every file in one turn and runs the tests; one in Hago writes a
module a turn, 11 to 15 turns where Go has 4, and each turn reads again all that came before. Telling it, in `AGENTS.md`, to write
every module in one command changed nothing (277 and 259 for the second session, from the same code), and that line was left out.

## Against Haskell

Then two agents wrote the first session in Haskell, with GHC 9.12, cabal, `containers`, `mtl` and QuickCheck installed, and the
project of [base-hs](base-hs), the same as Go's. Both were right in everything, and they cost 295 and 253: more than Hago (241 and
251, the two times), and much more than Go (163). They took 15 and 13 turns, and wrote a module a turn too, and programs of 540 lines
where Hago's had 310. What costs is the functional style, or what the model does with it, and not what Hago does otherwise than
Haskell: an agent that writes Hago spends less than one that writes Haskell.

## A skill

What did bring the cost down is a skill, [.claude/skills/hago](../../../.claude/skills/hago/SKILL.md): four steps in few turns
(read everything in one command, write every file in one command with `hago verify` at its end, mend in one, try once by hand), a
project of four modules and its tests to copy from, and what cost a turn. Read from the README, it gave 221 and 221 for the first
session, in 7 and 9 turns. As a skill that the README does not name, both agents loaded it by themselves, wrote every file in one
command and took 6 and 7 turns, for 231 and 231. Hago's first session went from about 246 to about 226, against Go's 163 and
Haskell's 274. All six were right in everything.

The two chains with the skill went on to the fifth session, on 2026-12-21, and were right in everything again:

| Session | 1 | 2 | 3 | 4 | 5 | All |
| --- | --- | --- | --- | --- | --- | --- |
| Go | 163 | 151 | 198 | 204 | 292 | 1008 |
| TypeScript | 159 | 171 | 195 | 197 | 250 | 972 |
| Hago | 251 | 244 | 272 | 259 | 391 | 1418 |
| Hago with the skill | 231 | 237 | 290 | 245 | 369 | 1372 |

The skill took the turns down in every session (6 to 9, where they were 6 to 14), but the whole chain cost only 3 % less: where
the change is large, the third and fifth sessions, what the agents write grows (25 to 35 thousand tokens in a session), and that
is what costs. Hago with the skill costs 1.36 times Go over the chain, which is what Yusuke Endoh measured for Haskell against Go
with Claude Code (1.48, [ai-coding-lang-bench](https://github.com/mame/ai-coding-lang-bench)), and Wu, Anderson and Guha for OCaml
against Python (1.28 to 1.69, [arXiv 2607.22807](https://arxiv.org/abs/2607.22807)).

## Procedures

*Procedures were taken out of Hago on 2026-12-23 (6bc7aa0), with the text between quotes that was a list: the few percent
they saved were within what two runs tell apart, and they gave the language a second style, which the agents took up in place
of the functional one. What follows is what they measured.*

Then Hago got procedures (e9d3968): `var`, `:=`, `for`, `while`, `break`, `continue` and `return` in a block that is a pure
function. The third and fifth sessions, the costliest, were done again from the same code as the chains with the skill, which
now says when to use one. All four were right in everything. Each agent wrote one procedure, where the state changes most:
the parcels that leave the warehouses, the waiting orders placed after a receive. The rest stayed in the style of the code it
found.

| Session | Go | Hago with the skill | And procedures |
| --- | --- | --- | --- |
| 3 | 198 | 281, 300 | 293, 267 |
| 5 | 292 | 374, 364 | 381, 310 |

That is 3 % less in the third and 7 % less in the fifth, inside what two runs can tell apart.

Two new chains then wrote the first three sessions with procedures there from the start, and the skill's project threading
its state with a `for` (on 2026-12-22). All six were right in everything, in 5 to 7 turns:

| Session | 1 | 2 | 3 | All three |
| --- | --- | --- | --- | --- |
| Go | 163 | 151 | 198 | 512 |
| TypeScript | 159 | 171 | 195 | 525 |
| Hago | 251 | 244 | 272 | 767 |
| Hago with the skill | 231 | 237 | 290 | 758 |
| Hago with the skill and procedures | 167, 166 | 234, 222 | 266, 236 | 646 |

Hago goes from 1.48 times Go to 1.26 over three sessions, and the first, a program from nothing, costs what Go's does. The first
session also had `S.pack` and `.||.`, whose absence cost a turn before, so not all of it is the procedures. But the agents took
them up: by the third session each program had five or six procedures, nine and six `for` loops, and no `foldl` or `mapAccumL`
left.

The two chains with procedures went on to the fifth session, and were right in everything again:

| Session | 1 | 2 | 3 | 4 | 5 | All |
| --- | --- | --- | --- | --- | --- | --- |
| Go | 163 | 151 | 198 | 204 | 292 | 1008 |
| TypeScript | 159 | 171 | 195 | 197 | 250 | 972 |
| Hago | 251 | 244 | 272 | 259 | 391 | 1418 |
| Hago with the skill | 231 | 237 | 290 | 245 | 369 | 1372 |
| Hago with the skill and procedures | 167 | 228 | 251 | 255 | 382 | 1283 |

Over five sessions Hago costs 1.27 times Go with procedures, against 1.41 at first. One run of the fifth session cost 435: it
spent five turns on `digitToInt`, which gives a `Maybe` in Hago and an `Int` in Haskell, and which the hint for a `Maybe` did not
name; now it does, and so do AGENTS.md and the skill. The other run cost 330. By the fifth session the programs had five and
seven procedures, six and ten `for` loops, and no `foldl` or `mapAccumL`.

## Where the cost is

The programs at the end of the fifth session, read by an agent a part at a time to count their tokens, are the shortest in
Hago:

| Language | Tokens of the program |
| --- | --- |
| Go | 18,364 and 16,858 |
| TypeScript | 15,788 and 14,771 |
| Hago | 14,025 and 13,569 |

So what Hago costs more is not what the agent writes. What it generates beyond what it writes is thinking, which the transcript
does not keep but whose tokens it counts. Over the five sessions, on the mean of the two chains, in tokens:

| Language | Written | Thinking | Turns |
| --- | --- | --- | --- |
| Go | 56k | 21k | 25.5 |
| TypeScript | 50k | 23k | 26 |
| Hago with the skill and procedures | 54k | 48k | 40 |

About half of what Hago costs more is thinking, and half the turns, which are few errors of the compiler: they are `hago api`,
reading more and trying the program by hand. The control in Haskell thought 5.2k in the first session, Hago 5.5k and Go 2.1k.

## Against Lisette

[Lisette](https://lisette.run) 0.13.2 is a language like Rust that compiles to Go, released in 2026, so as new to the agents as
Hago, but not functional: `let mut`, `for`, `match`, `Option` and `Result`. Its `lis new` writes an AGENTS.md for agents, with
chapters in `target/.lisette/docs/`, and its README here (in `base-lis`) points at them as Hago's does at its AGENTS.md. Two
chains wrote the five sessions on 2026-12-22, with Opus 5.5 high as the others:

| Session | 1 | 2 | 3 | 4 | 5 | All | Times Go |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Go | 163 | 151 | 198 | 204 | 292 | 1008 | 1.00 |
| TypeScript | 159 | 171 | 195 | 197 | 250 | 972 | 0.96 |
| Hago with the skill and procedures | 167 | 228 | 251 | 255 | 382 | 1283 | 1.27 |
| Lisette | 428, 338 | 361, 337 | 358, 369 | 327, 428 | 677, 481 | 2052 | 2.04 |

All was right but one script of the first session in one chain (46 of 47). Each chain took 22.6 minutes, against 9.5 in Go
and 14.7 in Hago. Its programs took 16,806 and 17,494 tokens, and over the five sessions it wrote 64k, thought 57k and took 103.5
turns: 24 reading its chapters and `lis doc` again in each session, and the rest writing and checking a part at a time. The
errors it met most were `Missing write permission` (a method that changes `self` takes a `mut Ref<Self>`) and `No zero value for
missing key` (a map read is an `Option`).

So a new language thinks twice what Go does whether it is functional or not, and Haskell, which the agents know, thinks as much
in the first session: what thinks least is what the agents wrote most. What Hago saves against Lisette is turns: one command
that says every error, a skill of the steps, and a page for agents that is read once.

## Again, with `then do`

The fifth session of one chain spent three turns looking in `examples/` for how to write several steps after a `then`, and
met `unknown constructor: :=`. Now that error says they go in a `do`, and the skill and AGENTS.md show `if c then do`. Two new
chains wrote the five sessions with it (hago 77005f1, on 2026-12-22), and were right in everything:

| Session | 1 | 2 | 3 | 4 | 5 | All | Times Go |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Hago with the skill and procedures | 167 | 228 | 251 | 255 | 382 | 1283 | 1.27 |
| The same with `then do` | 190, 219 | 205, 217 | 252, 274 | 243, 255 | 296, 317 | 1234 | 1.22 |

No run met the error, and none went to `examples/`. The fifth session cost less because no run lost turns as the one did with
`digitToInt`; the first cost more with nothing changed for it. So the difference is inside what two runs tell apart: over four
chains Hago costs 1.25 times Go. The new ones took 34.5 turns, wrote 49k and thought 57k.

## Telling the agent to think less

Is the thinking the agent's care with what Hago does otherwise? Six runs wrote the third session from the same place, the end
of the second of one chain: three with the pages as they are, and three with AGENTS.md and the skill saying to write as in
Haskell and let `verify` say the differences, because a turn that mends them costs less than thinking them through (on
2026-12-22). All six were right in everything:

| | Cost | Thinking | Turns |
| --- | --- | --- | --- |
| As they are | 293, 287, 325 | 14.3k, 14.3k, 12.9k | 7, 6, 12 |
| Write as in Haskell | 305, 374, 281 | 11.9k, 13.1k, 16.3k | 13, 15, 6 |

The thinking stayed where it was, and the turns grew: the sentence was taken out. Go thought 4.8k in its third sessions, and wrote
as much as Hago does here.

And the other way: three runs more of the same third session with no list of what differs from Haskell, neither in AGENTS.md
nor in the skill, which kept its steps and its project:

| | Cost | Thinking | Turns |
| --- | --- | --- | --- |
| Without the lists | 291, 288, 311 | 10.9k, 10.5k, 13.7k | 9, 9, 9 |

They thought a sixth less (11.7k against 13.9k), took a turn more, one of them for a `String` used as a list, and cost the same.
In a third session the program already shows how Hago is written; in a first one the list is what there is. So the lists cost
at most 2k of thinking, and the rest of the 9k more than Go's 4.8k is not in what the pages say. The pages stay as they were.

## With Sonnet and Haiku

The same five sessions, two chains each in Go and in Hago, with Sonnet 5.5 and Haiku 5.5 (on 2026-12-22, hago 77005f1). The cost
counts tokens as before, so it compares languages within a model and not models by their price:

| Model | Language | 1 | 2 | 3 | 4 | 5 | All | Times Go | Right in the fifth |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Opus | Go | 163 | 151 | 198 | 204 | 292 | 1008 | 1.00 | all |
| Opus | Hago (four chains) | | | | | | 1259 | 1.25 | all |
| Sonnet | Go | 151 | 168 | 179 | 180 | 272 | 950 | 1.00 | all |
| Sonnet | Hago | 230 | 211 | 275 | 232 | 332 | 1279 | 1.35 | all |
| Haiku | Go | 312 | 388 | 507 | 534 | 668 | 2408 | 1.00 | 33 and 16 of 64 |
| Haiku | Hago | 357 | 516 | 578 | 540 | 743 | 2733 | 1.13 | 33 and 33 of 64 |

Sonnet was right in everything in both languages; it took 42 turns in Go and 58.5 in Hago, and thought 24k and 40k. Haiku read
"no 0 at the start but for 0.05" as refusing `0.50` in all four chains, in the first session, and none mended it later: so 14
scripts of 47 failed from the start, and more in later sessions as prices of that form spread. One Go chain broke more (16 of 64);
the Hago ones did not. Haiku spent the most of all, in both: 79.5 and 76.5 turns, and 140k and 189k of thinking.

So the gap between Hago and Go is smallest with the smallest model, which is wrong as often in either, and largest with Sonnet.

## A page and a game

The same kind of chain, three sessions each, with Opus 5.5 (on 2026-12-22): a page in Vef against React, in Vef's
`bench/agents` (its section "Three sessions, a page that grows"), and a game in Hög against Go with Ebitengine, in Hög's
`bench/agents`. All were right in every check.

| Task | Rival | Hago's | Times the rival | Thinking, rival and Hago's |
| --- | --- | --- | --- | --- |
| The shop, five sessions | Go 1,008 | 1,259 | 1.25 | 21k, 48k to 57k |
| The tool library, three sessions | React 1,208 | Vef 1,549 | 1.28 | 24k, 41k |
| Lanterns, three sessions | Go 606 | Hög 772 | 1.27 | 15k, 21k |

The three tasks give the same: what is written in Hago costs a quarter more than in Go or React, and is as right.
