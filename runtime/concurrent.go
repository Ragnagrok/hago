//go:build hago_concurrent

// The runtime of a program that may run on several goroutines: thunks that
// any of them can force, and what Control.Concurrent, its Channel and Async,
// and Control.Parallel are built on. The compiler copies it instead of
// thunk_sequential.go into a program that starts goroutines. See runtime.go.
package main

import (
	rt_context "context"
	rt_fmt "fmt"
	rt_os "os"
	rt_reflect "reflect"
	rt_runtime "runtime"
	rt_sync "sync"
	rt_atomic "sync/atomic"
	rt_syscall "syscall"
	rt_time "time"
	rt_unsafe "unsafe"
)

// What the compiler says of each program: whether it uses what cancels a
// thread (cancels, in CodeGen.hs), without which nothing looks for a
// context; and whether Go code may call its functions from goroutines of its
// own.
const (
	rt_cancels    = true
	rt_calledByGo = true
)

// --- runtime ---

// This program may run on several goroutines: see rt_newLock in
// lib_mutable.go.
const rt_concurrent = true

var _ = rt_reflect.Select
var _ = rt_syscall.EINVAL

// Thunks.
// A thunk is computed the first time it is forced and remembered. Several
// goroutines may force it at once: the first computes it holding the
// thunk's lock, the others wait for the value. Once computed, forcing it is
// one atomic load, which on amd64 is a plain one. A value defined in terms of
// itself waits for itself, and Go reports a deadlock.
type rt_thunk[T any] struct {
	f     func() T
	v     T
	state uint32 // 2 computed; not computed: 0 by f(), 3 from another list (rt_tailFrom), 4 by f given the thunk (rt_own); written under mu, read atomically
	mu    rt_sync.Mutex
}

// Whether a list's tail is computed already and empty (primNilNow).
func rt_nilNow[T any](t *rt_thunk[List[T]]) bool {
	return rt_atomic.LoadUint32(&t.state) == 2 && t.v == nil
}

func (t *rt_thunk[T]) force() T {
	if rt_atomic.LoadUint32(&t.state) == 2 {
		return t.v
	}
	return t.compute()
}

func (t *rt_thunk[T]) compute() T {
	if rt_atomic.LoadUint32(&t.state) == 3 {
		rt_computeTail((*rt_tail)(rt_unsafe.Pointer(t)))
		return t.v
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.state == 2 {
		return t.v
	}
	if t.state == 4 {
		t.v = (*(*func(*rt_thunk[T]) T)(rt_unsafe.Pointer(&t.f)))(t)
	} else {
		t.v = t.f()
	}
	t.f = nil
	rt_atomic.StoreUint32(&t.state, 2)
	return t.v
}

// Computes a list suspended until another is computed (rt_tailFrom), and the
// ones that one waits for, in a loop: see thunk_sequential.go. Each is locked
// from when the loop reaches it to when it is computed, as it would be in a
// recursion; what it holds in the meantime is only read with its lock.
func rt_computeTail(t *rt_tail) {
	var above *rt_tail // the one that waits for t
	t.mu.Lock()
	if t.state == 2 {
		t.mu.Unlock()
		return
	}
	// a failure leaves them all as they were
	defer func() {
		for t != nil {
			t.mu.Unlock()
			if above == nil {
				return
			}
			next := *above.source()
			*above.source() = t
			t, above = above, next
		}
	}()
	s := *t.source()
	for rt_waiting(s) {
		s.mu.Lock()
		if s.state == 2 {
			s.mu.Unlock()
			break
		}
		*t.source() = above
		t, above = s, t
		s = *t.source()
	}
	v := s.force()
	for {
		v = rt_step(t, v)
		t.v, t.f = v, nil
		rt_atomic.StoreUint32(&t.state, 2)
		t.mu.Unlock()
		s = t
		t = above
		if t == nil {
			return
		}
		above = *t.source()
		*t.source() = s
	}
}

func rt_waiting(t *rt_tail) bool { return rt_atomic.LoadUint32(&t.state) == 3 }

// The list made of the one it waited for.
func rt_step(t *rt_tail, v List[struct{}]) List[struct{}] {
	return (*(*func(*rt_tail, List[struct{}]) List[struct{}])(rt_unsafe.Pointer(&t.f)))(t, v)
}

func rt_made[T any](v T) rt_thunk[T] { return rt_thunk[T]{v: v, state: 2} }

func rt_later[T any](f func() T) rt_thunk[T] { return rt_thunk[T]{f: f} }

func rt_own[T any](f func(*rt_thunk[T]) T) rt_thunk[T] {
	return rt_thunk[T]{f: *(*func() T)(rt_unsafe.Pointer(&f)), state: 4}
}

func rt_tailFrom[A, B any](on *rt_thunk[List[A]], f func(*rt_thunk[List[B]], List[A]) List[B]) rt_thunk[List[B]] {
	return rt_thunk[List[B]]{f: *(*func() List[B])(rt_unsafe.Pointer(&f)), v: *(*List[B])(rt_unsafe.Pointer(&on)), state: 3}
}

func rt_lazy[T any](f func() T) *rt_thunk[T] { return &rt_thunk[T]{f: f} }

// A suspension of a value already computed.
func rt_ready[T any](v T) *rt_thunk[T] { return &rt_thunk[T]{v: v, state: 2} }

// When every goroutine is blocked, Go stops the program with "fatal error:
// all goroutines are asleep - deadlock!", followed by the trace of each one.
// Only GOTRACEBACK=none, read when the program starts, leaves the first line
// alone, so the program starts itself again with it set. Not in a browser,
// where Go has no Exec: these lines are left out when GOOS says so (Driver.hs).
// --- starting again ---
func init() {
	if rt_os.Getenv("GOTRACEBACK") != "" {
		return
	}
	exe, err := rt_os.Executable()
	if err != nil {
		return
	}
	// Exec only returns if it fails; the program then runs with the traces.
	rt_syscall.Exec(exe, rt_os.Args, append(rt_os.Environ(), "GOTRACEBACK=none"))
}

// --- started ---

// Threads. A failure in any of them ends the program, as in the main one.
func rt_forkIO(m IO[struct{}]) { go rt_runThread(func() { rt_run(m) }) }

// --- for TinyGo: goroutine_tinygo.go, thread ---

// What every thread starts from, by which rt_startedByHago knows it: under
// no context, where a new goroutine is under the one of who starts it.
func rt_runThread(body func()) {
	defer func() {
		if r := recover(); r != nil && !rt_onlyThread(r) {
			rt_end(r)
		}
	}()
	rt_shield()
	rt_inHago(true)
	body()
}

// --- the same for both ---

func rt_threadDelay(micros rt_Int) {
	s := rt_listen()
	if s == nil {
		rt_time.Sleep(rt_micros(micros))
		return
	}
	timer := rt_time.NewTimer(rt_micros(micros))
	select {
	case <-timer.C:
	case <-s.Done():
		s.stop()
		<-timer.C
	}
}

// So many microseconds, or as many as a Duration holds.
func rt_micros(n rt_Int) rt_time.Duration {
	return rt_time.Duration(min(n, (1<<63-1)/1000)) * rt_time.Microsecond
}

func rt_yield() {
	rt_listen()
	rt_runtime.Gosched()
}

// Cancellation.
//
// A thread may run under a context, Go's, whose end tells it to stop: an
// action of race or timeout does. What waits asks for it (rt_listen) and
// waits for its end too; then the thread stops, which is a panic that runs
// the cleanups and that try lets through, as it does exitWith's. It is
// stopped in turn where the context was made: rt_under, rt_together and
// rt_outcome.
//
// A thread finds its context in the goroutine itself: Go keeps a pointer in
// each, the labels its profiler puts on samples, which costs nothing to have
// and half a nanosecond to read. Go promises to keep the two functions
// below for the packages that use them so (go.dev/issue/67401). What is
// there is an rt_scope, which begins as a set of labels does, with a slice
// of them, empty: so a profile or a trace finds no label in it, and
// rt_current tells it from labels that Go code put there (pprof.Do, after
// which the thread has no context).
//
// Passing the context to each action as a parameter cost as little, but
// changed the type of every action in every program; a table by the
// goroutine's number costs 5 us a look, since only a trace says the number.

// --- for TinyGo: goroutine_tinygo.go, nothing ---

//go:linkname rt_getLabels runtime/pprof.runtime_getProfLabel
func rt_getLabels() rt_unsafe.Pointer

//go:linkname rt_setLabels runtime/pprof.runtime_setProfLabel
func rt_setLabels(rt_unsafe.Pointer)

// --- the same for both ---

type rt_scope struct {
	labels []byte // rt_noLabels, and first
	outer  *rt_scope
	ended  rt_atomic.Bool
	done   rt_atomic.Pointer[chan struct{}] // made when one asks for it

	mu    rt_sync.Mutex
	told  *rt_told // the first of what its end is told to
	place rt_told  // its own among outer's

	from     rt_context.Context // or nil
	deadline rt_time.Time       // or zero
	context  rt_context.Context // made when one asks for it
}

// What the end of a scope is told to: the scopes under it, an MVar some
// thread waits on, a context of Go's.
type rt_told struct {
	prev, next *rt_told
	in         bool
	who        rt_teller
}

type rt_teller interface{ tell() }

var rt_noLabels [1]byte

// One that ends when outer does, if it is not nil. It is a tree of our own
// because Go's contexts cost more than the threads they are for: a tree of
// a million calls of concurrently took 2.7 times what it does without
// cancelling, and 1.35 times with this.
func rt_newScope(outer *rt_scope) *rt_scope { return new(rt_scope).under(outer) }

func (s *rt_scope) under(outer *rt_scope) *rt_scope {
	s.labels, s.outer = rt_noLabels[:0], outer
	if outer != nil {
		s.place.who = s
		if !outer.add(&s.place) {
			s.end()
		}
	}
	return s
}

// Puts n among what the end is told to, unless it ended already.
func (s *rt_scope) add(n *rt_told) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.ended.Load() {
		return false
	}
	s.link(n)
	return true
}

func (s *rt_scope) link(n *rt_told) {
	n.next, n.in = s.told, true
	if n.next != nil {
		n.next.prev = n
	}
	s.told = n
}

// Takes it out, if it is still there.
func (s *rt_scope) drop(n *rt_told) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !n.in {
		return
	}
	if n.prev != nil {
		n.prev.next = n.next
	} else {
		s.told = n.next
	}
	if n.next != nil {
		n.next.prev = n.prev
	}
	n.prev, n.next, n.in = nil, nil, false
}

// Ends it: its threads are cancelled, or there are none any more.
func (s *rt_scope) end() {
	s.mu.Lock()
	if s.ended.Load() {
		s.mu.Unlock()
		return
	}
	s.ended.Store(true)
	if c := s.done.Load(); c != nil {
		close(*c)
	}
	n := s.told
	s.mu.Unlock()
	for n != nil {
		s.drop(n)
		n.who.tell()
		s.mu.Lock()
		n = s.told
		s.mu.Unlock()
	}
	if s.outer != nil {
		s.outer.drop(&s.place)
	}
}

func (s *rt_scope) tell() { s.end() }

// Closed when it ends.
func (s *rt_scope) Done() <-chan struct{} {
	if c := s.done.Load(); c != nil {
		return *c
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	c := s.done.Load()
	if c == nil {
		made := make(chan struct{})
		if s.ended.Load() {
			close(made)
		}
		c = &made
		s.done.Store(c)
	}
	return *c
}

// The same for Go code, with the values and the deadline of what it is under.
func (s *rt_scope) goContext() rt_context.Context {
	if s == nil {
		return rt_context.Background()
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.context != nil {
		return s.context
	}
	ctx := s.from
	if ctx == nil {
		ctx = s.outer.goContext()
	}
	var cancel rt_context.CancelFunc
	if s.deadline.IsZero() {
		ctx, cancel = rt_context.WithCancel(ctx)
	} else {
		ctx, cancel = rt_context.WithDeadline(ctx, s.deadline)
	}
	s.context = ctx
	if s.ended.Load() {
		cancel()
		return ctx
	}
	s.link(&rt_told{who: rt_cancelContext(cancel)})
	return ctx
}

type rt_cancelContext rt_context.CancelFunc

func (cancel rt_cancelContext) tell() { cancel() }

// --- for TinyGo: goroutine_tinygo.go, scope ---

// What this goroutine runs under, or nil.
func rt_current() *rt_scope {
	if !rt_cancels {
		return nil
	}
	p := rt_getLabels()
	if p == nil || *(*rt_unsafe.Pointer)(p) != rt_unsafe.Pointer(&rt_noLabels) {
		return nil
	}
	return (*rt_scope)(p)
}

// Puts this goroutine under s, or under nothing.
func (s *rt_scope) enter() { rt_setLabels(rt_unsafe.Pointer(s)) }

// --- the same for both ---

// For what is about to wait: what to wait for the end of too, or nil. If it
// ended already, the thread stops here.
func rt_listen() *rt_scope {
	if !rt_cancels {
		return nil
	}
	s := rt_current()
	if s != nil && s.ended.Load() {
		s.stop()
		return nil
	}
	return s
}

// The context ended: the thread stops.
//
// A goroutine that Go code starts is under the context of who started it,
// and may outlive it, as one in a pool does: it is no thread of Hago's, so
// nothing stops it, unless a context was made on it. It only leaves this one.
func (s *rt_scope) stop() {
	if !rt_inThread() {
		(*rt_scope)(nil).enter()
		return
	}
	panic(rt_cancelled{})
}

// --- for TinyGo: goroutine_tinygo.go, in thread ---

func rt_inThread() bool {
	if !rt_calledByGo {
		return true
	}
	thread := rt_inHago(true)
	if !thread {
		rt_inHago(false)
	}
	return thread
}

// --- the same for both ---

// What a context made here is under.
func rt_outer() *rt_scope {
	s := rt_current()
	if s != nil && !rt_inThread() {
		return nil
	}
	return s
}

// For a cleanup, which can wait whatever happened to its thread: under
// nothing until it leaves what rt_shield gave.
func rt_shield() *rt_scope {
	s := rt_current()
	if s != nil {
		(*rt_scope)(nil).enter()
	}
	return s
}

func rt_unshield(s *rt_scope) {
	if s != nil {
		s.enter()
	}
}

// For the parts of the runtime that call what Go stops through a context:
// the thread's, or background; and after they failed, what stops the thread
// if that was why.
func rt_scoped(background rt_context.Context) rt_context.Context {
	if s := rt_outer(); s != nil {
		return s.goContext()
	}
	return background
}

func rt_stopIfEnded(ctx rt_context.Context) {
	if ctx.Err() != nil {
		panic(rt_cancelled{})
	}
}

// Stops the thread if it is under ctx, which ended: for what any thread may
// call, and only concerns those that ctx cancels. The end of ctx may be still
// on its way to what the thread is under.
func rt_stopUnder(ctx rt_context.Context) {
	here := rt_current()
	for s := here; s != nil; s = s.outer {
		if s.from == ctx {
			<-here.Done()
			here.stop()
			return
		}
	}
}

// Runs the action here under s, and says whether the end of s stopped it. If
// what s is under ended too, the thread stops.
func rt_under[A any](s *rt_scope, m *rt_thunk[IO[A]]) (a A, stopped bool) {
	s.enter()
	was := rt_inHago(true)
	defer func() {
		s.end()
		s.outer.enter()
		rt_inHago(was)
		if r := recover(); r != nil {
			if _, ok := r.(rt_cancelled); !ok || s.outer != nil && s.outer.ended.Load() {
				panic(r)
			}
			stopped = true
		}
	}()
	return rt_run(m.force()), false
}

// System.Timeout: as Haskell's, no limit if it is negative, and at 0 the
// action does not start.
func rt_timeout[A any](micros rt_Int, m *rt_thunk[IO[A]]) (a A, err error) {
	if micros < 0 {
		return rt_run(m.force()), nil
	}
	if micros == 0 {
		return a, rt_context.DeadlineExceeded
	}
	s := rt_newScope(rt_outer())
	s.deadline = rt_time.Now().Add(rt_micros(micros))
	defer rt_time.AfterFunc(rt_micros(micros), s.end).Stop()
	a, stopped := rt_under(s, m)
	if stopped {
		err = rt_context.DeadlineExceeded
	}
	return a, err
}

// Control.Concurrent.Context: the action under a context from Go, and under
// what the thread is under already. An end of the first is a failure.
func rt_withContext[A any](ctx rt_context.Context, m *rt_thunk[IO[A]]) A {
	s := rt_newScope(rt_outer())
	s.from = ctx
	defer rt_context.AfterFunc(ctx, s.end)()
	if ctx.Err() != nil {
		s.end()
	}
	a, stopped := rt_under(s, m)
	if stopped {
		panic(rt_context.Cause(ctx).Error())
	}
	return a
}

func rt_currentContext() rt_context.Context {
	if !rt_cancels {
		// and then a program that only asks for it has nothing of what cancels
		return rt_context.Background()
	}
	return rt_outer().goContext()
}

// Control.Concurrent.Async. Starts a thread under a context of its own,
// which is under this thread's if it is a part of it, and gives what ends it.
func rt_start(part bool, m IO[struct{}]) *rt_scope {
	var outer *rt_scope
	if part {
		outer = rt_outer()
	}
	s := rt_newScope(outer)
	go rt_runThread(func() {
		defer s.end()
		s.enter()
		rt_run(m)
	})
	return s
}

func rt_cancel(s *rt_scope) { s.end() }

// What became of the action: its result, or why it failed, or that it was
// cancelled. An exit goes on.
func rt_outcome[A, R any](m *rt_thunk[IO[A]], failed func(rt_why) R, ended func(A) R) (outcome R) {
	defer func() {
		if r := recover(); r != nil {
			if e, ok := r.(rt_exit); ok {
				panic(e)
			}
			outcome = failed(rt_why{r})
		}
	}()
	return ended(rt_run(m.force()))
}

// Why a thread failed, for the one that waits for it to fail of the same.
type rt_why struct{ r any }

func rt_rethrow[A any](why rt_why) A {
	if l, ok := rt_leftOf(why.r); ok {
		panic(l)
	}
	panic(rt_fmt.Sprint(why.r))
}

// Both actions at the same time, and what pair makes of their results.
func rt_concurrently[A, B, C any](a IO[A], b IO[B], pair func(A, B) C) C {
	var x A
	var y B
	rt_together(false, 2, func(i int) {
		if i == 0 {
			x = rt_run(a)
		} else {
			y = rt_run(b)
		}
	})
	return pair(x, y)
}

func rt_race[A, B, C any](a IO[A], b IO[B], left func(A) C, right func(B) C) C {
	var x A
	var y B
	if rt_together(true, 2, func(i int) {
		if i == 0 {
			x = rt_run(a)
		} else {
			y = rt_run(b)
		}
	}) == 0 {
		return left(x)
	}
	return right(y)
}

func rt_mapConcurrently[A, B any](f func(A) IO[B], xs List[A]) List[B] {
	in := rt_vecFromList(xs)
	out := make([]B, len(in))
	rt_together(false, len(in), func(i int) { out[i] = rt_run(f(in[i])) })
	return rt_vecToList(out)
}

// Runs act(0), ..., act(n-1) at the same time, each a thread (the last is
// this one), and returns when all have ended. The first to fail, and in a
// race the first to end, settles it: the rest are cancelled, and what they
// do then is dropped, but for an exit, which is this thread's. Gives which
// one won the race; the failure that settled it is this thread's.
func rt_together(race bool, n int, act func(int)) int {
	if n == 0 {
		return -1
	}
	outer := rt_outer()
	defer rt_inHago(rt_inHago(true))
	g := &rt_group{race: race, act: act, winner: -1}
	g.s.under(outer)
	g.ended.L = &g.mu
	g.running.Store(int64(n - 1))
	for i := range n - 1 {
		go rt_runThread(func() {
			g.run(i)
			if g.running.Add(-1) == 0 {
				g.mu.Lock()
				g.ended.Signal()
				g.mu.Unlock()
			}
		})
	}
	g.run(n - 1)
	outer.enter()
	g.mu.Lock()
	for g.running.Load() > 0 {
		g.ended.Wait()
	}
	g.mu.Unlock()
	g.s.end()
	switch {
	case g.failure != nil:
		panic(g.failure)
	case g.stopped && g.winner < 0: // by the end of outer
		panic(rt_cancelled{})
	}
	return g.winner
}

// What those threads share.
type rt_group struct {
	race    bool
	act     func(int)
	s       rt_scope
	running rt_atomic.Int64 // on goroutines of their own
	mu      rt_sync.Mutex
	ended   rt_sync.Cond // not a WaitGroup, which is slow when many wait at once
	winner  int          // the one that settled it, or -1
	failure any          // and its failure, if it did not win
	stopped bool         // whether one was cancelled
}

func (g *rt_group) run(i int) {
	defer func() {
		r := recover()
		if r == nil && !g.race {
			return
		}
		g.mu.Lock()
		defer g.mu.Unlock()
		if _, ok := r.(rt_cancelled); ok {
			g.stopped = true
			return
		}
		if _, exit := r.(rt_exit); exit || g.winner < 0 {
			g.winner, g.failure = i, rt_placed(r)
			g.s.end()
		}
	}()
	g.s.enter()
	g.act(i)
}

// Standard input, for what reads it through rt_stdin, one at a time: a
// read cannot be stopped, so one under a context is made on a goroutine, and
// if the thread stops first, what it gives is for the next read.
type rt_stdinReader struct {
	reading chan rt_stdinRead
	rest    []byte
}

type rt_stdinRead struct {
	b   []byte
	err error
}

var rt_stdinFile = &rt_stdinReader{}

func (r *rt_stdinReader) Read(p []byte) (int, error) {
	if len(r.rest) > 0 {
		n := copy(p, r.rest)
		r.rest = r.rest[n:]
		return n, nil
	}
	s := rt_listen()
	if r.reading == nil {
		if s == nil {
			return rt_os.Stdin.Read(p)
		}
		c := make(chan rt_stdinRead, 1)
		r.reading = c
		size := len(p)
		go func() {
			b := make([]byte, size)
			n, err := rt_os.Stdin.Read(b)
			c <- rt_stdinRead{b[:n], err}
		}()
	}
	var got rt_stdinRead
	if s == nil {
		got = <-r.reading
	} else {
		select {
		case got = <-r.reading:
		case <-s.Done():
			s.stop()
			got = <-r.reading
		}
	}
	r.reading = nil
	n := copy(p, got.b)
	r.rest = got.b[n:]
	return n, got.err
}

func rt_numCapabilities() rt_Int { return rt_Int(rt_runtime.GOMAXPROCS(0)) }

// An MVar is a box that is empty or holds one value. Taking from an empty
// one, or putting into a full one, waits.
type rt_MVar[T any] struct {
	mu      rt_sync.Mutex
	filled  rt_line // who waits for a value: one is woken by each, or all if some of them only read it
	emptied rt_line // who waits to put one
	readers int
	full    bool
	v       T
}

// Who comes takes what there is before one that waited and has yet to wake up,
// which is fast, but one that puts back what it took and takes it again would
// leave the others with nothing. So who waited for a while is hungry, as in
// Go's Mutex, and then the others wait for it.
type rt_line struct {
	rt_sync.Cond
	hungry int
}

const rt_untilHungry = rt_time.Millisecond

func rt_newEmptyMVar[T any]() *rt_MVar[T] {
	m := &rt_MVar[T]{}
	m.filled.L, m.emptied.L = &m.mu, &m.mu
	return m
}

func rt_newMVar[T any](v T) *rt_MVar[T] {
	m := rt_newEmptyMVar[T]()
	m.full, m.v = true, v
	return m
}

// Waits until the box is full, or is not, and does that before any other can,
// holding its lock.
func (m *rt_MVar[T]) turn(full bool, l *rt_line, then func()) {
	var began rt_time.Time
	hungry := false
	defer func() {
		if hungry {
			l.hungry--
			// it only read, or was cancelled: what is there is for the others
			if l.hungry == 0 && m.full == full {
				l.Broadcast()
			}
		}
	}()
	for m.full != full || l.hungry > 0 && !hungry {
		if began.IsZero() {
			began = rt_time.Now()
		} else if !hungry && rt_time.Since(began) > rt_untilHungry {
			hungry = true
			l.hungry++
			continue
		}
		m.wait(l)
	}
	then()
}

// Waits until the box may have changed, holding its lock, or the end of its
// context, which wakes the box too. Who leaves for that was not the one to be
// woken by a change: if there was one, it stays.
func (m *rt_MVar[T]) wait(l *rt_line) {
	if !rt_cancels || rt_current() == nil {
		l.Wait()
		return
	}
	s := rt_listen()
	if s == nil {
		l.Wait()
		return
	}
	n := &rt_told{who: m}
	s.add(n)
	defer s.drop(n)
	// if it ended before it had the box, nothing would wake it
	if !s.ended.Load() {
		l.Wait()
	}
}

func (m *rt_MVar[T]) tell() {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.filled.Broadcast()
	m.emptied.Broadcast()
}

// Taking and reading stop a cancelled thread though there is a value, so
// that a loop of them ends; putting only does if it has to wait, so that a
// value taken can be put back.
func rt_takeMVar[T any](m *rt_MVar[T]) T {
	rt_listen()
	m.mu.Lock()
	defer m.mu.Unlock()
	// most that wait have it when they are woken
	if !m.full {
		m.wait(&m.filled)
	}
	if m.full && m.filled.hungry == 0 {
		return m.empty()
	}
	var v T
	m.turn(true, &m.filled, func() { v = m.empty() })
	return v
}

// Empties a full MVar, holding its lock.
func (m *rt_MVar[T]) empty() T {
	v := m.v
	var zero T
	m.v, m.full = zero, false
	if m.emptied.hungry > 0 {
		m.emptied.Broadcast()
	} else {
		m.emptied.Signal()
	}
	return v
}

// Fills an empty one, holding its lock.
func (m *rt_MVar[T]) fill(v T) {
	m.v, m.full = v, true
	if m.readers > 0 || m.filled.hungry > 0 {
		m.filled.Broadcast()
	} else {
		m.filled.Signal()
	}
}

func rt_putMVar[T any](m *rt_MVar[T], v T) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.full {
		m.wait(&m.emptied)
	}
	if !m.full && m.emptied.hungry == 0 {
		m.fill(v)
		return
	}
	m.turn(false, &m.emptied, func() { m.fill(v) })
}

func rt_readMVar[T any](m *rt_MVar[T]) T {
	rt_listen()
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.full {
		return m.v
	}
	m.readers++
	defer func() { m.readers-- }()
	m.wait(&m.filled)
	if m.full {
		return m.v
	}
	var v T
	m.turn(true, &m.filled, func() { v = m.v })
	return v
}

// Takes the value for the action, which puts another one when it ends. If
// it fails or is cancelled, the value goes back, for the other threads.
func rt_holdingMVar[T, A any](m *rt_MVar[T], f func(T) IO[A]) A {
	v := rt_takeMVar(m)
	ended := false
	defer func() {
		if !ended {
			rt_tryPutMVar(m, v)
		}
	}()
	a := rt_run(f(v))
	ended = true
	return a
}

var rt_emptyMVar = rt_fmt.Errorf("empty")

func rt_tryTakeMVar[T any](m *rt_MVar[T]) (T, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.full {
		var zero T
		return zero, rt_emptyMVar
	}
	return m.empty(), nil
}

func rt_tryReadMVar[T any](m *rt_MVar[T]) (T, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.full {
		var zero T
		return zero, rt_emptyMVar
	}
	return m.v, nil
}

func rt_tryPutMVar[T any](m *rt_MVar[T], v T) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.full {
		return false
	}
	m.fill(v)
	return true
}

// Channels are Go's: a buffer of a fixed size (none for 0, when a send waits
// for a receive), and closing one tells the receivers nothing more will come.
type rt_Channel[T any] chan T

func rt_newChannel[T any](size rt_Int) rt_Channel[T] {
	if size < 0 {
		panic("newChannel: a negative size")
	}
	return make(rt_Channel[T], size)
}

func rt_send[T any](c rt_Channel[T], v T) {
	defer rt_onClosed("send on a closed channel")
	if s := rt_listen(); s != nil {
		// first alone, which is faster when nobody has to wait
		select {
		case c <- v:
			return
		default:
		}
		select {
		case c <- v:
			return
		case <-s.Done():
			s.stop()
		}
	}
	c <- v
}

func rt_close[T any](c rt_Channel[T]) {
	defer rt_onClosed("close of a closed channel")
	close(c)
}

// Go's own message names a "closed channel" too, but as a runtime error.
func rt_onClosed(msg string) {
	if r := recover(); r != nil {
		if _, ok := r.(rt_cancelled); ok {
			panic(r)
		}
		panic(msg)
	}
}

var rt_closedChannel = rt_fmt.Errorf("closed")

func rt_receive[T any](c rt_Channel[T]) (T, error) {
	var v T
	var ok bool
	if rt_cancels && rt_current() != nil {
		v, ok = rt_receiveUnder(c)
	} else {
		v, ok = <-c
	}
	if !ok {
		return v, rt_closedChannel
	}
	return v, nil
}

func rt_receiveUnder[T any](c rt_Channel[T]) (v T, ok bool) {
	if s := rt_listen(); s != nil {
		select {
		case v, ok = <-c:
			return v, ok
		default:
		}
		select {
		case v, ok = <-c:
			return v, ok
		case <-s.Done():
			s.stop()
		}
	}
	v, ok = <-c
	return v, ok
}

// One case of a select: a channel to receive from or send to, or a timer,
// and what to do when it is the one that happens.
type rt_Case[A any] struct {
	c    rt_reflect.SelectCase
	then func(v rt_reflect.Value, ok bool) IO[A]
}

func rt_onReceive[B, A any](c rt_Channel[B], got func(B) IO[A], closed IO[A]) rt_Case[A] {
	return rt_Case[A]{
		rt_reflect.SelectCase{Dir: rt_reflect.SelectRecv, Chan: rt_reflect.ValueOf(c)},
		func(v rt_reflect.Value, ok bool) IO[A] {
			if !ok {
				return closed
			}
			return got(v.Interface().(B))
		},
	}
}

func rt_onSend[B, A any](c rt_Channel[B], v B, sent IO[A]) rt_Case[A] {
	return rt_Case[A]{
		rt_reflect.SelectCase{Dir: rt_reflect.SelectSend, Chan: rt_reflect.ValueOf(c), Send: rt_reflect.ValueOf(&v).Elem()},
		func(rt_reflect.Value, bool) IO[A] { return sent },
	}
}

func rt_after[A any](micros rt_Int, then IO[A]) rt_Case[A] {
	timer := rt_time.After(rt_micros(micros))
	return rt_Case[A]{
		rt_reflect.SelectCase{Dir: rt_reflect.SelectRecv, Chan: rt_reflect.ValueOf(timer)},
		func(rt_reflect.Value, bool) IO[A] { return then },
	}
}

// Waits until one of the cases can happen, makes it happen, and gives what
// to do next. If several can, one is chosen at random, as Go does. A send
// to a closed channel fails, as send does.
func rt_select[A any](cases List[rt_Case[A]]) IO[A] {
	var cs []rt_Case[A]
	for l := cases; l != nil; l = l.F1.force() {
		cs = append(cs, l.F0)
	}
	if len(cs) == 0 {
		panic("select with no cases")
	}
	sel := make([]rt_reflect.SelectCase, len(cs))
	for i, c := range cs {
		sel[i] = c.c
	}
	defer rt_onClosed("send on a closed channel")
	s := rt_listen()
	if s != nil {
		sel = append(sel, rt_reflect.SelectCase{Dir: rt_reflect.SelectRecv, Chan: rt_reflect.ValueOf(s.Done())})
	}
	i, v, ok := rt_reflect.Select(sel)
	if i == len(cs) {
		s.stop()
		i, v, ok = rt_reflect.Select(sel[:i])
	}
	return cs[i].then(v, ok)
}

// Control.Parallel: f applied to every element, on as many goroutines as
// there are processors. f is pure, so the result is the same as map's. A
// failure of f is parMap's, on the goroutine that called it, as map's
// would be: the first one, after which the workers take no more elements.
func rt_parMap[A, B any](f func(A) B, xs List[A]) List[B] {
	var in []A
	for l := xs; l != nil; l = l.F1.force() {
		in = append(in, l.F0)
	}
	out := make([]B, len(in))
	workers := min(rt_runtime.GOMAXPROCS(0), len(in))
	var next rt_atomic.Int64
	var failure rt_atomic.Pointer[any]
	var wg rt_sync.WaitGroup
	wg.Add(workers)
	for range workers {
		go func() {
			defer wg.Done()
			rt_shield()
			defer func() {
				if r := recover(); r != nil {
					failure.CompareAndSwap(nil, &r)
				}
			}()
			for failure.Load() == nil {
				i := int(next.Add(1) - 1)
				if i >= len(in) {
					return
				}
				out[i] = f(in[i])
			}
		}()
	}
	wg.Wait()
	if r := failure.Load(); r != nil {
		panic(*r)
	}
	var l List[B]
	for i := len(out) - 1; i >= 0; i-- {
		l = &Cons[B]{out[i], rt_ready(l)}
	}
	return l
}
