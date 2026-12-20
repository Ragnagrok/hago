# Taxes and discounts

The shop has to charge taxes, and wants to give discounts. What is not here stays as it was.

- `product SKU NAME PRICE TAX`: TAX is a percent, a whole number from `0%` to `100%`, with no 0 at the start but for `0%`.
  It may be left out, as until now, and then it is `0%`, also when the product had another. Prices are without the tax.
- `bulk SKU QTY PRICE`: in an order with this many of it or more, each costs PRICE. A product may have several, each from its
  own QTY, and the one that counts is that of the largest QTY that the line reaches; given again for the same QTY, the new
  price takes the place of the old one. It stays when `product` changes the product. PRICE is above 0.00. Error: `no product APPLE`.
- `code CODE DISCOUNT SKU...`: a code for a discount, and the products that it is for; with no SKU, it is for all. CODE is
  written as a SKU is. DISCOUNT is a percent, from `1%` to `100%`, or an AMOUNT above 0.00. The same code given again is the new one.
  Error: `no product APPLE`, the first that there is not.
- `use ORDER CODE`: the order has the discount of the code. It has one at most: another takes its place, and `use ORDER none`
  leaves it with none. Errors: `no order 7`, `no code SPRING`, `order 7 is placed` (if it is not a draft).

How it is counted:

- What a line costs is its quantity by the price, of `product` or of `bulk`, and the price that `show` writes is the one used.
- A code with a percent takes it from each line that it is for, rounded to the cent. One with an amount takes from those lines,
  in order, all that each costs until the amount is used up, and never more than they cost.
- The net of a line is what is left. The tax of a rate is that percent of the sum of the nets of the lines with that rate,
  rounded to the cent.
- A half cent is rounded up.

`show` says it between the lines and the total:

```
order 1 Ana Paz: placed
  12 x APPLE Red apple 1.25 = 15.00
  1 x PEN Blue pen 2.00 = 2.00
code SPRING -1.70
net 15.30
tax 10% 1.35
tax 21% 0.38
total 17.03
```

`code` is there if the order has one, with all that it takes; a `tax` for each rate that a line has and is not 0%, from the
lowest; and `net` if there is a `code` or a `tax`. The total is the net and the taxes, also in `orders`.

All this is of today too while the order is a draft, the code and the `bulk` prices as well, and that of the moment it was placed
(or cancelled as a draft) after that.
