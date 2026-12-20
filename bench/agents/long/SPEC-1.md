# The shop

A program for a shop: its products, what there is of each, and the orders of its customers. It reads commands from its
standard input, a line each, and writes what they answer on its standard output. A command that this page gives no answer
for writes nothing.

## Lines

- A line with nothing but spaces, or whose first character that is not a space is `#`, is nothing.
- The words of a line are separated by spaces, one or more. A NAME can also go between double quotes, `"Blue pen"`, and then
  it may have spaces; it has at least one character, and no quotes inside. A quote anywhere else is a bad command. What is
  written of a name never has the quotes.
- Commands are in small letters.

| | |
| --- | --- |
| SKU | a capital letter, and then capital letters, digits and `-`: `APPLE`, `T-SHIRT2` |
| ORDER, QTY | a whole number of one to six digits that does not start with 0 |
| AMOUNT | money: `1.50`, `0.05`, `1200.00`. One to seven digits, with no 0 at the start but for `0.05`, a point, and two digits |
| NAME, CUSTOMER | a word, or a text between quotes |

When something is wrong, the command writes one line, `error: ` and why, and changes nothing. If the line is not of the form
that this page gives for a command, with nothing more and nothing less, it is `error: bad command`. If it is, the errors of
each command are tried in the order in which they are given here.

## Products

- `product SKU NAME PRICE`: a new product, or another name and price for the one there is. PRICE is an AMOUNT above 0.00;
  with 0.00 it is a bad command.
- `receive SKU QTY`: this many more of it arrive. Error: `no product APPLE`.
- `stock`: a line for each product, in the order of their SKU (by the code of each character), with how many there are, and
  how many of those are reserved, if any are:

```
APPLE 10 (3 reserved)
PEN 0
```

## Orders

An order is a `draft` at first, and then `placed`, `shipped` or `cancelled`.

- `order CUSTOMER`: a new order, with no lines. Orders are numbered 1, 2, 3... It writes `order 1`.
- `add ORDER SKU QTY`: a line more. If the order has one of that SKU, the line has this many more. Errors: `no order 7`,
  `no product APPLE`, `order 7 is placed` (the state it is in, if it is not a draft).
- `remove ORDER SKU`: the line of that SKU goes away. Errors: `no order 7`, `order 7 is placed`, `order 7 has no APPLE`.
- `place ORDER`: what it has is reserved. Errors: `no order 7`, `order 7 is shipped` (if it is not a draft), `order 7 is empty`,
  `not enough APPLE`, for the first of its lines, in the order they were added, of which there are not that many free. What is
  free is what there is and is not reserved.
- `ship ORDER`: what it has leaves the shop, and is no longer reserved. Errors: `no order 7`, `order 7 is draft` (if it is
  not placed).
- `cancel ORDER`: a draft, or a placed order, whose reservations end. Errors: `no order 7`, `order 7 is shipped` (if it is
  neither).
- `show ORDER`: the order, with its lines in the order they were added. Error: `no order 7`.

```
order 1 Ana Paz: placed
  2 x APPLE Red apple 1.50 = 3.00
  1 x PEN Blue pen 2.00 = 2.00
total 5.00
```

- `orders`: a line for each order, by number. `orders placed` is only those in that state; a word that is not a state is a
  bad command.

```
1 Ana Paz placed 5.00
2 Bo draft 0.00
```

The names and the prices in an order are those of today while it is a draft, and after that, those of the moment it was placed
or, if it was cancelled as a draft, cancelled.
