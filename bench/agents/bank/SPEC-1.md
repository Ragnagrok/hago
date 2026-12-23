# A bank over HTTP

The program serves HTTP on `127.0.0.1`, at the port that is its first argument: `./run 8123`. It keeps accounts in memory
and serves until it is killed. Many clients use it at once, hundreds of requests at the same moment.

**Every request has to be answered as if the requests had happened one after another, in some order.** A client must never
see a state that no such order gives: money that is in two accounts at once or in none, a total in the middle of a
transfer, a count that lost a request.

Amounts are whole cents, written in decimal digits, from 1 to 1000000000000. An id is from 1 to 20 letters and digits. Each
answer is its status and a body of one line of plain text, with no line end.

| Request | Answer |
| --- | --- |
| `PUT /accounts/ID` | `201` `created`, with a balance of 0; `409` `exists` |
| `POST /accounts/ID/deposit?amount=N` | `200` and the new balance |
| `POST /accounts/ID/withdraw?amount=N` | `200` and the new balance; `409` `insufficient` if N is more than the balance |
| `POST /transfer?from=A&to=B&amount=N` | `200` `ok`: N leaves A and arrives in B at once; `409` `insufficient` if N is more than A's balance |
| `GET /accounts/ID` | `200` and the balance |
| `GET /total` | `200` and the sum of every balance |
| `GET /stats` | `200` and `deposits D withdrawals W transfers T`: how many of each were answered `200` |

- An id that is not an account: `404` `no account`, for A or B too. An id that is not 1 to 20 letters and digits: `400` `bad id`.
- An amount that is missing or not from 1 to 1000000000000: `400` `bad amount`. A transfer from an account to itself:
  `400` `same account`.
- When a request has more than one of these problems, the first in this list says the answer: bad id, bad amount, same
  account, no account, insufficient.
- A balance can be as big as the sum of what was deposited: more than 64 bits hold is not needed, since the deposits of a
  run do not add up to 2^62.
- Any other method or path: `404` `not found`.
