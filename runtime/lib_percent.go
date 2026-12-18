// The text of an address, for Data.Encoding: apart from lib_codec.go, whose
// hashes would make a web page that has addresses a third larger.
package main

import (
	rt_errors "errors"
	rt_strconv "strconv"
	rt_strings "strings"
)

// --- runtime ---

// All but a letter, a digit, - . _ and ~ as %XX, a byte each (RFC 3986).
func rt_percentEncode(s string) string {
	plain := func(c byte) bool {
		return c|0x20 >= 'a' && c|0x20 <= 'z' || c >= '0' && c <= '9' || c == '-' || c == '.' || c == '_' || c == '~'
	}
	n := 0
	for i := range len(s) {
		if !plain(s[i]) {
			n++
		}
	}
	if n == 0 {
		return s
	}
	b := make([]byte, 0, len(s)+2*n)
	for i := range len(s) {
		if c := s[i]; plain(c) {
			b = append(b, c)
		} else {
			b = append(b, '%', "0123456789ABCDEF"[c>>4], "0123456789ABCDEF"[c&15])
		}
	}
	return string(b)
}

func rt_percentDecode(s string) (string, error) {
	i := rt_strings.IndexByte(s, '%')
	if i < 0 {
		return s, nil
	}
	b := append(make([]byte, 0, len(s)), s[:i]...)
	for ; i < len(s); i++ {
		if s[i] != '%' {
			b = append(b, s[i])
			continue
		}
		code := s[i:min(i+3, len(s))]
		x, err := rt_strconv.ParseUint(code[1:], 16, 8)
		if err != nil || len(code) != 3 {
			return "", rt_errors.New("not two digits in hexadecimal after the %: " + code)
		}
		b = append(b, byte(x))
		i += 2
	}
	return string(b), nil
}
