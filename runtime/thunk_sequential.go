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

// --- for TinyGo: goroutine_tinygo.go, thunks ---

// Thunks.
// A thunk is computed the first time it is forced and remembered. This
// program runs on one goroutine, so it needs no lock. A thunk forced while it
// is being computed is a value defined in terms of itself.
//
// f is nil once it is computed, so v is all that is left, and before it is
// the function that computes it, and in the two low bits of its pointer, which
// are 0 in a function of Go, also one of 32 bits, how: with them the pointer is
// inside the same object, so the collector goes on seeing it. It is two
// words, then, and a list's cell with its tail four.
type rt_thunk[T any] struct {
	f rt_unsafe.Pointer
	v T
}

const (
	rt_thunkPlain     = 0 // by f()
	rt_thunkOwn       = 1 // by f given the thunk, which has what it uses after it (rt_own)
	rt_thunkTail      = 2 // by f given the thunk and another list, which v is until then (rt_tailFrom)
	rt_thunkComputing = 3
)

// Whether a list's tail is computed already and empty (primNilNow).
func rt_nilNow[T any](t *rt_thunk[List[T]]) bool { return t.f == nil && t.v == nil }

func (t *rt_thunk[T]) force() T {
	if t.f == nil {
		return t.v
	}
	return t.compute()
}

func (t *rt_thunk[T]) compute() T {
	f, how := t.code()
	switch how {
	case rt_thunkComputing:
		panic("a value is defined in terms of itself")
	case rt_thunkTail:
		rt_computeTail((*rt_tail)(rt_unsafe.Pointer(t)))
		return t.v
	}
	// a failure that try catches leaves the thunk as it was, to be computed
	// again (and fail again) if it is forced again
	defer t.unwind(t.f)
	t.f = rt_unsafe.Add(f, rt_thunkComputing)
	if how == rt_thunkOwn {
		t.v = (*(*func(*rt_thunk[T]) T)(rt_unsafe.Pointer(&f)))(t)
	} else {
		t.v = (*(*func() T)(rt_unsafe.Pointer(&f)))()
	}
	t.f = nil
	return t.v
}

// The function, as Go has it, and how it computes the thunk.
func (t *rt_thunk[T]) code() (rt_unsafe.Pointer, uintptr) {
	how := uintptr(t.f) & 3
	return rt_unsafe.Add(t.f, -int(how)), how
}

func (t *rt_thunk[T]) unwind(f rt_unsafe.Pointer) {
	if t.f != nil {
		t.f = f
	}
}

func rt_made[T any](v T) rt_thunk[T] { return rt_thunk[T]{v: v} }

func rt_later[T any](f func() T) rt_thunk[T] {
	return rt_thunk[T]{f: *(*rt_unsafe.Pointer)(rt_unsafe.Pointer(&f))}
}

func rt_own[T any](f func(*rt_thunk[T]) T) rt_thunk[T] {
	return rt_thunk[T]{f: rt_unsafe.Add(*(*rt_unsafe.Pointer)(rt_unsafe.Pointer(&f)), rt_thunkOwn)}
}

func rt_tailFrom[A, B any](on *rt_thunk[List[A]], f func(*rt_thunk[List[B]], List[A]) List[B]) rt_thunk[List[B]] {
	return rt_thunk[List[B]]{
		f: rt_unsafe.Add(*(*rt_unsafe.Pointer)(rt_unsafe.Pointer(&f)), rt_thunkTail),
		v: *(*List[B])(rt_unsafe.Pointer(&on)),
	}
}

// Whether it waits for another, and is not being computed.
func rt_waiting(t *rt_tail) bool { return uintptr(t.f)&3 == rt_thunkTail }

func rt_begin(t *rt_tail) { t.f = rt_unsafe.Add(t.f, rt_thunkComputing-rt_thunkTail) }

// After a failure: as it was, waiting, if it was being computed.
func rt_leave(t *rt_tail) bool {
	if uintptr(t.f)&3 != rt_thunkComputing {
		return false
	}
	t.f = rt_unsafe.Add(t.f, rt_thunkTail-rt_thunkComputing)
	return true
}

// The list made of the one it waited for.
func rt_step(t *rt_tail, v List[struct{}]) List[struct{}] {
	f, _ := t.code()
	return (*(*func(*rt_tail, List[struct{}]) List[struct{}])(rt_unsafe.Pointer(&f)))(t, v)
}

// --- the same for both ---

func rt_lazy[T any](f func() T) *rt_thunk[T] {
	t := rt_later(f)
	return &t
}

// A suspension of a value already computed.
func rt_ready[T any](v T) *rt_thunk[T] {
	t := rt_made(v)
	return &t
}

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
		if !rt_leave(t) {
			return
		}
		for above != nil {
			next := *above.source()
			*above.source() = t
			rt_leave(above)
			t, above = above, next
		}
	}()
	rt_begin(t)
	s := *t.source()
	for rt_waiting(s) {
		*t.source() = above
		t, above = s, t
		rt_begin(t)
		s = *t.source()
	}
	v := s.force()
	for {
		v = rt_step(t, v)
		*t = rt_made(v)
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
