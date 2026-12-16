// Failures and cleanup, for Control.Exception. A failure is a panic: error,
// a division by zero, an index out of range. try stops one; finally and
// onException run their cleanup while one passes, as Go's defer does; and
// exitWith, a panic too (rt_exit), runs the cleanups and is let through by
// try, and so does what stops a thread that is cancelled (rt_cancelled). A program gets this part of the runtime only if it uses one of its
// functions; see runtime.go.
package main

import (
	rt_fmt "fmt"
)

// --- runtime ---

// The action, and why it failed if it did. An exit goes on, and so
// does the end of a cancelled thread: a loop around a try would go on for
// ever, failing each time it waits.
func rt_try[A any](m *rt_thunk[IO[A]]) (a A, err error) {
	defer func() {
		if r := recover(); r != nil {
			switch r.(type) {
			case rt_exit, rt_cancelled:
				panic(r)
			}
			err = rt_fmt.Errorf("%v", r)
		}
	}()
	return rt_run(m.force()), nil
}

// The value, and why computing it failed if it did: Test.QuickCheck's,
// for which a property that fails does not hold. An exit goes on.
func rt_tryValue[A any](x *rt_thunk[A]) (a A, err error) {
	defer func() {
		if r := recover(); r != nil {
			switch r.(type) {
			case rt_exit, rt_cancelled:
				panic(r)
			}
			err = rt_fmt.Errorf("%v", r)
		}
	}()
	return x.force(), nil
}

// The action, then the cleanup, whether the action ends, fails or exits.
// The cleanup is made when it runs, so that a failure making it is one of
// the cleanup's.
func rt_finally[A, B any](m *rt_thunk[IO[A]], cleanup *rt_thunk[IO[B]]) A {
	defer rt_cleanUp(cleanup, true)
	return rt_run(m.force())
}

// The action, and the cleanup only if it fails or exits.
func rt_onException[A, B any](m *rt_thunk[IO[A]], cleanup *rt_thunk[IO[B]]) A {
	defer rt_cleanUp(cleanup, false)
	return rt_run(m.force())
}

// Deferred: runs the cleanup if the action failed or exited, and after it
// lets the panic go on; if the action ended, runs it only when always.
// Nothing cancels a cleanup, so it can wait.
func rt_cleanUp[B any](cleanup *rt_thunk[IO[B]], always bool) {
	r := recover()
	if r == nil && !always {
		return
	}
	s := rt_shield()
	if r == nil && s == nil {
		rt_run(cleanup.force())
		return
	}
	defer func() {
		rt_unshield(s)
		if r != nil {
			panic(rt_worse(r, recover()))
		}
	}()
	rt_run(cleanup.force())
}

// What goes on when the cleanup of a panic r fails or exits itself (c, nil
// if it ends): a failure before an exit, either before the end of a thread
// that was cancelled, and if both failed, the first,
// which caused the second, with the second after it. A cleanup that writes to
// the client whose leaving it cleans up after adds nothing.
func rt_worse(r, c any) any {
	if c == nil {
		return r
	}
	if _, ok := r.(rt_cancelled); ok {
		return c
	}
	if _, ok := rt_leftOf(r); ok {
		if _, ok := rt_leftOf(c); ok {
			return r
		}
	}
	_, rExit := r.(rt_exit)
	_, cExit := c.(rt_exit)
	switch {
	case cExit:
		return r
	case rExit:
		return c
	}
	return rt_fmt.Sprintf("%v (and then, while cleaning up: %v)", r, c)
}

// A value computed when the action runs, so that try sees it fail.
func rt_evaluate[A any](x *rt_thunk[A]) A { return x.force() }
