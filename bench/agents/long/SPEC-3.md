# Warehouses

The shop now keeps its products in several places, and an order may leave in parts. What is not here stays as it was.

- `warehouse W`: a new warehouse. W is written as a SKU is. There is one from the start, `MAIN`. Error: `warehouse SOUTH exists`.
- `receive SKU QTY W`: it arrives at that warehouse. With no W, at MAIN. Errors: `no product APPLE`, `no warehouse SOUTH`.
- `move SKU QTY FROM TO`: from a warehouse to another. What is reserved does not move. Errors: `no product APPLE`,
  `no warehouse SOUTH` (FROM is looked at first), `not enough APPLE in SOUTH`.
- `stock`: the line of each product is of all the warehouses together. If there is more than one warehouse, a line follows for each one
  that has any of it, in the order in which the warehouses were made:

```
APPLE 10 (3 reserved)
  MAIN 6 (3 reserved)
  SOUTH 4
PEN 0
```

- `place ORDER` reserves in the warehouses, a line of the order after another. A line is reserved whole in the first warehouse, in
  the order they were made, that has all of it free. If none has, what each has free is taken, in that order, until there is
  enough. `not enough APPLE` is when there is not enough in all of them together.
- `ship ORDER W` sends what the order has reserved in that warehouse. `ship ORDER` sends all that is left to send, a parcel from each
  warehouse that has some, in the order in which the warehouses were made. An order of which a part has left and a part has not is
  `sending`, a new state, and it is `shipped` when all has. Errors: `no order 7`, `no warehouse SOUTH`, `order 7 is draft` (if it is
  neither placed nor sending), `order 7 has nothing in SOUTH`.
- It writes the parcels it sends, numbered 1, 2, 3... in each order, with what each has in the order of the order's lines. `show`
  writes the same lines for those of the order, after the total:

```
parcel 1 from MAIN: 2 APPLE, 1 PEN
parcel 2 from SOUTH: 4 APPLE
```

- `cancel ORDER` can also be of an order that is sending: what has not left is no longer reserved nor in the order, and the
  order is then `shipped`, with a line for what did leave. Each line keeps the price it had, though it is now for fewer, and the
  code and the taxes are counted again on those lines.
- `orders sending` is also a command.
