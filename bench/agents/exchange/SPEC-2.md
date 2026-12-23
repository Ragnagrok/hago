# Prices that are kept, and orders that are cancelled

The exchange now charges for every call. What SPEC.md says goes on holding, with these changes; the rule is the same,
every answer as if one after another, in some order, and orders do not wait for each other.

- **A price is kept for 500 milliseconds** after the exchange gave it: an order for the same item within that time uses
  it, and does not ask. The 500 milliseconds count from when the answer came.
- **One call for many orders:** while the exchange is being asked for the price of an item, an order for the same item
  waits for that answer, and does not ask again. A hundred orders for one item at once make one call; for ten items,
  ten calls. A call that fails (`502` for every order that waited for it) keeps nothing: the next order asks again.
- `DELETE /orders/ID` cancels an order: `200` `ok`, and its quantity goes back to the item's stock and its total back to
  the account, at once. An order that is cancelled already: `410` `cancelled`. An id that is not a number of an order
  answered `201`: `404` `no order`.
- `GET /orders/ID` answers `200` and `ACCOUNT SKU QTY TOTAL` and then ` cancelled` if it is.
- `GET /stats` answers `orders O refused R down D cancelled C calls K`: K is how many times the exchange was asked.
