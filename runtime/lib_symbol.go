// Symbols, for Data.Symbol: strings interned by Go's unique package, which
// keeps one copy of each for as long as something holds its handle. A
// program gets this part of the runtime only if it uses it; see runtime.go.
package main

import (
	rt_unique "unique"
)

// --- runtime ---

// A pointer to the one copy of the string: two handles are equal (==, and as
// keys of a map) when their strings are.
type rt_Symbol = rt_unique.Handle[string]

func rt_intern(s string) rt_Symbol { return rt_unique.Make(s) }

func rt_unintern(x rt_Symbol) string { return x.Value() }

func rt_symbolEq(x, y rt_Symbol) bool { return x == y }
