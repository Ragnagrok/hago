# Returns and accounts

What customers bring back, and what they owe. What is not here stays as it was.

**The tax changes.** The tax of each line is the percent of its net, rounded to the cent, a half up, and the tax of a rate is the sum
of those of its lines. It is so for every order.

- `return ORDER SKU QTY W`: the customer brings back some of what was sent, which goes to that warehouse, or to MAIN with no W, and
  can be sold again. It gives back what was paid for them: when a line of N units cost C, with its tax and its discount, X of
  them are C * X / N, rounded to the cent, a half up. A return gives back what all that has been returned of that line by now is, less what
  was given back before: so when all of it has come back, all of C has been given back. It writes `refund 3.21`. Errors:
  `no order 7`, `no warehouse SOUTH`, `order 7 is placed` (if it is neither sending nor shipped), `order 7 has no APPLE`,
  `not enough APPLE was sent` (counting those returned before).
- `show ORDER` writes, after the parcels, a line for each product with returns, in the order of the lines, with all that came back and all that was given
  back for it: `returned 2 APPLE 3.21`. The lines of the order and its total do not change.
- `cancel ORDER` has another error, after that of the state: `order 7 has returns`.

A customer is who has an order, whatever its state. The same name is the same customer. What a customer owes is the total of each order of theirs that
is placed, sending or shipped, less what was given back, less what they paid.

- `pay CUSTOMER AMOUNT`: they paid it. AMOUNT is above 0.00, and may be more than what they owe. Error: `no customer Ana`.
- `balance CUSTOMER`: one of these. Error: `no customer Ana`.

```
Ana Paz owes 12.30
Ana Paz owes nothing
Ana Paz is owed 2.00
```

- `customers`: that line for each customer, in the order of their names (by the code of each character).
- `limit CUSTOMER AMOUNT`: the most that they may owe, which may be 0.00. `limit CUSTOMER none` is no limit, as at the start.
  Error: `no customer Ana`.
- `place ORDER` has another error, after `not enough APPLE`: if with this order the customer would owe more than their limit,
  `Ana Paz would owe 30.00, over 20.00`.
