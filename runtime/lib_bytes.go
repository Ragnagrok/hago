// Bytes, for Data.ByteString: a ByteString is a []byte that Hago code never
// changes, so a part of one shares its array, and a String, which never
// changes either, is seen as one without copying. A program gets this part
// of the runtime only if it uses one of its functions; see runtime.go.
package main

import (
	rt_bytes "bytes"
	rt_errors "errors"
	rt_os "os"
	rt_slices "slices"
	rt_strconv "strconv"
	rt_strings "strings"
	rt_utf8 "unicode/utf8"
	rt_unsafe "unsafe"
)

// --- runtime ---

// The bytes of a String, and the String of some bytes, whether they are
// UTF-8 or not.
func rt_bytesOfString(s string) []byte {
	return rt_unsafe.Slice(rt_unsafe.StringData(s), len(s))
}

func rt_bytesToString(b []byte) string {
	return rt_unsafe.String(rt_unsafe.SliceData(b), len(b))
}

var rt_notUTF8 = rt_errors.New("not UTF-8")

func rt_bytesDecode(b []byte) (string, error) {
	if !rt_utf8.Valid(b) {
		return "", rt_notUTF8
	}
	return rt_bytesToString(b), nil
}

func rt_bytesIsUTF8(b []byte) bool { return rt_utf8.Valid(b) }

// Each byte that is not part of a character is U+FFFD, as where Go ranges
// over a string.
func rt_bytesDecodeLenient(b []byte) string {
	if rt_utf8.Valid(b) {
		return rt_bytesToString(b)
	}
	return string([]rune(string(b)))
}

// The bytes from i to j, which must be in range, i no more than j. The
// slice's capacity ends with it, as that of every one made here does, so
// that Go code that appends to it copies it instead of writing on bytes
// that are another ByteString's.
func rt_bytesSlice(i, j rt_Int, b []byte) []byte { return b[i:j:j] }

func rt_bytesPack(l List[byte]) []byte {
	var b []byte
	for ; l != nil; l = l.F1.force() {
		b = append(b, l.F0)
	}
	return rt_slices.Clip(b)
}

func rt_bytesFilter(p func(byte) bool, b []byte) []byte {
	return rt_slices.Clip(rt_vecFilter(p, b))
}

// The bytes as a list made as it is read: a cell takes far more than a byte.
func rt_bytesUnpack(b []byte) List[byte] {
	if len(b) == 0 {
		return nil
	}
	return &Cons[byte]{b[0], rt_lazy(func() List[byte] { return rt_bytesUnpack(b[1:]) })}
}

func rt_bytesEqual(a, b []byte) bool     { return rt_bytes.Equal(a, b) }
func rt_bytesCompare(a, b []byte) rt_Int { return rt_Int(rt_bytes.Compare(a, b)) }
func rt_bytesClone(b []byte) []byte      { return rt_slices.Clip(rt_bytes.Clone(b)) }

func rt_bytesJoin(sep []byte, l List[[]byte]) []byte {
	var parts [][]byte
	for ; l != nil; l = l.F1.force() {
		parts = append(parts, l.F0)
	}
	return rt_slices.Clip(rt_bytes.Join(parts, sep))
}

func rt_bytesSort(b []byte) []byte {
	c := rt_bytesClone(b)
	rt_slices.Sort(c)
	return c
}

// Where something is first or last, or -1.
func rt_bytesIndex(part, b []byte) rt_Int       { return rt_Int(rt_bytes.Index(b, part)) }
func rt_bytesIndexByte(x byte, b []byte) rt_Int { return rt_Int(rt_bytes.IndexByte(b, x)) }
func rt_bytesLastByte(x byte, b []byte) rt_Int  { return rt_Int(rt_bytes.LastIndexByte(b, x)) }
func rt_bytesCountByte(x byte, b []byte) rt_Int { return rt_Int(rt_bytes.Count(b, []byte{x})) }

func rt_bytesIndexFunc(p func(byte) bool, b []byte) rt_Int {
	for i, x := range b {
		if p(x) {
			return rt_Int(i)
		}
	}
	return -1
}

func rt_bytesLastFunc(p func(byte) bool, b []byte) rt_Int {
	for i := len(b) - 1; i >= 0; i-- {
		if p(b[i]) {
			return rt_Int(i)
		}
	}
	return -1
}

// As GHC shows a ByteString: a String literal with a character for each
// byte, those past ASCII by their codes.
func rt_bytesShow(b []byte) string {
	var sb rt_strings.Builder
	sb.WriteByte('"')
	for i, x := range b {
		next := rune(-1)
		if i+1 < len(b) {
			next = rune(b[i+1])
		}
		if x < rt_utf8.RuneSelf {
			rt_showLit(&sb, rune(x), '"', next)
			continue
		}
		sb.WriteByte('\\')
		sb.WriteString(rt_strconv.Itoa(int(x)))
		if next >= '0' && next <= '9' {
			sb.WriteString("\\&")
		}
	}
	sb.WriteByte('"')
	return sb.String()
}

// The bytes a literal read as a String stands for, a character each.
func rt_bytesFromCodes(s string) ([]byte, error) {
	b := make([]byte, 0, len(s))
	for _, r := range s {
		if r > 0xff {
			return nil, rt_strconv.ErrRange
		}
		b = append(b, byte(r))
	}
	return b, nil
}

func rt_readFileBytes(path string) ([]byte, error) {
	b, err := rt_os.ReadFile(path)
	return rt_slices.Clip(b), err
}

func rt_writeFileBytes(path string, b []byte) error { return rt_os.WriteFile(path, b, 0o644) }

func rt_appendFileBytes(path string, b []byte) error {
	return rt_appendFile(path, rt_bytesToString(b))
}
