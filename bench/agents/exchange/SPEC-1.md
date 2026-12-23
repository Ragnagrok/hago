# A shop that asks an exchange for its prices

The program serves HTTP on `127.0.0.1`, at the port that is its first argument, and asks an exchange for prices at the
URL that is its second: `./run 8123 http://127.0.0.1:9000`. It keeps accounts and items in memory and serves until it is
killed. Many clients use it at once.

**The exchange is slow:** `GET <exchange>/price/SKU` answers after 50 to 200 milliseconds with `200` and the price of one
unit, in whole cents, as a line of plain text, or with `503` when it is down. Prices change from one call to the next.

**Orders do not wait for each other.** While an order waits for the exchange, every other request goes on: a hundred
orders at once, each waiting 200 milliseconds for its price, are all answered within a second. And **every answer is as
if the requests had happened one after another, in some order**: stock is never sold twice, an account never pays more
than it has, and what an order takes is what it says it took.

Amounts are whole cents in decimal digits, from 1 to 1000000000000; a quantity is from 1 to 1000000. An id, of an account
or of an item, is from 1 to 20 letters and digits. Each answer is its status and a body of one line of plain text, with
no line end.

| Request | Answer |
| --- | --- |
| `PUT /accounts/ID?balance=N` | `201` `created`; `409` `exists`. N may be 0 here |
| `PUT /items/SKU?stock=N` | `201` `created`; `409` `exists`. N may be 0 here |
| `POST /orders?account=A&item=SKU&qty=Q` | asks the exchange for the price P of SKU, then `201` and `ID TOTAL`: the order's id (1 for the first order of the run that is answered `201`, then 2, and so on) and P × Q. The order takes Q from the item's stock and P × Q from the account's balance, at once |
| `GET /accounts/ID` | `200` and the balance |
| `GET /items/SKU` | `200` and the stock |
| `GET /stats` | `200` and `orders O refused R down D`: orders answered `201`, `409` and `502` |

- **An order that cannot be made changes nothing:** `409` `no stock` if the stock is less than Q when its price comes
  back, and `409` `insufficient` if the balance is less than P × Q then; `502` `exchange down` if the exchange answers
  anything but `200` and a number, or does not answer within 2 seconds.
- The account and the item are looked for before the exchange is asked: `404` `no account`, `404` `no item`, and the
  exchange is not asked.
- An id that is not 1 to 20 letters and digits: `400` `bad id`. An amount or a quantity that is missing or out of its
  range: `400` `bad amount`. When a request has more than one of these problems, the first in this list says the answer:
  bad id, bad amount, no account, no item, and then, after the exchange, exchange down, no stock, insufficient.
- Any other method or path: `404` `not found`.
