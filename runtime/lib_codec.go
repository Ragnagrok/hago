// Hashes and encodings, for Crypto.Hash and Data.Encoding. A program gets
// this part of the runtime only if it uses one of its functions; see
// runtime.go.
package main

import (
	rt_hmac "crypto/hmac"
	rt_sha1 "crypto/sha1"
	rt_sha256 "crypto/sha256"
	rt_sha512 "crypto/sha512"
	rt_base64 "encoding/base64"
	rt_hex "encoding/hex"
	rt_strings "strings"
)

// --- runtime ---

// The hash of a string's bytes, in hexadecimal.
func rt_sha1Hex(s string) string {
	h := rt_sha1.Sum([]byte(s))
	return rt_hex.EncodeToString(h[:])
}

func rt_sha256Hex(s string) string {
	h := rt_sha256.Sum256([]byte(s))
	return rt_hex.EncodeToString(h[:])
}

func rt_sha512Hex(s string) string {
	h := rt_sha512.Sum512([]byte(s))
	return rt_hex.EncodeToString(h[:])
}

// The hash of some bytes, in bytes.
func rt_sha1Bytes(b []byte) []byte {
	h := rt_sha1.Sum(b)
	return h[:]
}

func rt_sha256Bytes(b []byte) []byte {
	h := rt_sha256.Sum256(b)
	return h[:]
}

func rt_sha512Bytes(b []byte) []byte {
	h := rt_sha512.Sum512(b)
	return h[:]
}

// The HMAC of a message with a key.
func rt_hmacSha256Bytes(key, message []byte) []byte {
	h := rt_hmac.New(rt_sha256.New, key)
	h.Write(message)
	return h.Sum(nil)
}

func rt_hmacSha512Bytes(key, message []byte) []byte {
	h := rt_hmac.New(rt_sha512.New, key)
	h.Write(message)
	return h.Sum(nil)
}

func rt_hmacSha256Hex(key, message string) string {
	return rt_hex.EncodeToString(rt_hmacSha256Bytes([]byte(key), []byte(message)))
}

func rt_hmacSha512Hex(key, message string) string {
	return rt_hex.EncodeToString(rt_hmacSha512Bytes([]byte(key), []byte(message)))
}

func rt_sameHash(a, b string) bool { return rt_hmac.Equal([]byte(a), []byte(b)) }

func rt_base64Encode(s string) string { return rt_base64.StdEncoding.EncodeToString([]byte(s)) }

func rt_base64Decode(s string) (string, error) {
	b, err := rt_base64.StdEncoding.DecodeString(s)
	return string(b), err
}

func rt_hexEncode(s string) string { return rt_hex.EncodeToString([]byte(s)) }

func rt_hexDecode(s string) (string, error) {
	b, err := rt_hex.DecodeString(s)
	return string(b), err
}

func rt_base64EncodeBytes(b []byte) string { return rt_base64.StdEncoding.EncodeToString(b) }

func rt_base64DecodeBytes(s string) ([]byte, error) {
	b, err := rt_base64.StdEncoding.DecodeString(s)
	return b[:len(b):len(b)], err
}

func rt_hexEncodeBytes(b []byte) string { return rt_hex.EncodeToString(b) }

func rt_hexDecodeBytes(s string) ([]byte, error) { return rt_hex.DecodeString(s) }

// As the html package's EscapeString.
func rt_escapeHtml(s string) string { return rt_htmlEscaper.Replace(s) }

var rt_htmlEscaper = rt_strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;", `"`, "&#34;", "'", "&#39;")
