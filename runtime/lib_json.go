// JSON, for Data.Json. A document is checked whole and once, and what it has
// is written down in one slice (rt_jsonNode), in the order of the text: a
// decoder moves over the slice, and a string or a number is only taken out of
// the text at the type it is read as, so nothing is lost on the way, and what
// nobody reads costs nothing more. No step of reading the text calls itself,
// so no document can overflow the stack. A program gets this part of the
// runtime only if it uses one of its functions; see runtime.go.
package main

import (
	rt_errors "errors"
	rt_math "math"
	rt_big "math/big"
	rt_slices "slices"
	rt_strconv "strconv"
	rt_strings "strings"
	rt_utf16 "unicode/utf16"
	rt_utf8 "unicode/utf8"
	rt_unsafe "unsafe"
)

// --- runtime ---

// What a value is, in the order Data.Json's kindName has them.
const (
	rt_jsonNull = iota
	rt_jsonFalse
	rt_jsonTrue
	rt_jsonNumber
	rt_jsonString
	rt_jsonArray
	rt_jsonObject
)

// A value of a document, or an object's key, which goes before its value.
// A scalar's text is from start to end, a string's without the quotes; end
// is, for an array or an object, the place of the node after the last one
// inside it.
type rt_jsonNode struct {
	start, end int
	kind       uint8
	escaped    bool
}

type rt_jsonDoc struct {
	text  string
	nodes []rt_jsonNode
}

// A value of a document: where a decoder is.
type rt_JsonAt struct {
	doc *rt_jsonDoc
	i   int
}

// As deep as encoding/json goes: a decoder of a type that contains itself
// calls itself once per level.
const rt_jsonDepth = 10000

// Reads a document or, if many, all those there are one after another, as
// the elements of an array.
func rt_jsonParse(s string, many bool) (rt_JsonAt, error) {
	if !rt_utf8.ValidString(s) {
		i := 0
		for r, n := rt_utf8.DecodeRuneInString(s); r != rt_utf8.RuneError || n != 1; r, n = rt_utf8.DecodeRuneInString(s[i:]) {
			i += n
		}
		return rt_JsonAt{}, rt_jsonError(s, i, "a byte that is not UTF-8")
	}
	doc := &rt_jsonDoc{text: s}
	nodes := make([]rt_jsonNode, 0, 8+len(s)/16)
	var open []int // the arrays and objects around this place
	deepest := rt_jsonDepth
	i := len(s) - len(rt_strings.TrimPrefix(s, "\xef\xbb\xbf"))
	if many {
		nodes = append(nodes, rt_jsonNode{kind: rt_jsonArray})
		open = append(open, 0)
		deepest++
	}

value:
	i = rt_jsonSpace(s, i)
	if i == len(s) {
		if many && len(open) == 1 {
			nodes[0].end = len(nodes)
			doc.nodes = nodes
			return rt_JsonAt{doc, 0}, nil
		}
		return rt_JsonAt{}, rt_jsonExpected(s, i, "a value")
	}
	switch c := s[i]; c {
	case '{', '[':
		if len(open) == deepest {
			return rt_JsonAt{}, rt_jsonError(s, i, "arrays and objects more than "+rt_strconv.Itoa(rt_jsonDepth)+" deep")
		}
		open = append(open, len(nodes))
		kind := uint8(rt_jsonArray)
		if c == '{' {
			kind = rt_jsonObject
		}
		nodes = append(rt_jsonGrow(nodes, i, len(s)), rt_jsonNode{start: i, kind: kind})
		i = rt_jsonSpace(s, i+1)
		if i < len(s) && s[i] == c+2 { // ] is two after [, and } after {
			goto end
		}
		if c == '{' {
			goto key
		}
		goto value
	case '"':
		end, escaped, err := rt_jsonScan(s, i+1)
		if err != nil {
			return rt_JsonAt{}, err
		}
		nodes = append(rt_jsonGrow(nodes, i, len(s)), rt_jsonNode{i + 1, end, rt_jsonString, escaped})
		i = end + 1
	case '-', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9':
		end, what := rt_jsonNumberEnd(s, i)
		if what != "" {
			return rt_JsonAt{}, rt_jsonExpected(s, end, what)
		}
		nodes = append(rt_jsonGrow(nodes, i, len(s)), rt_jsonNode{start: i, end: end, kind: rt_jsonNumber})
		i = end
	default:
		word, kind := "null", uint8(rt_jsonNull)
		switch c {
		case 't':
			word, kind = "true", rt_jsonTrue
		case 'f':
			word, kind = "false", rt_jsonFalse
		}
		if !rt_strings.HasPrefix(s[i:], word) {
			return rt_JsonAt{}, rt_jsonExpected(s, i, "a value")
		}
		nodes = append(rt_jsonGrow(nodes, i, len(s)), rt_jsonNode{start: i, end: i + len(word), kind: kind})
		i += len(word)
	}

after: // a value has ended
	if len(open) == 0 {
		if i = rt_jsonSpace(s, i); i < len(s) {
			return rt_JsonAt{}, rt_jsonExpected(s, i, "the end of the document")
		}
		doc.nodes = nodes
		return rt_JsonAt{doc, 0}, nil
	}
	if many && len(open) == 1 {
		goto value
	}
	i = rt_jsonSpace(s, i)
	if nodes[open[len(open)-1]].kind == rt_jsonArray {
		if i < len(s) && s[i] == ',' {
			i++
			goto value
		}
		if i < len(s) && s[i] == ']' {
			goto end
		}
		return rt_JsonAt{}, rt_jsonExpected(s, i, "a comma or ]")
	}
	if i < len(s) && s[i] == ',' {
		i++
		goto key
	}
	if i < len(s) && s[i] == '}' {
		goto end
	}
	return rt_JsonAt{}, rt_jsonExpected(s, i, "a comma or }")

end: // at a ] or a }
	nodes[open[len(open)-1]].end = len(nodes)
	open = open[:len(open)-1]
	i++
	goto after

key:
	i = rt_jsonSpace(s, i)
	if i == len(s) || s[i] != '"' {
		return rt_JsonAt{}, rt_jsonExpected(s, i, "a key in double quotes")
	}
	{
		end, escaped, err := rt_jsonScan(s, i+1)
		if err != nil {
			return rt_JsonAt{}, err
		}
		nodes = append(rt_jsonGrow(nodes, i, len(s)), rt_jsonNode{i + 1, end, rt_jsonString, escaped})
		i = rt_jsonSpace(s, end+1)
	}
	if i == len(s) || s[i] != ':' {
		return rt_JsonAt{}, rt_jsonExpected(s, i, "a colon")
	}
	i++
	goto value
}

// Room for one more node, i bytes into a text of n. When there is none, what
// is left of the text is taken to be as what was read, but for no more than
// four times the nodes there are: append's own steps, smaller, took a third
// of the time of a long array of numbers.
func rt_jsonGrow(nodes []rt_jsonNode, i, n int) []rt_jsonNode {
	if len(nodes) < cap(nodes) {
		return nodes
	}
	have := len(nodes)
	more := int(float64(have) * 1.05 * float64(n-i) / float64(i+1))
	return rt_slices.Grow(nodes, min(more, 3*have)+8)
}

func rt_jsonSpace(s string, i int) int {
	for i < len(s) && (s[i] == ' ' || s[i] == '\n' || s[i] == '\t' || s[i] == '\r') {
		i++
	}
	return i
}

// Where the string that starts at i ends, the place of its closing quote,
// and whether it has escapes, which are checked here.
func rt_jsonScan(s string, i int) (int, bool, error) {
	escaped := false
	for i < len(s) {
		c := s[i]
		switch {
		case c == '"':
			return i, escaped, nil
		case c < ' ':
			return 0, false, rt_jsonError(s, i, rt_strconv.QuoteRune(rune(c))+" in a string, which must be written as an escape")
		case c != '\\':
			i++
			continue
		}
		escaped = true
		if i+1 < len(s) && rt_strings.IndexByte(`"\/bfnrt`, s[i+1]) >= 0 {
			i += 2
			continue
		}
		r, n := rt_jsonUnicode(s[i:])
		switch {
		case n == 0:
			return 0, false, rt_jsonError(s, i, `an escape that is not one of \" \\ \/ \b \f \n \r \t and \u with four hexadecimal digits`)
		case r < 0:
			return 0, false, rt_jsonError(s, i, "half of a surrogate pair, which is not a character")
		}
		i += n
	}
	return 0, false, rt_jsonExpected(s, i, "the closing quote of a string")
}

// The character of a \u escape at the front of s, or of two that are a
// surrogate pair, and the bytes it takes: none if it is not an escape. Half
// of a pair is the character -1.
func rt_jsonUnicode(s string) (rune, int) {
	hex := func(s string) rune {
		if len(s) < 6 || s[:2] != `\u` {
			return -1
		}
		r := rune(0)
		for _, c := range []byte(s[2:6]) {
			switch {
			case c >= '0' && c <= '9':
				c -= '0'
			case c >= 'a' && c <= 'f':
				c -= 'a' - 10
			case c >= 'A' && c <= 'F':
				c -= 'A' - 10
			default:
				return -1
			}
			r = r<<4 | rune(c)
		}
		return r
	}
	r := hex(s)
	if r < 0 {
		return -1, 0
	}
	if !rt_utf16.IsSurrogate(r) {
		return r, 6
	}
	if pair := rt_utf16.DecodeRune(r, hex(s[6:])); pair != rt_utf8.RuneError {
		return pair, 12
	}
	return -1, 6
}

// Where the number that starts at i ends, or where it stops being one, and
// what was expected there.
func rt_jsonNumberEnd(s string, i int) (int, string) {
	digits := func() bool {
		from := i
		for i < len(s) && s[i] >= '0' && s[i] <= '9' {
			i++
		}
		return i > from
	}
	if s[i] == '-' {
		i++
	}
	if i < len(s) && s[i] == '0' {
		i++
		if i < len(s) && s[i] >= '0' && s[i] <= '9' {
			return i, "a number without zeros in front"
		}
	} else if !digits() {
		return i, "a digit"
	}
	if i < len(s) && s[i] == '.' {
		i++
		if !digits() {
			return i, "a digit"
		}
	}
	if i < len(s) && (s[i] == 'e' || s[i] == 'E') {
		i++
		if i < len(s) && (s[i] == '+' || s[i] == '-') {
			i++
		}
		if !digits() {
			return i, "a digit"
		}
	}
	return i, ""
}

func rt_jsonExpected(s string, i int, what string) error {
	found := "the end of the text"
	if i < len(s) {
		r, _ := rt_utf8.DecodeRuneInString(s[i:])
		found = rt_showChar(r)
	}
	return rt_jsonError(s, i, "expected "+what+", not "+found)
}

func rt_jsonError(s string, i int, msg string) error {
	line := rt_strings.Count(s[:i], "\n")
	column := rt_utf8.RuneCountInString(s[rt_strings.LastIndexByte(s[:i], '\n')+1 : i])
	return rt_errors.New("line " + rt_strconv.Itoa(line+1) + ", column " + rt_strconv.Itoa(column+1) + ": " + msg)
}

// --- reading a value ---

func (at rt_JsonAt) node() *rt_jsonNode { return &at.doc.nodes[at.i] }

func (n *rt_jsonNode) after(i int) int {
	if n.kind >= rt_jsonArray {
		return n.end
	}
	return i + 1
}

func rt_jsonKind(at rt_JsonAt) rt_Int { return rt_Int(at.node().kind) }

func rt_jsonPlace(at rt_JsonAt) rt_Int { return rt_Int(at.i) }

// A number's text, or a string's as it is written.
func rt_jsonText(at rt_JsonAt) string { n := at.node(); return at.doc.text[n.start:n.end] }

// A string: a part of the document, unless it has escapes.
func rt_jsonStringAt(at rt_JsonAt) string {
	s := rt_jsonText(at)
	if !at.node().escaped {
		return s
	}
	b := make([]byte, 0, len(s))
	for i := 0; i < len(s); {
		if s[i] != '\\' {
			b = append(b, s[i])
			i++
			continue
		}
		switch c := s[i+1]; c {
		case 'u':
			r, n := rt_jsonUnicode(s[i:])
			b = rt_utf8.AppendRune(b, r)
			i += n
			continue
		case 'b':
			b = append(b, '\b')
		case 'f':
			b = append(b, '\f')
		case 'n':
			b = append(b, '\n')
		case 'r':
			b = append(b, '\r')
		case 't':
			b = append(b, '\t')
		default:
			b = append(b, c)
		}
		i += 2
	}
	return rt_jsonOut(b)
}

// The first value inside an array, or the first key of an object, and the
// one after a value; at the end, the place is the array's or object's end.
func rt_jsonFirst(at rt_JsonAt) rt_JsonAt { return rt_JsonAt{at.doc, at.i + 1} }
func rt_jsonNext(at rt_JsonAt) rt_JsonAt  { return rt_JsonAt{at.doc, at.node().after(at.i)} }
func rt_jsonEnd(at rt_JsonAt) rt_Int      { return rt_Int(at.node().end) }

// The value of an object's key, the last one if it is there more than once,
// or -1.
func rt_jsonFind(key string, at rt_JsonAt) rt_Int {
	nodes, found := at.doc.nodes, -1
	for i, end := at.i+1, at.node().end; i < end; {
		k := &nodes[i]
		if !k.escaped && at.doc.text[k.start:k.end] == key || k.escaped && rt_jsonStringAt(rt_JsonAt{at.doc, i}) == key {
			found = i + 1
		}
		i = nodes[i+1].after(i + 1)
	}
	return rt_Int(found)
}

func rt_jsonGo(i rt_Int, at rt_JsonAt) rt_JsonAt { return rt_JsonAt{at.doc, int(i)} }

// Where a value is in its document, as jq writes it: .users[3].age.
func rt_jsonPath(placed rt_Int, at rt_JsonAt) string {
	place := int(placed)
	var sb rt_strings.Builder
	for i := 0; i < place; {
		n := rt_JsonAt{at.doc, i}
		if n.node().kind == rt_jsonArray {
			k := 0
			for i++; rt_jsonNext(rt_JsonAt{at.doc, i}).i <= place; k++ {
				i = rt_jsonNext(rt_JsonAt{at.doc, i}).i
			}
			if sb.Len() == 0 {
				sb.WriteByte('.')
			}
			sb.WriteString("[" + rt_strconv.Itoa(k) + "]")
			continue
		}
		for i += 2; rt_jsonNext(rt_JsonAt{at.doc, i}).i <= place; {
			i = rt_jsonNext(rt_JsonAt{at.doc, i}).i + 1
		}
		key := rt_jsonStringAt(rt_JsonAt{at.doc, i - 1})
		if rt_jsonIsName(key) {
			sb.WriteString("." + key)
			continue
		}
		if sb.Len() == 0 {
			sb.WriteByte('.')
		}
		sb.WriteString("[" + rt_jsonOut(rt_jsonPutString(key, nil)) + "]")
	}
	return sb.String()
}

func rt_jsonIsName(s string) bool {
	for i, c := range s {
		if !(c == '_' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || i > 0 && c >= '0' && c <= '9') {
			return false
		}
	}
	return s != ""
}

// How many elements an array has, and room for them.
func rt_jsonCount(at rt_JsonAt) rt_Int {
	n := 0
	for i, end := at.i+1, at.node().end; i < end; n++ {
		i = at.doc.nodes[i].after(i)
	}
	return rt_Int(n)
}

func rt_jsonRoom[T any](n rt_Int) []T { return make([]T, 0, n) }

// One more element, for the array being read, which nothing else sees yet.
func rt_jsonPush[T any](x T, v []T) []T { return append(v, x) }

// The array as a list, whose cells are made at once.
func rt_jsonList[T any](v []T) List[T] {
	cells := make([]struct {
		c Cons[T]
		t rt_thunk[List[T]]
	}, len(v))
	var l List[T]
	for i := len(v) - 1; i >= 0; i-- {
		cells[i].t.v, cells[i].t.state = l, 2
		cells[i].c = Cons[T]{v[i], &cells[i].t}
		l = &cells[i].c
	}
	return l
}

// --- numbers ---

// The digits of a number that is whole, however it is written (3, 3.0, 3e2),
// with a minus sign if it has one. One with an exponent of more than four
// digits is refused: 1e1000000000 is twelve bytes, and its digits a gigabyte.
func rt_jsonWhole(s string) (string, error) {
	if rt_strings.IndexAny(s, ".eE") < 0 {
		return s, nil
	}
	sign, digits, exp, err := rt_jsonParts(s)
	switch {
	case err == nil && exp >= 0 && exp <= 9999:
		return sign + digits + rt_strings.Repeat("0", int(exp)), nil
	case exp < 0:
		return "", rt_errors.New("expected a whole number, not " + rt_jsonShort(s))
	}
	return "", rt_errors.New(rt_jsonShort(s) + " is too large a number")
}

func rt_jsonNoFit(s, what string) error {
	return rt_errors.New(rt_jsonShort(s) + " does not fit in " + what)
}

// A number for an error, the front of it if it is long.
func rt_jsonShort(s string) string {
	if len(s) > 40 {
		return s[:40] + "..."
	}
	return s
}

// A number as a sign, digits without zeros at either end, and how many
// places they are moved by: 1.50 is 15 and -1. Two that are equal have the
// same parts, and zero, with a sign too, is 0 and 0.
func rt_jsonParts(s string) (sign, digits string, exp int64, err error) {
	if s[0] == '-' {
		sign, s = "-", s[1:]
	}
	if e := rt_strings.IndexAny(s, "eE"); e >= 0 {
		exp, err = rt_strconv.ParseInt(s[e+1:], 10, 64)
		exp = min(max(exp, -1<<40), 1<<40)
		s = s[:e]
	}
	whole, fraction, _ := rt_strings.Cut(s, ".")
	digits = rt_strings.TrimLeft(whole+fraction, "0")
	if digits == "" {
		return "", "0", 0, nil
	}
	n := len(digits)
	digits = rt_strings.TrimRight(digits, "0")
	return sign, digits, exp + int64(n-len(fraction)-len(digits)), err
}

func rt_jsonSameNumber(a, b string) bool {
	if a == b {
		return true
	}
	signA, digitsA, expA, errA := rt_jsonParts(a)
	signB, digitsB, expB, errB := rt_jsonParts(b)
	return errA == nil && errB == nil && signA == signB && digitsA == digitsB && expA == expB
}

// A number at a type of Go's integers, if it fits in it; what is the type,
// for the error.
func rt_jsonInteger[T rt_jsonIntegers](what, s string) (T, error) {
	digits, err := rt_jsonWhole(s)
	if err != nil {
		return 0, err
	}
	var zero T
	var n T
	var fits bool
	if zero-1 > 0 {
		u, err := rt_strconv.ParseUint(rt_strings.TrimPrefix(digits, "-"), 10, 64)
		n, fits = T(u), err == nil && uint64(T(u)) == u && (u == 0 || digits[0] != '-')
	} else {
		i, err := rt_strconv.ParseInt(digits, 10, 64)
		n, fits = T(i), err == nil && int64(T(i)) == i
	}
	if !fits {
		return 0, rt_jsonNoFit(s, what)
	}
	return n, nil
}

type rt_jsonIntegers interface {
	int | int8 | int16 | int32 | int64 | uint | uint8 | uint16 | uint32 | uint64
}

func rt_jsonBigInteger(s string) (*rt_big.Int, error) {
	digits, err := rt_jsonWhole(s)
	if err != nil {
		return nil, err
	}
	z, _ := new(rt_big.Int).SetString(digits, 10)
	return z, nil
}

func rt_jsonDouble(s string) (float64, error) {
	x, err := rt_strconv.ParseFloat(s, 64)
	if err != nil {
		return 0, rt_jsonNoFit(s, "a Double")
	}
	return x, nil
}

func rt_jsonFloat(s string) (float32, error) {
	x, err := rt_strconv.ParseFloat(s, 32)
	if err != nil {
		return 0, rt_jsonNoFit(s, "a Float")
	}
	return float32(x), nil
}

// --- writing ---

// Each adds to what is written so far, at its end. The slice it is given is
// not used again, so append may write on the same array.

var rt_jsonNew []byte

func rt_jsonOut(b []byte) string { return rt_unsafe.String(rt_unsafe.SliceData(b), len(b)) }

func rt_jsonPut(s string, b []byte) []byte { return append(b, s...) }

func rt_jsonPutInt(n rt_Int, b []byte) []byte { return rt_strconv.AppendInt(b, int64(n), 10) }

// A number as JavaScript and Go write it, the shortest that reads back as
// the same double (bits 64) or float (32), or null if it is not finite.
func rt_jsonPutDouble(bits rt_Int, x float64, b []byte) []byte {
	a := rt_math.Abs(x)
	if !(a <= rt_math.MaxFloat64) {
		return append(b, "null"...)
	}
	least, most := 1e-6, 1e21
	if bits == 32 {
		least, most = float64(float32(least)), float64(float32(most))
	}
	if a == 0 || a >= least && a < most {
		return rt_strconv.AppendFloat(b, x, 'f', -1, int(bits))
	}
	b = rt_strconv.AppendFloat(b, x, 'e', -1, int(bits))
	// 1e-07 is 1e-7
	if n := len(b); b[n-4] == 'e' && b[n-2] == '0' {
		b[n-2] = b[n-1]
		b = b[:n-1]
	}
	return b
}

// A string in quotes, with an escape only where JSON needs one, and U+FFFD
// for what is not UTF-8.
func rt_jsonPutString(s string, b []byte) []byte {
	const hex = "0123456789abcdef"
	b = append(b, '"')
	from := 0
	for i := 0; i < len(s); {
		c := s[i]
		if c >= ' ' && c != '"' && c != '\\' && c < rt_utf8.RuneSelf {
			i++
			continue
		}
		if c >= rt_utf8.RuneSelf {
			r, n := rt_utf8.DecodeRuneInString(s[i:])
			if r == rt_utf8.RuneError && n == 1 {
				b = rt_utf8.AppendRune(append(b, s[from:i]...), r)
				from = i + 1
			}
			i += n
			continue
		}
		b = append(b, s[from:i]...)
		switch c {
		case '"', '\\':
			b = append(b, '\\', c)
		case '\n':
			b = append(b, '\\', 'n')
		case '\r':
			b = append(b, '\\', 'r')
		case '\t':
			b = append(b, '\\', 't')
		default:
			b = append(b, '\\', 'u', '0', '0', hex[c>>4], hex[c&15])
		}
		i++
		from = i
	}
	return append(append(b, s[from:]...), '"')
}

// A text written here, with each element and member on a line of its own,
// two spaces further in than what it is in.
func rt_jsonIndent(s string) string {
	b := make([]byte, 0, len(s)*2)
	depth := 0
	line := func() {
		b = append(b, '\n')
		for range depth {
			b = append(b, "  "...)
		}
	}
	for i := 0; i < len(s); i++ {
		switch c := s[i]; c {
		case '"':
			end := i + 1
			for ; s[end] != '"'; end++ {
				if s[end] == '\\' {
					end++
				}
			}
			b = append(b, s[i:end+1]...)
			i = end
		case '{', '[':
			b = append(b, c)
			if s[i+1] == c+2 {
				i++
				b = append(b, s[i])
				continue
			}
			depth++
			line()
		case '}', ']':
			depth--
			line()
			b = append(b, c)
		case ',':
			b = append(b, c)
			line()
		case ':':
			b = append(b, ": "...)
		default:
			b = append(b, c)
		}
	}
	return rt_jsonOut(b)
}
