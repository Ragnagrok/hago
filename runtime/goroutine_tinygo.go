//go:build ignore

// What the runtime asks of the goroutine it is on, for a program that TinyGo
// compiles (HAGO_GO=tinygo). Go keeps a pointer in each goroutine, its
// profiler's labels, and says what is on its stack; TinyGo does neither, and
// says which goroutine it is, which Go does not. So here what Go keeps is in
// a table. Each part is put in place of one of runtime.go or concurrent.go,
// between its "for TinyGo" and "the same for both".
package main

import (
	rt_sync "sync"
	rt_unsafe "unsafe"
)

// --- started ---

//go:linkname rt_goroutine internal/task.Current
func rt_goroutine() rt_unsafe.Pointer

// main's, where what is at the top of the program is computed too.
var rt_mainGoroutine = rt_goroutine()

// Whether this goroutine is a thread, in a program that may have them.
var rt_isThread func() bool

func rt_startedByHago() bool {
	return rt_goroutine() == rt_mainGoroutine || rt_isThread != nil && rt_isThread()
}

// --- thread ---

// What is known of a goroutine: whether Hago started it, as a thread, and what
// it is under. One of which there is nothing to know is not here, so that what
// ended is not, nor is taken for another that has its place in memory.
type rt_known struct {
	thread bool
	scope  *rt_scope
}

var (
	rt_goroutines      = map[rt_unsafe.Pointer]rt_known{}
	rt_goroutinesMutex rt_sync.Mutex
)

func rt_know(change func(*rt_known)) {
	g := rt_goroutine()
	rt_goroutinesMutex.Lock()
	k := rt_goroutines[g]
	change(&k)
	if k == (rt_known{}) {
		delete(rt_goroutines, g)
	} else {
		rt_goroutines[g] = k
	}
	rt_goroutinesMutex.Unlock()
}

func rt_knownHere() rt_known {
	rt_goroutinesMutex.Lock()
	defer rt_goroutinesMutex.Unlock()
	return rt_goroutines[rt_goroutine()]
}

func init() { rt_isThread = func() bool { return rt_knownHere().thread } }

// What every thread starts from. A new goroutine is under nothing here, as a
// thread has to be.
func rt_runThread(body func()) {
	rt_know(func(k *rt_known) { *k = rt_known{thread: true} })
	defer func() {
		r := recover()
		rt_know(func(k *rt_known) { *k = rt_known{} })
		if r != nil && !rt_onlyThread(r) {
			rt_end(r)
		}
	}()
	body()
}

// --- nothing ---

// --- scope ---

// What this goroutine runs under, or nil.
func rt_current() *rt_scope {
	if !rt_cancels {
		return nil
	}
	return rt_knownHere().scope
}

// Puts this goroutine under s, or under nothing.
func (s *rt_scope) enter() { rt_know(func(k *rt_known) { k.scope = s }) }

// --- in thread ---

// It is asked of a goroutine that is under something, and one that Go code
// starts is under nothing here.
func rt_inThread() bool { return true }
