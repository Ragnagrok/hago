// The Go packages that this module's .hgo files use, for go mod tidy, which
// does not see the Go that hago generates. Nothing compiles this file. hago
// adds what is missing from it; to stop using a package, delete its line.

//go:build hago_packages

package main

import (
	_ "hago.test/shapes/glue"
)
