// Writes the expressions bench/parsec/run.sh parses, always the same: lines
// such as "let lettuce = 3 * (x + 12) in lettuce - index ^ 2 + 7;", with
// names that start like the keywords (letter, inside, index), so that a
// keyword must not be the start of a name.
package main

import (
	"bufio"
	"fmt"
	"math/rand/v2"
	"os"
)

var names = []string{"x", "y", "letter", "inside", "lettuce", "index", "alpha", "beta"}

func expr(r *rand.Rand, d int) string {
	if d == 0 || r.IntN(4) == 0 {
		if r.IntN(2) == 0 {
			return fmt.Sprint(r.IntN(1000))
		}
		return names[r.IntN(len(names))]
	}
	switch r.IntN(6) {
	case 0:
		return "(let " + names[r.IntN(len(names))] + " = " + expr(r, d-1) + " in " + expr(r, d-1) + ")"
	case 1:
		return "(" + expr(r, d-1) + ")"
	case 2:
		return expr(r, d-1) + " ^ " + fmt.Sprint(1+r.IntN(3))
	case 3:
		return expr(r, d-1) + " * " + expr(r, d-1)
	case 4:
		return expr(r, d-1) + " - " + expr(r, d-1)
	default:
		return expr(r, d-1) + " + " + expr(r, d-1)
	}
}

func main() {
	r := rand.New(rand.NewPCG(1, 2))
	w := bufio.NewWriter(os.Stdout)
	defer w.Flush()
	for i := 0; i < 150000; i++ {
		fmt.Fprintln(w, expr(r, 4)+";")
	}
}
