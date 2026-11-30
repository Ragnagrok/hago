// Tracing, for Debug.Trace: a message on standard error when a value is
// computed, from pure code. A program gets this part of the runtime only if
// it uses it; see runtime.go.
package main

import (
	rt_fmt "fmt"
	rt_os "os"
)

// --- runtime ---

// The message, then the value: the value is a suspension so that what it
// computes, traces of its own among them, comes after.
func rt_trace[A any](msg string, x *rt_thunk[A]) A {
	rt_fmt.Fprintln(rt_os.Stderr, msg)
	return x.force()
}
