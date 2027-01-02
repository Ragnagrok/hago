// Bits and integers of fixed sizes, for Data.Bits, Data.Word and Data.Int.
// A program gets this part of the runtime only if it uses one of its
// functions; see runtime.go.
package main

import (
	rt_big "math/big"
	rt_bits "math/bits"
	rt_unsafe "unsafe"
)

// --- runtime ---

// Go's integers: Int is int, Word8 is uint8, Int64 is int64.
type rt_integral interface {
	~int | ~int8 | ~int16 | ~int32 | ~int64 | ~uint | ~uint8 | ~uint16 | ~uint32 | ~uint64
}

// A fixed-size integer as a Double, for Real: a Word64 past Int's range too.
func rt_integralToDouble[T rt_integral](a T) float64 { return float64(a) }

func rt_bitAnd[T rt_integral](a, b T) T { return a & b }
func rt_bitOr[T rt_integral](a, b T) T  { return a | b }
func rt_bitXor[T rt_integral](a, b T) T { return a ^ b }
func rt_bitNot[T rt_integral](a T) T    { return ^a }

// The bits of a moved n places to the left within its size, those that
// fall off coming back on the right; a negative n rotates right.
func rt_rotateL[T rt_integral](a T, n rt_Int) T {
	size := rt_bitSize(a)
	mask := ^uint64(0) >> uint(64-size)
	n = (n%size + size) % size
	u := uint64(a) & mask
	return T((u<<uint(n) | u>>uint(size-n)) & mask)
}

// Integer's bits, as two's complement with ones without end before a
// negative number, which is what math/big does.
func rt_integerAnd(a, b *rt_big.Int) *rt_big.Int { return new(rt_big.Int).And(a, b) }
func rt_integerOr(a, b *rt_big.Int) *rt_big.Int  { return new(rt_big.Int).Or(a, b) }
func rt_integerXor(a, b *rt_big.Int) *rt_big.Int { return new(rt_big.Int).Xor(a, b) }
func rt_integerNot(a *rt_big.Int) *rt_big.Int    { return new(rt_big.Int).Not(a) }

func rt_integerShiftL(a *rt_big.Int, n rt_Int) *rt_big.Int {
	if n >= 0 {
		return new(rt_big.Int).Lsh(a, uint(n))
	}
	return new(rt_big.Int).Rsh(a, uint(-n))
}

func rt_integerTestBit(a *rt_big.Int, i rt_Int) bool {
	// past the last bit they are all the sign's, and so, in GHC, is one that
	// there is not
	if i < 0 {
		return a.Sign() < 0
	}
	return a.Bit(int(min(i, 1<<31-1))) == 1
}

func rt_integerPopCount(a *rt_big.Int) rt_Int {
	if a.Sign() < 0 {
		return -rt_integerPopCount(new(rt_big.Int).Neg(a))
	}
	n := 0
	for _, w := range a.Bits() {
		n += rt_bits.OnesCount(uint(w))
	}
	return rt_Int(n)
}
func rt_bitSize[T rt_integral](a T) rt_Int { return rt_Int(rt_unsafe.Sizeof(a)) * 8 }
func rt_bitTest[T rt_integral](a T, i rt_Int) bool {
	return i >= 0 && i < rt_bitSize(a) && (a>>uint(i))&1 == 1
}

// A shift by a negative count, or by the size or more, gives what shifting
// one place at a time would: no bits, or for a signed right shift the sign.
func rt_shiftL[T rt_integral](a T, n rt_Int) T {
	if n < 0 {
		return rt_shiftR(a, -n)
	}
	return a << uint(n)
}

func rt_shiftR[T rt_integral](a T, n rt_Int) T {
	if n < 0 {
		return rt_shiftL(a, -n)
	}
	return a >> uint(n)
}

// The bits set, of the type's own size: popCount (-1 :: Int8) is 8.
func rt_popCount[T rt_integral](a T) rt_Int {
	size := rt_bitSize(a)
	return rt_Int(rt_bits.OnesCount64(uint64(a) & (^uint64(0) >> uint(64-size))))
}

func rt_leadingZeros[T rt_integral](a T) rt_Int {
	size := rt_bitSize(a)
	return rt_Int(rt_bits.LeadingZeros64(uint64(a)&(^uint64(0)>>uint(64-size)))) - (64 - size)
}

func rt_trailingZeros[T rt_integral](a T) rt_Int {
	size := rt_bitSize(a)
	if t := rt_Int(rt_bits.TrailingZeros64(uint64(a))); t < size {
		return t
	}
	return size
}

// Division as Haskell's: quot and rem round towards zero, div and mod
// towards negative infinity; by zero is an error, as for Int.
func rt_quotOf[T rt_integral](a, b T) T {
	if b == 0 {
		panic("divide by zero")
	}
	return a / b
}

func rt_remOf[T rt_integral](a, b T) T {
	if b == 0 {
		panic("divide by zero")
	}
	return a % b
}

func rt_divOf[T rt_integral](a, b T) T {
	q, r := rt_quotOf(a, b), a%b
	if r != 0 && (r < 0) != (b < 0) {
		q--
	}
	return q
}

func rt_modOf[T rt_integral](a, b T) T {
	r := rt_remOf(a, b)
	if r != 0 && (r < 0) != (b < 0) {
		r += b
	}
	return r
}

// Conversions, which keep the low bits, as Go's and Haskell's fromIntegral.
func rt_fromInt[T rt_integral](n rt_Int) T      { return T(n) }
func rt_toInt[T rt_integral](a T) rt_Int        { return rt_Int(a) }
func rt_wordToInteger(a uint64) *rt_big.Int     { return new(rt_big.Int).SetUint64(a) }
func rt_wordToUint64[T rt_integral](a T) uint64 { return uint64(a) }
