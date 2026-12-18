//go:build !hago_int64

package main

// Hago's Int, which the Go hago writes names in its first lines: Go's int, or
// int64 with HAGO_INT=64, for a compiler whose int has 32 bits. This file
// only lets go vet check the runtime alone, as check.sh does both ways.
type rt_Int = int
