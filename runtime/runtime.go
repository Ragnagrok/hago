// Runtime support for programs compiled by hago. The compiler copies
// everything below the marker into each generated file; the header only
// exists so this file can be checked on its own with `go vet`.
package main

import (
	rt_bufio "bufio"
	rt_errors "errors"
	rt_fmt "fmt"
	rt_fs "io/fs"
	rt_iter "iter"
	rt_big "math/big"
	rt_random "math/rand/v2"
	rt_os "os"
	rt_filepath "path/filepath"
	rt_runtime "runtime"
	rt_debug "runtime/debug"
	rt_metrics "runtime/metrics"
	rt_slices "slices"
	rt_strconv "strconv"
	rt_strings "strings"
	rt_sync "sync"
	rt_atomic "sync/atomic"
	rt_syscall "syscall"
	rt_time "time"
	rt_unicode "unicode"
	rt_utf8 "unicode/utf8"
	rt_unsafe "unsafe"
)

// --- runtime ---

// Lists: the head is strict, the tail a memoised thunk.
// A list is a pointer to its first cell, and nil when it is empty.
type List[T any] = *Cons[T]
type Cons[T any] struct {
	F0 T
	F1 *rt_thunk[*Cons[T]] // not List: see Hago.Parts
}

// Every runtime import is used even if the program never prints.
var _ = rt_fmt.Sprint

// The tail of a cell known to be a list's last: a thunk computed already,
// empty, and never written again, which every such cell shares instead of
// having one of its own. A rt_thunk[List[T]] is laid out alike for every T,
// so one serves all.
var rt_nilTailThunk = rt_made[List[struct{}]](nil)

func rt_nilTail[T any]() *rt_thunk[List[T]] {
	return (*rt_thunk[List[T]])(rt_unsafe.Pointer(&rt_nilTailThunk))
}

// The list of some values, and then what end is, which is computed.
func rt_listOf[T any](vs []T, end *rt_thunk[List[T]]) List[T] {
	var l List[T]
	for i := len(vs) - 1; i >= 0; i-- {
		cell := &struct {
			c Cons[T]
			t rt_thunk[List[T]]
		}{c: Cons[T]{F0: vs[i]}}
		if l == nil {
			cell.c.F1 = end
		} else {
			cell.t = rt_made(l)
			cell.c.F1 = &cell.t
		}
		l = &cell.c
	}
	return l
}

// The tail f makes of another list, which is computed first: f(on.force())
// suspended, as each cell of map f xs has. on is kept where the list will be,
// so the closure holds only what else f uses, and none is allocated when that
// is nothing, or is after the thunk, which f is given (see rt_own below); and lists that wait for one another are computed in a loop
// (rt_computeTail), however many they are.
func rt_lazyFrom[A, B any](on *rt_thunk[List[A]], f func(*rt_thunk[List[B]], List[A]) List[B]) *rt_thunk[List[B]] {
	t := rt_tailFrom(on, f)
	return &t
}

// A list suspended, whatever its type; and, of one that rt_tailFrom made
// and is not computed yet, where it keeps the one it waits for.
type rt_tail = rt_thunk[List[struct{}]]

func (t *rt_thunk[T]) source() **rt_tail { return (**rt_tail)(rt_unsafe.Pointer(&t.v)) }

// A suspension and what its code uses, in one object: the compiler makes a
// struct of the thunk and the values, with rt_own or rt_tailFrom, whose f is
// given the thunk and finds the values after it. A closure would be another
// object, beside the thunk. f empties the values that are pointers when it
// is done, as the thunk drops its closure.

// Thunks are in thunk_sequential.go or thunk_concurrent.go: the compiler
// copies the concurrent ones only into programs that start goroutines.

var _ = rt_sync.OnceValue[int]
var _ = rt_big.NewInt
var _ = rt_filepath.Base
var _ = rt_time.Now

func rt_error[T any](msg string) T { panic(msg) }

// error, where the program's source has it: a full path, line and column.
func rt_errorAt[T any](msg string, at string) T { panic(rt_failure{msg, at}) }

// The garbage collector runs when the heap has grown by 200% of what was
// left alive, not Go's 100%: a functional program allocates much and
// briefly, and Go's collector, which is not generational, marks everything
// alive on each cycle, so a cycle costs what is alive and the cycles are
// fewer. The heap reaches three times what is alive, as GHC's does by
// default, and never less than rt_heapFloor: with little alive, Go's own
// least goal (8 MB at 200%) made a cycle every few megabytes, each waking
// a worker on every processor, which cost more than the marking (a program
// whose live heap was under a megabyte ran in half the time at a 32 MB
// goal). After each cycle the percentage is set again for the heap left
// alive. GOGC still decides, if it is set.
//
// HAGO_HEAP_MIN sets the floor, in megabytes: less for a program that
// should take little memory, at the price of more cycles; 0 or 8 leave
// Go's own.
var rt_heapFloor uint64 = 32 << 20

// the percentage set last: only the finalizer's goroutine reads and sets it
var rt_gcPercent = 200

func rt_startGC() {
	if rt_os.Getenv("GOGC") != "" {
		return
	}
	if v := rt_os.Getenv("HAGO_HEAP_MIN"); v != "" {
		mb, err := rt_strconv.Atoi(v)
		if err != nil || mb < 0 {
			rt_fmt.Fprintln(rt_os.Stderr, "HAGO_HEAP_MIN must be a number of megabytes, not "+rt_strconv.Quote(v))
			rt_os.Exit(1)
		}
		rt_heapFloor = uint64(mb) << 20
	}
	rt_debug.SetGCPercent(200)
	// below Go's least goal at 200%, there is nothing to raise
	if rt_heapFloor > 8<<20 {
		rt_watchGC()
	}
}

// A finalizer runs after each cycle that finds its object dead.
type rt_gcSentinel struct{ _ *int }

func rt_watchGC() {
	rt_runtime.SetFinalizer(&rt_gcSentinel{}, func(*rt_gcSentinel) {
		rt_tuneGC()
		rt_watchGC()
	})
}

// Go's goal is what was left alive and the percentage of that and of the
// stacks and globals it scans, live + (live + stacks + globals) * p / 100,
// and never less than 4 MB * p / 100: so p is at most what makes that
// least goal the floor (800 for 32 MB).
func rt_tuneGC() {
	sample := []rt_metrics.Sample{{Name: "/gc/heap/live:bytes"}, {Name: "/gc/scan/stack:bytes"}, {Name: "/gc/scan/globals:bytes"}}
	rt_metrics.Read(sample)
	live := sample[0].Value.Uint64()
	scanned := live + sample[1].Value.Uint64() + sample[2].Value.Uint64()
	percent := 200
	if scanned > 0 && live+2*scanned < rt_heapFloor {
		percent = min(int((rt_heapFloor-live)*100/scanned), int(rt_heapFloor/(4<<20)*100))
	}
	if percent != rt_gcPercent {
		rt_gcPercent = percent
		rt_debug.SetGCPercent(percent)
	}
}

// A top-level value that may need itself (see lazyValues in CodeGen.hs): it
// is computed when first read, and every one is read at the end of init, so
// on one goroutine whatever the program, and before any other reads it.
type rt_cell[T any] struct {
	f     func() T
	v     T
	state uint8 // 0 not computed, 1 computing, 2 computed
}

func (c *rt_cell[T]) force() T {
	if c.state == 2 {
		return c.v
	}
	return c.compute()
}

func (c *rt_cell[T]) compute() T {
	if c.state == 1 {
		panic("a value is defined in terms of itself")
	}
	c.state = 1
	c.v = c.f()
	c.f = nil
	c.state = 2
	return c.v
}

// A program that fails (error, a division by zero) says why on standard
// error and exits with status 1, without Go's trace of the goroutines. One
// that calls exitWith exits with its status, once the cleanups of finally
// and bracket have run.
func rt_failed() {
	if r := recover(); r != nil {
		rt_end(r)
	}
}

func rt_end(r any) {
	if e, ok := r.(rt_exit); ok {
		rt_os.Exit(e.status)
	}
	rt_report("", r)
	rt_os.Exit(1)
}

// Says a failure on standard error, and where it happened; what it was doing
// goes before the reason.
func rt_report(doing string, r any) {
	at := ""
	if f, ok := r.(rt_failure); ok {
		r, at = f.value, f.at
	} else {
		at = rt_failedAt()
	}
	text := "error: " + doing + rt_fmt.Sprintln(r)
	if at != "" {
		text += "  at " + rt_relative(at) + "\n"
	}
	rt_os.Stderr.WriteString(text)
}

// A place file:line or file:line:column, with the file relative to the
// working directory when it is in it.
func rt_relative(at string) string {
	file, rest := at, ""
	for i := 0; i < 2; i++ {
		if j := rt_strings.LastIndexByte(file, ':'); j > 0 && rt_strings.Trim(file[j+1:], "0123456789") == "" {
			file, rest = file[:j], file[j:]+rest
		}
	}
	if cwd, err := rt_os.Getwd(); err == nil {
		if rel, err := rt_filepath.Rel(cwd, file); err == nil && !rt_strings.HasPrefix(rel, "..") {
			file = rel
		}
	}
	return file + rest
}

// A failure that knows where it happened, because it went on from where it
// was stopped first (rt_calledBack), and the frames of that place are gone.
type rt_failure struct {
	value any
	at    string
}

func (f rt_failure) String() string { return rt_fmt.Sprint(f.value) }

// Deferred in a Hago function that Go calls: a failure or an exit in it goes
// on, through the Go code in between, to the Hago code that called Go, as a
// failure inside that code would, so that its cleanups run and its try can
// stop it, when that code is below on this goroutine: one Hago started
// (main's, or a thread's). On a goroutine Go started (a time.AfterFunc's),
// there is none, and the program ends, as with a thread.
func rt_calledBack() {
	r := recover()
	if r == nil {
		return
	}
	if _, ok := r.(rt_cancelled); !ok && !rt_startedByHago() {
		if rt_onlyThread(r) {
			return
		}
		rt_end(r)
	}
	panic(rt_placed(r))
}

// What a function exported to Go runs (foreign export go). A failure in it is
// a panic, as one of Go's own library's is, with an error that says it and
// where it was; exitWith ends the program, as os.Exit does.
func rt_exported[T any](body func() T) T {
	defer rt_inHago(rt_inHago(true))
	defer func() {
		switch r := rt_placed(recover()).(type) {
		case nil:
		case rt_exit:
			rt_end(r)
		case rt_failure:
			at := ""
			if r.at != "" {
				at = " (at " + r.at + ")"
			}
			if err, ok := r.value.(error); ok {
				panic(rt_fmt.Errorf("%w%s", err, at))
			}
			panic(rt_errors.New(rt_fmt.Sprint(r.value) + at))
		default:
			panic(rt_errors.New(rt_fmt.Sprint(r)))
		}
	}()
	return body()
}

// The failure of writing to who went away, as a server's client does when it
// likes. It is one as any other, which try stops, but on a thread where nothing
// does, it ends the thread and not the program: or whoever is connected could
// end a server.
type rt_left struct {
	who any
	why string
}

func (l rt_left) String() string { return l.why }

func rt_leftOf(r any) (rt_left, bool) {
	if f, ok := r.(rt_failure); ok {
		r = f.value
	}
	l, ok := r.(rt_left)
	return l, ok
}

// Whether what was stopped ends only the thread, which is then said.
func rt_onlyThread(r any) bool {
	_, ok := rt_leftOf(r)
	if ok {
		rt_report("a thread ended, and the program goes on: ", r)
	}
	return ok
}

// What was stopped, with the place it happened if it is a failure that does
// not know it, to go on from somewhere else.
func rt_placed(r any) any {
	switch r.(type) {
	case nil, rt_exit, rt_cancelled, rt_failure:
		return r
	}
	return rt_failure{r, rt_failedAt()}
}

// --- for TinyGo: goroutine_tinygo.go, started ---

// Whether this goroutine is main's or a thread's: what it started from. One
// of net/http's is a thread while it answers a request (lib_http_server.go).
func rt_startedByHago() bool { return rt_startsThread.running() }

var rt_startsThread = rt_functions{names: []string{"main", "init", "rt_runThread", "rt_httpHandle", "rt_exported"}}

// Marks this goroutine as one that runs Hago, or as one that does not, and says what it
// was. Unlike the labels, the one that it starts does not have it. What Go keeps of a goroutine
// alone, with no name for it, is whether an address that is not there is a panic, and it is asked at each
// wait, where to look for a function in the stack was a twentieth of a server's time.
func rt_inHago(is bool) (was bool) { return rt_debug.SetPanicOnFault(is) }

// Some functions of the package this is in, and the places in them where one that is
// running was seen to be. A name for each place of a stack takes long, and the places are
// few, and always the same.
type rt_functions struct {
	names []string
	seen  rt_atomic.Pointer[map[uintptr]bool]
}

// Whether one of them is running below on this goroutine. Not a closure
// made in one, as main.main.func1, which Go may call from another.
func (fs *rt_functions) running() bool {
	var few [128]uintptr
	pcs := few[:]
	n := rt_runtime.Callers(0, pcs)
	for n == len(pcs) && len(pcs) < 1<<20 {
		pcs = make([]uintptr, 2*len(pcs))
		n = rt_runtime.Callers(0, pcs)
	}
	seen := fs.seen.Load()
	if seen != nil {
		// what a goroutine starts from is the last
		for i := n - 1; i >= 0; i-- {
			if (*seen)[pcs[i]] {
				return true
			}
		}
	}
	here, _ := rt_runtime.CallersFrames(pcs[1:2]).Next()
	pkg, _, _ := rt_strings.Cut(here.Function, "(*")
	for i := n - 1; i >= 0; i-- {
		frames := rt_runtime.CallersFrames(pcs[i : i+1])
		for more := true; more; {
			var f rt_runtime.Frame
			f, more = frames.Next()
			// generic, or one of several init
			name := rt_strings.TrimRight(rt_strings.TrimSuffix(f.Function, "[...]"), ".0123456789")
			at := pkg
			// a program built in parts has main and init in a package apart
			// from this one (see Hago.Parts)
			if rt_strings.HasSuffix(pkg, "/hago-parts/rt.") && rt_strings.HasPrefix(name, "main.") {
				at = "main."
			}
			if name, ok := rt_strings.CutPrefix(name, at); !ok || !rt_slices.Contains(fs.names, name) {
				continue
			}
			for {
				now := map[uintptr]bool{pcs[i]: true}
				if seen != nil {
					for pc := range *seen {
						now[pc] = true
					}
				}
				if fs.seen.CompareAndSwap(seen, &now) {
					return true
				}
				seen = fs.seen.Load()
			}
		}
	}
	return false
}

// --- the same for both ---

// Where in the program's own source the failure happened: the innermost
// frame of the panic that is in a .hgo file, which the line directives of
// the Go make the definition it is in (the Prelude and the library are
// under <hago>/, and do not count), relative to the working directory.
func rt_failedAt() string {
	pcs := make([]uintptr, 128)
	frames := rt_runtime.CallersFrames(pcs[:rt_runtime.Callers(3, pcs)])
	for {
		f, more := frames.Next()
		if rt_strings.HasSuffix(f.File, ".hgo") && !rt_strings.Contains(f.File, "<hago>/") {
			return f.File + ":" + rt_strconv.Itoa(f.Line)
		}
		if !more {
			return ""
		}
	}
}

// exitWith is a panic that only rt_failed stops, so that what finally and
// bracket clean up is cleaned up on the way out, and that try lets through.
type rt_exit struct{ status int }

// What stops a thread whose context ended (concurrent.go): as exitWith's, it
// runs the cleanups, and try lets it through.
type rt_cancelled struct{}

func (rt_cancelled) String() string { return "the thread was cancelled" }

// exitWith, at any type: it never returns.
func rt_exitAny[T any](status rt_Int) T { panic(rt_exit{int(status)}) }

func rt_lookupEnv(name string) (string, error) {
	if v, ok := rt_os.LookupEnv(name); ok {
		return v, nil
	}
	return "", rt_errors.New(name + " is not set")
}

// IO is trampolined: running an action yields either its result or the
// next action to run, and rt_run loops over them. A do block that ends in
// another action, a bind, and *> therefore run in constant stack, so
// recursive IO loops and mapM_ over long lists do not grow the Go stack.
type IO[A any] func() IOStep[A]
type IOStep[A any] struct {
	done bool
	val  A
	next IO[A]
}

func rt_run[A any](m IO[A]) A {
	for {
		s := m()
		if s.done {
			return s.val
		}
		m = s.next
	}
}
func rt_done[A any](v A) IOStep[A]     { return IOStep[A]{done: true, val: v} }
func rt_next[A any](m IO[A]) IOStep[A] { return IOStep[A]{next: m} }
func rt_pure[A any](v A) IO[A]         { return func() IOStep[A] { return IOStep[A]{done: true, val: v} } }
func rt_bind[A, B any](m IO[A], k func(A) IO[B]) IO[B] {
	return func() IOStep[B] { return IOStep[B]{next: k(rt_run(m))} }
}
func rt_then[A, B any](m IO[A], n *rt_thunk[IO[B]]) IO[B] {
	return func() IOStep[B] { rt_run(m); return IOStep[B]{next: n.force()} }
}

// Standard input is read through one buffer, which goroutines take turns at.
var rt_stdin = rt_newStdin()
var rt_stdinMu rt_sync.Mutex

// Under hago repl without a terminal (HAGO_REPL_INPUT is set), the lines
// typed at the prompt come after what the program reads, on the same input:
// it is read a byte at a time, so that nothing the program does not ask for
// is taken from the REPL, and each line read is written out after "stdin> ",
// so that the transcript shows it.
func rt_newStdin() *rt_bufio.Reader {
	if rt_os.Getenv("HAGO_REPL_INPUT") == "" {
		return rt_bufio.NewReader(rt_stdinFile)
	}
	return rt_bufio.NewReaderSize(&rt_replInput{}, 16)
}

type rt_replInput struct{ line []byte }

func (r *rt_replInput) Read(p []byte) (int, error) {
	if len(p) == 0 {
		return 0, nil
	}
	n, err := rt_stdinFile.Read(p[:1])
	switch {
	case n == 1 && p[0] == '\n':
		rt_fmt.Print("stdin> " + string(r.line) + "\n")
		r.line = r.line[:0]
	case n == 1:
		r.line = append(r.line, p[0])
	case err != nil && len(r.line) > 0:
		rt_fmt.Print("stdin> " + string(r.line) + "\n")
		r.line = r.line[:0]
	}
	return n, err
}

var rt_getLine IO[string] = func() IOStep[string] {
	rt_stdinMu.Lock()
	defer rt_stdinMu.Unlock()
	s, _ := rt_stdin.ReadString('\n')
	return rt_done(rt_strings.TrimRight(s, "\r\n"))
}

// The place of r's general category in Data.Char's GeneralCategory, from
// Go's tables; NotAssigned's when none has it.
var rt_categories = []*rt_unicode.RangeTable{
	rt_unicode.Lu, rt_unicode.Ll, rt_unicode.Lt, rt_unicode.Lm, rt_unicode.Lo,
	rt_unicode.Mn, rt_unicode.Mc, rt_unicode.Me,
	rt_unicode.Nd, rt_unicode.Nl, rt_unicode.No,
	rt_unicode.Pc, rt_unicode.Pd, rt_unicode.Ps, rt_unicode.Pe, rt_unicode.Pi, rt_unicode.Pf, rt_unicode.Po,
	rt_unicode.Sm, rt_unicode.Sc, rt_unicode.Sk, rt_unicode.So,
	rt_unicode.Zs, rt_unicode.Zl, rt_unicode.Zp,
	rt_unicode.Cc, rt_unicode.Cf, rt_unicode.Cs, rt_unicode.Co,
}

func rt_generalCategory(r rune) rt_Int {
	for i, t := range rt_categories {
		if rt_unicode.Is(t, r) {
			return rt_Int(i)
		}
	}
	return rt_Int(len(rt_categories))
}

// Unicode's separators (Z): spaces, and line and paragraph separators.
func rt_isSeparator(r rune) bool { return rt_unicode.In(r, rt_unicode.Z) }

// The next character of standard input, or -1 at its end.
func rt_getChar() rt_Int {
	rt_stdinMu.Lock()
	defer rt_stdinMu.Unlock()
	r, _, err := rt_stdin.ReadRune()
	if err != nil {
		return -1
	}
	return rt_Int(r)
}

// Files, standard input and the command line, called through foreign
// imports in the Prelude and System.Environment.
func rt_getContents() string {
	var sb rt_strings.Builder
	rt_stdinMu.Lock()
	defer rt_stdinMu.Unlock()
	rt_stdin.WriteTo(&sb)
	return sb.String()
}
func rt_readFile(path string) (string, error) {
	b, err := rt_os.ReadFile(path)
	return string(b), err
}
func rt_writeFile(path string, s string) error {
	return rt_os.WriteFile(path, []byte(s), 0o644)
}
func rt_appendFile(path string, s string) error {
	f, err := rt_os.OpenFile(path, rt_os.O_APPEND|rt_os.O_CREATE|rt_os.O_WRONLY, 0o644)
	if err != nil {
		return err
	}
	defer f.Close()
	_, err = f.WriteString(s)
	return err
}

// Characters and strings as Haskell writes them: '\n', '\SOH', "\SO\&H".
// A character that can be printed stays as it is, ñ and λ too, where GHC
// writes a code ("\241"); one that cannot is its code, and \& keeps it
// apart from a digit after it.
var rt_asciiNames = [...]string{"NUL", "SOH", "STX", "ETX", "EOT", "ENQ", "ACK", "a", "b", "t", "n", "v", "f", "r", "SO", "SI",
	"DLE", "DC1", "DC2", "DC3", "DC4", "NAK", "SYN", "ETB", "CAN", "EM", "SUB", "ESC", "FS", "GS", "RS", "US"}

func rt_showLit(sb *rt_strings.Builder, r rune, quote rune, next rune) {
	switch {
	case r == quote || r == '\\':
		sb.WriteByte('\\')
		sb.WriteRune(r)
	case r < ' ':
		sb.WriteByte('\\')
		sb.WriteString(rt_asciiNames[r])
		if r == '\x0e' && next == 'H' {
			sb.WriteString("\\&")
		}
	case r == 0x7f:
		sb.WriteString("\\DEL")
	case rt_unicode.IsPrint(r) || r == ' ':
		sb.WriteRune(r)
	default:
		sb.WriteByte('\\')
		sb.WriteString(rt_strconv.Itoa(int(r)))
		if next >= '0' && next <= '9' {
			sb.WriteString("\\&")
		}
	}
}

func rt_showChar(r rune) string {
	var sb rt_strings.Builder
	sb.WriteByte('\'')
	rt_showLit(&sb, r, '\'', -1)
	sb.WriteByte('\'')
	return sb.String()
}

func rt_showString(s string) string {
	var sb rt_strings.Builder
	sb.WriteByte('"')
	for i, r := range s {
		next := rune(-1)
		if i+rt_utf8.RuneLen(r) < len(s) {
			next, _ = rt_utf8.DecodeRuneInString(s[i+rt_utf8.RuneLen(r):])
		}
		rt_showLit(&sb, r, '"', next)
	}
	sb.WriteByte('"')
	return sb.String()
}

// A character or string literal as Haskell writes one, quotes included:
// every escape of the Report (\n, \^A, \SOH, \65, \o101, \x41, \&) and
// gaps in strings. What Read gives back.
func rt_readLiteral(t string) (string, error) {
	if len(t) < 2 || t[0] != t[len(t)-1] || (t[0] != '"' && t[0] != '\'') {
		return "", rt_errors.New("not a literal")
	}
	quote, s := t[0], t[1:len(t)-1]
	var sb rt_strings.Builder
	for len(s) > 0 {
		c, n := rt_utf8.DecodeRuneInString(s)
		s = s[n:]
		if c != '\\' {
			if c == rune(quote) || c == '\n' {
				return "", rt_errors.New("bad literal")
			}
			sb.WriteRune(c)
			continue
		}
		if s == "" {
			return "", rt_errors.New("bad escape")
		}
		e := s[0]
		switch {
		case e == '&' && quote == '"':
			s = s[1:]
		case e == ' ' || e == '\t' || e == '\n' || e == '\r':
			// a gap: whitespace up to the next backslash
			end := rt_strings.IndexByte(s, '\\')
			if quote != '"' || end < 0 || rt_strings.TrimSpace(s[:end]) != "" {
				return "", rt_errors.New("bad gap")
			}
			s = s[end+1:]
		case e == '^' && len(s) > 1 && s[1] >= '@' && s[1] <= '_':
			sb.WriteRune(rune(s[1] - 64))
			s = s[2:]
		case rt_strings.IndexByte("abfnrtv\\\"'", e) >= 0:
			sb.WriteByte("\a\b\f\n\r\t\v\\\"'"[rt_strings.IndexByte("abfnrtv\\\"'", e)])
			s = s[1:]
		case e >= '0' && e <= '9', e == 'o', e == 'x':
			base, digits := 10, s
			if e == 'o' {
				base, digits = 8, s[1:]
			} else if e == 'x' {
				base, digits = 16, s[1:]
			}
			end := 0
			for end < len(digits) && rt_digitValue(digits[end]) < base {
				end++
			}
			v, err := rt_strconv.ParseInt(digits[:end], base, 32)
			if end == 0 || err != nil || v > 0x10FFFF {
				return "", rt_errors.New("bad escape")
			}
			sb.WriteRune(rune(v))
			s = digits[end:]
		default:
			// a name, the longest that fits: \SOH before \SO
			best, code := "", rune(0)
			for i, n := range rt_asciiNames {
				if len(n) > 1 && len(n) > len(best) && rt_strings.HasPrefix(s, n) {
					best, code = n, rune(i)
				}
			}
			for _, n := range []struct {
				name string
				code rune
			}{{"BEL", 7}, {"BS", 8}, {"HT", 9}, {"LF", 10}, {"VT", 11}, {"FF", 12}, {"CR", 13}, {"SP", ' '}, {"DEL", 0x7f}} {
				if len(n.name) > len(best) && rt_strings.HasPrefix(s, n.name) {
					best, code = n.name, n.code
				}
			}
			if best == "" {
				return "", rt_errors.New("bad escape")
			}
			sb.WriteRune(code)
			s = s[len(best):]
		}
	}
	return sb.String(), nil
}

// The value of a digit in any base up to 16, and 99 for what is not one.
func rt_digitValue(c byte) int {
	switch {
	case c >= '0' && c <= '9':
		return int(c - '0')
	case c >= 'a' && c <= 'f':
		return int(c-'a') + 10
	case c >= 'A' && c <= 'F':
		return int(c-'A') + 10
	}
	return 99
}

// The kind of an error of a file, as its place among the constructors of
// the Prelude's IOErrorKind, which code generation makes it (see
// 'foreignParts'), and the file it is about. Keep the order the Prelude's.
func rt_ioErrorKind(err error) int {
	switch {
	case rt_errors.Is(err, rt_fs.ErrNotExist):
		return 0
	case rt_errors.Is(err, rt_fs.ErrPermission):
		return 1
	case rt_errors.Is(err, rt_fs.ErrExist):
		return 2
	case rt_errors.Is(err, rt_syscall.EISDIR):
		return 3
	}
	return 4
}

func rt_ioErrorPath(err error) string {
	var pe *rt_fs.PathError
	if rt_errors.As(err, &pe) {
		return pe.Path
	}
	// a link or a rename: the file it would make
	var le *rt_os.LinkError
	if rt_errors.As(err, &le) {
		return le.New
	}
	return ""
}

// Whether standard input has nothing more to read.
func rt_isEOF() bool {
	rt_stdinMu.Lock()
	defer rt_stdinMu.Unlock()
	_, err := rt_stdin.Peek(1)
	return err != nil
}

func rt_getArgs() List[string] { return rt_stringList(rt_os.Args[1:]) }

func rt_getProgName() string { return rt_filepath.Base(rt_os.Args[0]) }

// SplitMix64 (Steele, Lea and Flood, 2014), for System.Random: a generator
// is its state, the next state adds a constant, and a value is the state
// mixed. Ints are used as the 64 bits they hold.
func rt_splitmixStep(s rt_Int) rt_Int { return rt_Int(uint64(s) + 0x9e3779b97f4a7c15) }

func rt_splitmixMix(s rt_Int) rt_Int {
	z := uint64(s)
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return rt_Int(z ^ (z >> 31))
}

// x mod n, with x read as unsigned, for n > 0.
func rt_unsignedMod(x, n rt_Int) rt_Int { return rt_Int(uint64(x) % uint64(n)) }

// A Double in [0, 1) from the top 53 bits.
func rt_unitDouble(x rt_Int) float64 { return float64(uint64(x)>>11) / (1 << 53) }

// The generator randomRIO and newStdGen draw from: seeded by the system, or
// by HAGO_RANDOM_SEED, which makes a run repeatable. The clock would give two
// programs that start at once the same numbers: a browser's has milliseconds. It is stepped
// atomically, so goroutines that draw at once each get their own number.
var rt_globalSeed = func() uint64 {
	if s := rt_os.Getenv("HAGO_RANDOM_SEED"); s != "" {
		if n, err := rt_strconv.ParseInt(s, 10, 64); err == nil {
			return uint64(rt_splitmixMix(rt_Int(n)))
		}
	}
	return rt_random.Uint64()
}()

func rt_nextGlobalSeed() rt_Int {
	return rt_splitmixMix(rt_Int(rt_atomic.AddUint64(&rt_globalSeed, 0x9e3779b97f4a7c15)))
}

func rt_stringList(ss []string) List[string] {
	var l List[string]
	for i := len(ss) - 1; i >= 0; i-- {
		tail := l
		l = &Cons[string]{ss[i], rt_ready(tail)}
	}
	return l
}

// words and lines, as Haskell has them: lines "a\n" is ["a"], and lines ""
// is [].
func rt_words(s string) List[string] { return rt_stringList(rt_strings.Fields(s)) }

func rt_lines(s string) List[string] {
	if s == "" {
		return nil
	}
	return rt_stringList(rt_strings.Split(rt_strings.TrimSuffix(s, "\n"), "\n"))
}

// Strings, for Data.String. A Go string is sliced without copying.
func rt_firstRune(s string) rune {
	for _, r := range s {
		return r
	}
	return 0
}
func rt_dropRune(s string) string {
	for i := range s {
		if i > 0 {
			return s[i:]
		}
	}
	return ""
}

// Data.String.span: the bytes the runes at the front that satisfy f take.
func rt_spanBytes(f func(rune) bool, s string) rt_Int {
	for i, r := range s {
		if !f(r) {
			return rt_Int(i)
		}
	}
	return rt_Int(len(s))
}

// How many bytes the first n characters take.
func rt_runesBytes(n rt_Int, s string) rt_Int {
	i := 0
	for ; n > 0 && i < len(s); n-- {
		_, size := rt_utf8.DecodeRuneInString(s[i:])
		i += size
	}
	return rt_Int(i)
}

func rt_filterString(f func(rune) bool, s string) string {
	return rt_strings.Map(func(c rune) rune {
		if f(c) {
			return c
		}
		return -1
	}, s)
}

func rt_takeBytes(n rt_Int, s string) string { return s[:n] }

func rt_dropBytes(n rt_Int, s string) string { return s[n:] }

func rt_byteLength(s string) rt_Int { return rt_Int(len(s)) }

func rt_splitString(s, sep string) List[string] { return rt_stringList(rt_strings.Split(s, sep)) }

func rt_concatStrings(l List[string]) string {
	if l == nil {
		return ""
	}
	// one string is itself, without a copy
	first, l := l.F0, l.F1.force()
	if l == nil {
		return first
	}
	var sb rt_strings.Builder
	sb.WriteString(first)
	for l != nil {
		sb.WriteString(l.F0)
		l = l.F1.force()
	}
	return sb.String()
}

// Haskell's div and mod round towards negative infinity.
func rt_div(a, b rt_Int) rt_Int {
	q := a / b
	if a%b != 0 && (a < 0) != (b < 0) {
		q--
	}
	return q
}
func rt_mod(a, b rt_Int) rt_Int {
	m := a % b
	if m != 0 && (m < 0) != (b < 0) {
		m += b
	}
	return m
}

func rt_pack(l List[rune]) string {
	var sb rt_strings.Builder
	for l != nil {
		sb.WriteRune(l.F0)
		l = l.F1.force()
	}
	return sb.String()
}

func rt_unpack(s string) List[rune] {
	rs := []rune(s)
	var from func(i int) List[rune]
	from = func(i int) List[rune] {
		if i >= len(rs) {
			return nil
		}
		return &Cons[rune]{rs[i], rt_lazy(func() List[rune] { return from(i + 1) })}
	}
	return from(0)
}

// A value that is not a constant expression, so that arithmetic on literals is
// computed at its type, as on any other value (see CodeGen's constPrims).
func rt_val[T any](x T) T { return x }

// Float's conversions: functions, not Go's conversions, so that one of a
// literal is not a Go constant either (int(float64(float32(2.7))) does not
// compile); Go inlines them.
func rt_floatToDouble(x float32) float64 { return float64(x) }
func rt_doubleToFloat(x float64) float32 { return float32(x) }
func rt_intToFloat(x rt_Int) float32     { return float32(x) }

// Doubles print as Haskell's show does: the shortest digits that read back as
// the same number, in fixed notation from 0.1 up to 10^7 and as d.ddde<n>
// outside it, with at least one digit after the point.
func rt_showDouble(x float64) string { return rt_showFloating(x, 64) }

// A Float shows the shortest digits that make the same float32, as
// Haskell's does: 0.1, not 0.10000000149011612.
func rt_showFloat(x float32) string { return rt_showFloating(float64(x), 32) }

func rt_showFloating(x float64, bits int) string {
	// "d.ddde±n", the shortest digits; x = 0.ddd × 10^(n+1)
	g := rt_strconv.FormatFloat(x, 'e', -1, bits)
	switch g {
	case "NaN":
		return "NaN"
	case "+Inf":
		return "Infinity"
	case "-Inf":
		return "-Infinity"
	}
	sign := ""
	if g[0] == '-' {
		sign, g = "-", g[1:]
	}
	if x == 0 {
		return sign + "0.0"
	}
	mant, exp, _ := rt_strings.Cut(g, "e")
	ds := rt_strings.Replace(mant, ".", "", 1)
	e, _ := rt_strconv.Atoi(exp)
	e++
	if e < 0 || e > 7 {
		rest := ds[1:]
		if rest == "" {
			rest = "0"
		}
		return sign + ds[:1] + "." + rest + "e" + rt_strconv.Itoa(e-1)
	}
	if e == 0 {
		return sign + "0." + ds
	}
	if len(ds) <= e {
		return sign + ds + rt_strings.Repeat("0", e-len(ds)) + ".0"
	}
	return sign + ds[:e] + "." + ds[e:]
}

// Integer: a *big.Int that is never changed once made, so values can be shared.

func rt_integerFromInt(n rt_Int) *rt_big.Int { return rt_big.NewInt(int64(n)) }

func rt_integerFitsInt(n *rt_big.Int) bool { return n.IsInt64() }

func rt_integerOfDouble(x float64) *rt_big.Int {
	if x-x != 0 {
		panic("a Double that is not a number, or is infinite, has no whole part")
	}
	n, _ := new(rt_big.Float).SetFloat64(x).Int(nil)
	return n
}

func rt_integerFromString(s string) *rt_big.Int {
	z, _ := new(rt_big.Int).SetString(s, 10)
	return z
}

func rt_integerParse(s string) (*rt_big.Int, error) {
	z, ok := new(rt_big.Int).SetString(s, 10)
	if !ok {
		return nil, rt_fmt.Errorf("not an integer: %q", s)
	}
	return z, nil
}

// The decimal digits of a number written as 0xFF, 0o17 or 0b101.
func rt_inDecimal(s string) string {
	// not with math/big, which each program that reads an Int would have
	bits := 4
	switch s[1] {
	case 'o', 'O':
		bits = 3
	case 'b', 'B':
		bits = 1
	}
	const limb = 1000000000
	n := []uint64{0} // the number, in base limb, with the least first
	for digits := s[2:]; digits != ""; {
		k := min(7, len(digits))
		x, _ := rt_strconv.ParseUint(digits[:k], 1<<bits, 64)
		digits = digits[k:]
		for i := range n {
			x += n[i] << (bits * k)
			n[i] = x % limb
			x /= limb
		}
		if x > 0 {
			n = append(n, x)
		}
	}
	text := rt_strconv.FormatUint(n[len(n)-1], 10)
	for i := len(n) - 2; i >= 0; i-- {
		text += rt_strconv.FormatUint(limb+n[i], 10)[1:]
	}
	return text
}

var rt_notPlain = rt_errors.New("not a plain number")

// A number as read takes the whole of a String, with spaces around it: a
// sign, digits, and with fraction a point with digits after it and an
// exponent. What has anything else (parentheses, a space after the sign)
// is an error here, and left to readsPrec, which reads it to the same.
func rt_plainNumber(s string, fraction bool) (string, error) {
	t := rt_strings.TrimSpace(s)
	i := 0
	digits := func() bool {
		d := i
		for i < len(t) && t[i] >= '0' && t[i] <= '9' {
			i++
		}
		return i > d
	}
	if i < len(t) && t[i] == '-' {
		i++
	}
	if !digits() {
		return "", rt_notPlain
	}
	if fraction {
		if i < len(t) && t[i] == '.' {
			i++
			if !digits() {
				return "", rt_notPlain
			}
		}
		if i < len(t) && (t[i] == 'e' || t[i] == 'E') {
			i++
			if i < len(t) && (t[i] == '-' || t[i] == '+') {
				i++
			}
			if !digits() {
				return "", rt_notPlain
			}
		}
	}
	if i != len(t) {
		return "", rt_notPlain
	}
	return t, nil
}

func rt_integerAdd(a, b *rt_big.Int) *rt_big.Int  { return new(rt_big.Int).Add(a, b) }
func rt_integerSub(a, b *rt_big.Int) *rt_big.Int  { return new(rt_big.Int).Sub(a, b) }
func rt_integerMul(a, b *rt_big.Int) *rt_big.Int  { return new(rt_big.Int).Mul(a, b) }
func rt_integerNeg(a *rt_big.Int) *rt_big.Int     { return new(rt_big.Int).Neg(a) }
func rt_integerQuot(a, b *rt_big.Int) *rt_big.Int { return new(rt_big.Int).Quo(a, b) }
func rt_integerRem(a, b *rt_big.Int) *rt_big.Int  { return new(rt_big.Int).Rem(a, b) }
func rt_integerCompare(a, b *rt_big.Int) rt_Int   { return rt_Int(a.Cmp(b)) }
func rt_integerShow(a *rt_big.Int) string         { return a.String() }
func rt_integerToInt(a *rt_big.Int) rt_Int        { return rt_Int(a.Int64()) }

func rt_integerToDouble(a *rt_big.Int) float64 {
	f, _ := new(rt_big.Float).SetInt(a).Float64()
	return f
}

// div and mod round towards minus infinity, as Haskell's do; big.Int's
// DivMod is Euclidean, which differs when the divisor is negative.
func rt_integerDivMod(a, b *rt_big.Int) (*rt_big.Int, *rt_big.Int) {
	q, m := new(rt_big.Int).DivMod(a, b, new(rt_big.Int))
	if b.Sign() < 0 && m.Sign() != 0 {
		q.Sub(q, rt_big.NewInt(1))
		m.Add(m, b)
	}
	return q, m
}

func rt_integerDiv(a, b *rt_big.Int) *rt_big.Int { q, _ := rt_integerDivMod(a, b); return q }
func rt_integerMod(a, b *rt_big.Int) *rt_big.Int { _, m := rt_integerDivMod(a, b); return m }

// Data.Vector: a Vector a is a Go slice, []T, which Hago code never changes:
// every operation that gives a vector makes a new slice.
func rt_vecFromList[T any](l List[T]) []T {
	var v []T
	for ; l != nil; l = l.F1.force() {
		v = append(v, l.F0)
	}
	return v
}

func rt_vecToList[T any](v []T) List[T] {
	var l List[T]
	for i := len(v) - 1; i >= 0; i-- {
		l = &Cons[T]{v[i], rt_ready(l)}
	}
	return l
}

func rt_vecLength[T any](v []T) rt_Int { return rt_Int(len(v)) }

var rt_outOfRange = rt_fmt.Errorf("out of range")

func rt_vecIndex[T any](v []T, i rt_Int) (T, error) {
	if i < 0 || i >= rt_Int(len(v)) {
		var zero T
		return zero, rt_outOfRange
	}
	return v[i], nil
}

func rt_vecGenerate[T any](n rt_Int, f func(rt_Int) T) []T {
	v := make([]T, max(n, 0))
	for i := range v {
		v[i] = f(rt_Int(i))
	}
	return v
}

func rt_vecReplicate[T any](n rt_Int, x T) []T {
	v := make([]T, max(n, 0))
	for i := range v {
		v[i] = x
	}
	return v
}

func rt_vecMap[A, B any](f func(A) B, v []A) []B {
	w := make([]B, len(v))
	for i, x := range v {
		w[i] = f(x)
	}
	return w
}

func rt_vecImap[A, B any](f func(rt_Int, A) B, v []A) []B {
	w := make([]B, len(v))
	for i, x := range v {
		w[i] = f(rt_Int(i), x)
	}
	return w
}

func rt_vecFilter[T any](p func(T) bool, v []T) []T {
	var w []T
	for _, x := range v {
		if p(x) {
			w = append(w, x)
		}
	}
	return w
}

func rt_vecFoldl[B, A any](f func(B, A) B, z B, v []A) B {
	for _, x := range v {
		z = f(z, x)
	}
	return z
}

func rt_vecAppend[T any](a, b []T) []T {
	return append(append(make([]T, 0, len(a)+len(b)), a...), b...)
}

func rt_vecConcat[T any](vs List[[]T]) []T {
	var w []T
	for ; vs != nil; vs = vs.F1.force() {
		w = append(w, vs.F0...)
	}
	return w
}

// The n elements from i on, or as many as there are. The slice shares the
// array, which nothing ever changes.
func rt_vecSlice[T any](i, n rt_Int, v []T) []T {
	i = min(max(i, 0), rt_Int(len(v)))
	return v[i:min(i+max(n, 0), rt_Int(len(v)))]
}

func rt_vecReverse[T any](v []T) []T {
	w := rt_slices.Clone(v)
	rt_slices.Reverse(w)
	return w
}

// A stable sort, by a function that says whether one element goes before
// another.
func rt_vecSortBy[T any](before func(T, T) bool, v []T) []T {
	w := rt_slices.Clone(v)
	rt_slices.SortStableFunc(w, func(a, b T) int {
		switch {
		case before(a, b):
			return -1
		case before(b, a):
			return 1
		}
		return 0
	})
	return w
}

func rt_vecZipWith[A, B, C any](f func(A, B) C, a []A, b []B) []C {
	w := make([]C, min(len(a), len(b)))
	for i := range w {
		w[i] = f(a[i], b[i])
	}
	return w
}

func rt_vecToIter[T any](v []T) rt_iter.Seq[T] { return rt_slices.Values(v) }

func rt_vecFromIter[T any](s rt_iter.Seq[T]) []T { return rt_slices.Collect(s) }

// Data.Iter: an Iter a is Go's iter.Seq[T], a function that gives its values
// one by one to a function of the consumer's, which says whether it wants
// more. Each stage of a pipeline is one function; no value is allocated per
// element. Consuming an Iter twice computes it twice.
func rt_iterFrom(n rt_Int) rt_iter.Seq[rt_Int] {
	return func(yield func(rt_Int) bool) {
		for i := n; yield(i); i++ {
		}
	}
}

// From a to b, both included.
func rt_iterRange(a, b rt_Int) rt_iter.Seq[rt_Int] {
	return func(yield func(rt_Int) bool) {
		for i := a; i <= b && yield(i); i++ {
		}
	}
}

func rt_iterIterate[T any](f func(T) T, x T) rt_iter.Seq[T] {
	return func(yield func(T) bool) {
		for v := x; yield(v); v = f(v) {
		}
	}
}

// An Iter with no values: a generic function, which Go makes an iter.Seq of
// once its type is given, so it needs no allocation.
func rt_iterEmpty[T any](yield func(T) bool) {}

func rt_iterSingleton[T any](x T) rt_iter.Seq[T] {
	return func(yield func(T) bool) { yield(x) }
}

func rt_iterRepeat[T any](x T) rt_iter.Seq[T] {
	return func(yield func(T) bool) {
		for yield(x) {
		}
	}
}

func rt_iterFromList[T any](l List[T]) rt_iter.Seq[T] {
	return func(yield func(T) bool) {
		for c := l; c != nil && yield(c.F0); c = c.F1.force() {
		}
	}
}

func rt_iterToList[T any](s rt_iter.Seq[T]) List[T] {
	return rt_vecToList(rt_slices.Collect(s))
}

func rt_iterMap[A, B any](f func(A) B, s rt_iter.Seq[A]) rt_iter.Seq[B] {
	return func(yield func(B) bool) {
		for x := range s {
			if !yield(f(x)) {
				return
			}
		}
	}
}

func rt_iterFilter[T any](p func(T) bool, s rt_iter.Seq[T]) rt_iter.Seq[T] {
	return func(yield func(T) bool) {
		for x := range s {
			if p(x) && !yield(x) {
				return
			}
		}
	}
}

func rt_iterTakeWhile[T any](p func(T) bool, s rt_iter.Seq[T]) rt_iter.Seq[T] {
	return func(yield func(T) bool) {
		for x := range s {
			if !p(x) || !yield(x) {
				return
			}
		}
	}
}

func rt_iterDropWhile[T any](p func(T) bool, s rt_iter.Seq[T]) rt_iter.Seq[T] {
	return func(yield func(T) bool) {
		dropping := true
		for x := range s {
			if dropping && p(x) {
				continue
			}
			dropping = false
			if !yield(x) {
				return
			}
		}
	}
}

func rt_iterTake[T any](n rt_Int, s rt_iter.Seq[T]) rt_iter.Seq[T] {
	return func(yield func(T) bool) {
		if n <= 0 {
			return
		}
		i := rt_Int(0)
		for x := range s {
			i++
			if !yield(x) || i >= n {
				return
			}
		}
	}
}

func rt_iterDrop[T any](n rt_Int, s rt_iter.Seq[T]) rt_iter.Seq[T] {
	return func(yield func(T) bool) {
		i := rt_Int(0)
		for x := range s {
			i++
			if i > n && !yield(x) {
				return
			}
		}
	}
}

// Not inlined: Go's inliner copies the two loops over functions into the
// caller, and the nested iterators that do over Iter makes ran slower so
// (Pythagorean triples with Iter.filter: 0.03 s called, 0.05 s inlined).
//
//go:noinline
func rt_iterConcatMap[A, B any](f func(A) rt_iter.Seq[B], s rt_iter.Seq[A]) rt_iter.Seq[B] {
	return func(yield func(B) bool) {
		for x := range s {
			for y := range f(x) {
				if !yield(y) {
					return
				}
			}
		}
	}
}

func rt_iterAppend[T any](a, b rt_iter.Seq[T]) rt_iter.Seq[T] {
	return func(yield func(T) bool) {
		for x := range a {
			if !yield(x) {
				return
			}
		}
		for x := range b {
			if !yield(x) {
				return
			}
		}
	}
}

// The second Iter is read with iter.Pull, which runs it as a coroutine, so
// zipWith costs more per element than the other stages.
func rt_iterZipWith[A, B, C any](f func(A, B) C, a rt_iter.Seq[A], b rt_iter.Seq[B]) rt_iter.Seq[C] {
	return func(yield func(C) bool) {
		next, stop := rt_iter.Pull(b)
		defer stop()
		for x := range a {
			y, ok := next()
			if !ok || !yield(f(x, y)) {
				return
			}
		}
	}
}

func rt_iterFoldl[B, A any](f func(B, A) B, z B, s rt_iter.Seq[A]) B {
	for x := range s {
		z = f(z, x)
	}
	return z
}

var rt_notFound = rt_fmt.Errorf("not found")

// The first value that satisfies p; the rest is not computed.
func rt_iterFind[T any](p func(T) bool, s rt_iter.Seq[T]) (T, error) {
	for x := range s {
		if p(x) {
			return x, nil
		}
	}
	var zero T
	return zero, rt_notFound
}

func rt_iterMapM_[T any](f func(T) IO[struct{}], s rt_iter.Seq[T]) {
	for x := range s {
		rt_run(f(x))
	}
}

func rt_iterLines(s string) rt_iter.Seq[string] {
	return func(yield func(string) bool) {
		for len(s) > 0 {
			i := rt_strings.IndexByte(s, '\n')
			if i < 0 {
				yield(s)
				return
			}
			if !yield(rt_strings.TrimSuffix(s[:i], "\r")) {
				return
			}
			s = s[i+1:]
		}
	}
}

func rt_iterWords(s string) rt_iter.Seq[string] { return rt_strings.FieldsSeq(s) }

func rt_iterChars(s string) rt_iter.Seq[rune] {
	return func(yield func(rune) bool) {
		for _, c := range s {
			if !yield(c) {
				return
			}
		}
	}
}

// Data.Ratio: a Rational is a *big.Rat that is never modified, always in
// lowest terms with a positive denominator.
func rt_ratMake(n, d *rt_big.Int) *rt_big.Rat {
	if d.Sign() == 0 {
		panic("division by zero")
	}
	return new(rt_big.Rat).SetFrac(n, d)
}

func rt_ratFromInt(n rt_Int) *rt_big.Rat          { return new(rt_big.Rat).SetInt64(int64(n)) }
func rt_ratFromInteger(n *rt_big.Int) *rt_big.Rat { return new(rt_big.Rat).SetInt(n) }

// The exact value of a Double: 0.1 is 3602879701896397 % 36028797018963968.
func rt_ratFromDouble(x float64) *rt_big.Rat {
	r := new(rt_big.Rat)
	if r.SetFloat64(x) == nil {
		panic("a Rational from a Double that is not a number or is infinite")
	}
	return r
}

func rt_ratAdd(a, b *rt_big.Rat) *rt_big.Rat { return new(rt_big.Rat).Add(a, b) }
func rt_ratSub(a, b *rt_big.Rat) *rt_big.Rat { return new(rt_big.Rat).Sub(a, b) }
func rt_ratMul(a, b *rt_big.Rat) *rt_big.Rat { return new(rt_big.Rat).Mul(a, b) }
func rt_ratNeg(a *rt_big.Rat) *rt_big.Rat    { return new(rt_big.Rat).Neg(a) }

func rt_ratQuo(a, b *rt_big.Rat) *rt_big.Rat {
	if b.Sign() == 0 {
		panic("division by zero")
	}
	return new(rt_big.Rat).Quo(a, b)
}

func rt_ratCompare(a, b *rt_big.Rat) rt_Int       { return rt_Int(a.Cmp(b)) }
func rt_ratNumerator(a *rt_big.Rat) *rt_big.Int   { return new(rt_big.Int).Set(a.Num()) }
func rt_ratDenominator(a *rt_big.Rat) *rt_big.Int { return new(rt_big.Int).Set(a.Denom()) }

func rt_ratToDouble(a *rt_big.Rat) float64 {
	f, _ := a.Float64()
	return f
}

// Data.Time: a Time is Go's time.Time.
func rt_timeNow() rt_time.Time { return rt_time.Now() }

// Seconds from the second time to the first.
func rt_timeDiff(a, b rt_time.Time) float64 { return a.Sub(b).Seconds() }

func rt_timeAdd(seconds float64, t rt_time.Time) rt_time.Time {
	return t.Add(rt_time.Duration(seconds * float64(rt_time.Second)))
}

func rt_timeFromUnix(seconds rt_Int) rt_time.Time        { return rt_time.Unix(int64(seconds), 0).UTC() }
func rt_timeUnix(t rt_time.Time) rt_Int                  { return rt_Int(t.Unix()) }
func rt_timeUTC(t rt_time.Time) rt_time.Time             { return t.UTC() }
func rt_timeLocal(t rt_time.Time) rt_time.Time           { return t.Local() }
func rt_timeFormat(layout string, t rt_time.Time) string { return t.Format(layout) }

func rt_timeParse(layout, s string) (rt_time.Time, error) { return rt_time.Parse(layout, s) }

func rt_timeYear(t rt_time.Time) rt_Int    { return rt_Int(t.Year()) }
func rt_timeMonth(t rt_time.Time) rt_Int   { return rt_Int(t.Month()) }
func rt_timeDay(t rt_time.Time) rt_Int     { return rt_Int(t.Day()) }
func rt_timeHour(t rt_time.Time) rt_Int    { return rt_Int(t.Hour()) }
func rt_timeMinute(t rt_time.Time) rt_Int  { return rt_Int(t.Minute()) }
func rt_timeSecond(t rt_time.Time) rt_Int  { return rt_Int(t.Second()) }
func rt_timeWeekday(t rt_time.Time) rt_Int { return rt_Int(t.Weekday()) }

// Building a tree in place (Data.Map): a node keeps the owner that made it.
// A fold that builds a map gets an owner of its own, active while it runs,
// and changes in place the nodes it made, which nothing else can see; any
// other node is copied. Nodes made outside such a fold have no owner, and
// are never changed. Once the fold is done its owner is not active, so the
// map it made is as immutable as any other.
type rt_owner struct{ active bool }

var rt_noOwner *rt_owner

func rt_newOwner() *rt_owner      { return &rt_owner{active: true} }
func rt_endOwner(o *rt_owner)     { o.active = false }
func rt_owns(o, n *rt_owner) bool { return o != nil && o == n && o.active }

// *dst becomes *src, and dst is returned: a node changed in place. src does
// not escape, so the node it points to need not be on the heap.
func rt_overwrite[P ~*E, E any](dst, src P) P {
	*dst = *src
	return dst
}

// An Int from its digits: Go's Atoi where its int has 64 bits, which is the
// quicker for a short one.
func rt_atoi(s string) (rt_Int, error) {
	if rt_strconv.IntSize == 64 {
		n, err := rt_strconv.Atoi(s)
		return rt_Int(n), err
	}
	n, err := rt_strconv.ParseInt(s, 10, 64)
	return rt_Int(n), err
}

// A slice of Go's ints as one of Hago's Int, where that is int64 (see
// HAGO_INT): a copy.
func rt_intsFrom(xs []int) []rt_Int {
	ys := make([]rt_Int, len(xs))
	for i, x := range xs {
		ys[i] = rt_Int(x)
	}
	return ys
}
