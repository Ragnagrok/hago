//go:build !hago_concurrent

// Thunks for a program that runs on one goroutine. See runtime.go.
package main

import (
	rt_os "os"
	rt_unsafe "unsafe"
)

// --- runtime ---

// This program runs on one goroutine: see rt_newLock in lib_mutable.go.
const rt_concurrent = false

// Thunks.
// A thunk is computed the first time it is forced and remembered. This
// program runs on one goroutine, so it needs no lock: sync.OnceValue cost seven
// allocations per thunk, this costs two. A thunk forced while it is being
// computed is a value defined in terms of itself.
type rt_thunk[T any] struct {
	f     func() T
	v     T
	state uint8 // 0 not computed, 1 computing, 2 computed, 3 not computed, from another (rt_tailFrom)
}

// Whether a list's tail is computed already and empty (primNilNow).
func rt_nilNow[T any](t *rt_thunk[List[T]]) bool { return t.state == 2 && t.v == nil }

// A Lazy a is a *rt_thunk[a]: one allocation, and the closure that computes
// it, which is dropped once it has run.
func (t *rt_thunk[T]) force() T {
	if t.state == 2 {
		return t.v
	}
	return t.compute()
}

func (t *rt_thunk[T]) compute() T {
	switch t.state {
	case 1:
		panic("a value is defined in terms of itself")
	case 3:
		rt_computeTail((*rt_tail)(rt_unsafe.Pointer(t)))
		return t.v
	}
	t.state = 1
	// a failure that try catches leaves the thunk as it was, to be computed
	// again (and fail again) if it is forced again
	defer t.unwind()
	t.v = t.f()
	t.f = nil
	t.state = 2
	return t.v
}

func (t *rt_thunk[T]) unwind() {
	if t.state == 1 {
		t.state = 0
	}
}

func rt_lazy[T any](f func() T) *rt_thunk[T] { return &rt_thunk[T]{f: f} }

// A suspension of a value already computed.
func rt_ready[T any](v T) *rt_thunk[T] { return &rt_thunk[T]{v: v, state: 2} }

// Computes a list suspended until another is computed (rt_tailFrom), which
// may be suspended until a third is, and so on: the maps a program leaves
// nested. They are a loop, not a recursion as deep as the nest: down to the
// first that is computed or waits for nothing, and back up, computing each
// from the one below. On the way down each is made to hold, where it held the
// one it waits for, the one that waits for it, so the loop needs no stack of
// its own.
func rt_computeTail(t *rt_tail) {
	var above *rt_tail // the one that waits for t
	// a failure leaves them all as they were, as unwind does
	defer func() {
		if t.state != 1 {
			return
		}
		t.state = 3
		for above != nil {
			next := *above.source()
			*above.source() = t
			above.state = 3
			t, above = above, next
		}
	}()
	t.state = 1
	s := *t.source()
	for s.state == 3 {
		*t.source() = above
		t, above = s, t
		t.state = 1
		s = *t.source()
	}
	v := s.force()
	for {
		v = t.step()(v)
		t.v, t.f, t.state = v, nil, 2
		if above == nil {
			return
		}
		s = t
		t, above = above, *above.source()
		*t.source() = s
	}
}

// What concurrent.go has for the threads that can be cancelled, of which
// this program has none.
func rt_shield() *rt_cancelled { return nil }

func rt_unshield(*rt_cancelled) {}

func rt_scoped[C any](background C) C { return background }

func rt_stopIfEnded(any) {}

func rt_stopUnder(any) {}

var rt_stdinFile = rt_os.Stdin
