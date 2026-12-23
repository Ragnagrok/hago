# A shop that asks a slow exchange for its prices

The [bank](../bank) had one obvious design that was safe in Go, one lock around everything, and every agent wrote it. Here
one lock is not enough: each order asks an exchange for its price, which takes 50 to 200 milliseconds, and a hundred orders at
once have to be answered within a second. So an order has to let go of the state while it waits, and then take stock and
money with the price it got, without selling what another order took in the meantime.

| | |
| --- | --- |
| [1](SPEC-1.md) | accounts, items and orders, each order asking the exchange; nothing sold twice, no account paying more than it has |
| [2](SPEC-2.md) | a price kept for 500 ms, one call for all the orders of an item that wait for it, a call that fails not kept, and orders that are cancelled |

[judge.py](judge.py) is the exchange too, and counts its calls. It builds the program with Go's race detector, checks it by
hand, and then with up to 100 clients at once: a hundred orders that must not wait for each other, sixty orders for the last
ten units, forty orders from an account that pays for ten, prices that move while orders on three accounts and three items
cross, and in the second session a hundred orders for one item that must make one call, a call that fails for twenty orders at
once, and cancels that race each other and new orders. [ref](ref) passes; with the stock and the money read before the price
comes, the judge sees 60 orders for 10 units, and with the kept prices read without the lock, a race.

[leave.py](leave.py) asks what the judge does not: the client whose order is asking the exchange goes away, and nine others
wait for that same call.

## On 2026-12-23

Two chains of two sessions in each language with Claude Opus 5.5, and two with Claude Haiku 5.5. **All sixteen sessions were
right in everything,** 8 checks in the first and 14 in the second, **with no race, in Go as in Hago.** Every agent let go of the
state while it asked, and checked stock and money again when the price came; every one shared the call of an item through
something that its waiters wait on.

| | Session 1 | Session 2 | Both | Turns |
| --- | --- | --- | --- | --- |
| Go, Opus | 199, 291 | 279, 335 | 552 | 25 |
| Hago, Opus | 350, 248 | 418, 303 | 660 | 31.5 |
| Go, Haiku | 220, 258 | 241, 290 | 505 | 19 |
| Hago, Haiku | 468, 395 | 337, 381 | 791 | 32 |

**What leave.py found was Hago's.** When the client of the order that asks went away, the four programs in Go answered the nine
that waited; of the four in Hago, one answered them, one answered all nine `502` with the exchange up, and in two they waited
for ever. `Network.HTTP.Server` cancelled a handler when its client went away, as a `race` cancels what loses it; the handler
that was asking stopped before it filled what the others waited on, and `try` does not stop a cancellation. The one that
worked asked in a thread of its own.

So the server now does as Go does: a handler goes on when its client goes away, and only a `stream` or `events`, which are for
that client alone, are cancelled, or a handler wrapped in `stopsWhenGone`. With that, the three programs that failed answer
the nine, as they are.
