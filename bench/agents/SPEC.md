# A spreadsheet on the command line

A program that reads commands from its standard input, a line each, and writes what they answer on its
standard output. Blank lines, and those whose first character that is not a space is `#`, are ignored.

## The cells

A cell is named by a column, `A` to `Z`, and a row, 1 to 99: `B12`. Names of cells and of functions can be
written in small letters too. A cell holds nothing, or a formula and its value. Values are numbers (64-bit
floating point), texts, booleans and errors.

## The commands

| Command | |
|---|---|
| `A1 = 12.5` | a number: digits, with an optional `-` before and an optional `.` and digits after |
| `A1 = "some text"` | a text; inside, `""` is one `"` |
| `A1 = TRUE` | a boolean: `TRUE` or `FALSE`, in any case |
| `A1 = =B2*2` | a formula, after a second `=` |
| `A1 = hello there` | anything else is a text, as it is, without the spaces at its ends |
| `clear A1` | empties it |
| `print A1` | writes `A1: ` and its value; `A1: (empty)` if it is empty |
| `print A1:B3` | the same for each cell of the range that is not empty, by rows, and in a row by columns |
| `source A1` | writes `A1: ` and its formula in its normal form (see below); `A1: (empty)` if it is empty |
| `deps A1` | writes `A1: ` and the cells whose value depends on it, straight or through others, by column and then by row, with a space between; `A1: (none)` |
| `insert 3` | a new empty row 3: what was in row 3 and below goes one row down |
| `undo` | takes back the last command that changed something and has not been taken back: an assignment, a `clear` of a cell that was not empty, or an `insert`. With none left, writes `nothing to undo` |

Spaces around `=` and between words do not matter. `A1 =` with nothing after it is the same as `clear A1`. An
assignment writes nothing, whatever its value. Any other line, also one with a cell that does not exist as
`A0` or `AB1` or a range that is not as it should be, writes `error: ` and the line without the spaces at its
ends. A range can be written from any corner to the opposite one.

## The formulas

From what binds least to what binds most:

1. comparisons `=` `<>` `<` `<=` `>` `>=`, which do not chain (`1<2<3` is not a formula)
2. `&`, which joins texts
3. `+` `-`
4. `*` `/`
5. `-` before a value
6. `^`, to the right: `2^3^2` is 512. `-2^2` is -4, and `2^-1` is 0.5

All of 2 to 4 go to the left. A value is a number (digits, with an optional `.` and digits), a text in quotes,
`TRUE`, `FALSE`, a cell, a function with its arguments between parentheses and commas, or a formula between
parentheses. A range `A1:B3` can only be an argument of `SUM`, `AVERAGE`, `MIN`, `MAX` and `COUNT`. Spaces do not
matter between the parts. A formula whose value would be that of an empty cell, as `=B1`, is 0.

| Function | |
|---|---|
| `SUM` `AVERAGE` `MIN` `MAX` `COUNT` | one argument or more, values or ranges |
| `IF(c, a, b)` | a if c is true, else b; only the one that is chosen is computed |
| `ROUND(x, n)` | x with n decimals, n from 0 to 6; a half goes away from zero |
| `ABS(x)`, `LEN(t)` | the absolute value; how many characters a text has |

**What is expected.** Arithmetic, `ROUND` and `ABS` take numbers. An empty cell is 0 there, `""` for `&` and
`LEN`, and false for `IF`. A boolean is 1 or 0 where a number is expected, and a number is false where a
boolean is expected if it is 0, and true if it is not. `&` and `LEN` take any value, written as `print` does. A
text where a number or a boolean is expected is `#VALUE!`.

**Comparisons** give booleans. Two numbers, two texts (by their characters' codes) or two booleans (false is less)
are compared. An empty cell is taken as 0, `""` or false, as the other side is, and two empty cells are equal.
Of different types, `=` is false, `<>` is true, and the others are `#VALUE!`.

**In a range** given to a function only the numbers count: texts, booleans and empty cells are passed over.
Errors are not. An argument that is not a range is expected to be a number. `COUNT` says how many numbers there are;
`AVERAGE` of none is `#DIV/0!`, and `SUM`, `MIN` and `MAX` of none are 0.

**Errors** are values:

| | |
|---|---|
| `#PARSE!` | it is not a formula: also one with a range that is not the argument of a function, with a name that is neither a cell nor followed by `(`, or with a cell that does not exist, as `A0` or `A100` |
| `#NAME?` | a function that does not exist |
| `#ARGS!` | a function with a number of arguments that it does not take, or a range as an argument of one that takes none |
| `#CYCLE!` | a cell whose value depends on itself, straight or through others, and any that depends on it |
| `#DIV/0!` | a division by zero, also `0^-1` |
| `#VALUE!` | a value of a type that is not expected, `ROUND` with an `n` that is not a whole number from 0 to 6, or a result that is not a finite number, as `(-8)^0.5` |

The first three belong to the formula, and are its value whatever its cells have; a formula with several has the
first in the order of this table. When a formula has any of them it depends on no cell. Otherwise an
operation or a function with an error among what it computes has that error as its value: that of the first,
from left to right, in a range by rows. What depends on what, for `#CYCLE!` and `deps`, is said by the cells
that the formula names, and all those of its ranges, also in the part of an `IF` that is not computed.

## How values are written

A number has at most 6 decimals, rounded with a half away from zero, with no zeros at the end and no point if
there is nothing after it; `-0` is `0`. No exponent: the tests have no number of more than 15 digits. A text is
written as it is, and a boolean `TRUE` or `FALSE`.

## The normal form

`source` writes `=` and the formula with its parts together, with no spaces, the names of cells and functions and
the booleans in capitals, and the numbers, texts and parentheses as they were written. A formula that is
`#PARSE!` is written as it was, without the spaces at its ends. A cell with no formula is written as: a number, as
it was written; a text, always in quotes, with `""` for each `"` in it; a boolean, in capitals.

## Inserting a row

`insert N` takes N from 1 to 99. In every formula that is not `#PARSE!` the cells in row N or below are named one row
down; so a range with both its ends there moves, and one with only its last row there grows. If something would
go below row 99, a cell that is not empty or a cell that a formula names, `insert` writes `error: ` and the
line, as above, and nothing changes.
