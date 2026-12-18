// The digits of a floating-point number, for Numeric's showFFloat and its
// kind. A program gets this part of the runtime only if it uses one of its
// functions; see runtime.go.
package main

import (
	rt_strconv "strconv"
	rt_strings "strings"
)

// --- runtime ---

// The shortest digits that make the same float64 or float32 (bits 64 or
// 32), and e, so that x = 0.ddd × 10^e, as Haskell's floatToDigits gives
// them; x is not negative, and 0 is "0" and 0.
func rt_floatToDigits(x float64, bits int) (string, int) {
	if x == 0 {
		return "0", 0
	}
	g := rt_strconv.FormatFloat(x, 'e', -1, bits)
	mant, exp, _ := rt_strings.Cut(g, "e")
	e, _ := rt_strconv.Atoi(exp)
	return rt_strings.Replace(mant, ".", "", 1), e + 1
}

func rt_floatDigits(x float64, bits rt_Int) string {
	ds, _ := rt_floatToDigits(x, int(bits))
	return ds
}

func rt_floatExponent(x float64, bits rt_Int) rt_Int {
	_, e := rt_floatToDigits(x, int(bits))
	return rt_Int(e)
}

// A number in hexadecimal as GHC's showHFloat writes it: Go's, but that its
// exponent has no plus and no leading zeros, except in 0x0p+0.
func rt_floatHex(x float64, bits rt_Int) string {
	mant, exp, _ := rt_strings.Cut(rt_strconv.FormatFloat(x, 'x', -1, int(bits)), "p")
	e, _ := rt_strconv.Atoi(exp)
	if x == 0 {
		return mant + "p+0"
	}
	return mant + "p" + rt_strconv.Itoa(e)
}
