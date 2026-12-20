# By the kilo, and orders that wait

What is not here stays as it was.

**Some products are sold by the kilo.** `product SKU NAME PRICE TAX kg` is one, whose price is that of a kilo; TAX may be left out here
too. Given again for a product that there is, it has to be sold as it was: if not, the error is `APPLE is sold by the kilo` or
`PEN is sold by the unit`.

- A QTY, in any command, may now have decimals: `2.5`, `0.125`, `3`, `1.50`. It is one to six digits, with no 0 at the start but for
  `0.5`, and then, if it has them, a point and one to three digits. It is above 0.
- If the product is sold by the unit, a QTY that is not whole is an error, `PEN is sold by the unit`. It comes after those of what there is not (the
  order, the product, the warehouse, and in `return`, `order 7 has no PEN`) and before the others; in `return`, it also comes after that of the state.
- What a line costs is rounded to the cent, a half up.
- A quantity of what is sold by the kilo is written with ` kg` after it, and with no decimals that say nothing: `2.5 kg`, `3 kg`, `0.125 kg`. Those of
  the rest, as until now:

```
order 1 Ana Paz: sending
  1.25 kg x APPLE Red apple 1.50 = 1.88
  2 x PEN Blue pen 2.00 = 4.00
total 5.88
parcel 1 from MAIN: 1.25 kg APPLE
returned 0.5 kg APPLE 0.75

APPLE 8.75 kg (2 kg reserved)
  MAIN 6 kg (2 kg reserved)
  SOUTH 2.75 kg
```

**An order of which there is not enough waits.** `place ORDER` no longer has the error `not enough APPLE`. The order is then `waiting`, a new
state, nothing is reserved for it, and it writes `order 7 waits for APPLE`, with the SKU that the error had. The error of the limit is still
there, and is the only thing written then. What the order has is that of this moment, as if it was placed, and the customer owes it too.

- After each `receive`, `return` and `cancel`, the orders that wait are looked at, from the one that began to wait first. One of which there is now enough
  of every line is placed, reserving as `place` does, and it writes `order 7 placed`, after what the command writes. One of which there is not goes on
  waiting, and the next is looked at.
- `cancel` can also be of an order that waits: it is then `cancelled`. `ship` cannot: `order 7 is waiting`.
- `orders waiting` is also a command.
