// Files read and written through a handle, for System.IO's openFile and
// withFile and Data.ByteString's hGet and hPut: a file a line at a time, or
// written in pieces; and the handles of the standard input, output and
// error. Opening gives the error as a value; an error reading or writing an open file is a
// panic (rt_fileError) that withFile stops and gives as its value, and
// that ends the program anywhere else. A program gets this part of the
// runtime only if it uses one of its functions; see runtime.go.
package main

import (
	rt_bufio "bufio"
	rt_errors "errors"
	rt_io "io"
	rt_os "os"
	rt_strings "strings"
	rt_sync "sync"
)

// --- runtime ---

// An open file: read through a buffer, or written through one, which hFlush
// and hClose empty. The lock lets threads share it. The standard handles
// (std) are never closed: standard input is read through the buffer and the
// lock getLine uses, and what is written to the others is not buffered.
type rt_fileHandle struct {
	mu     *rt_sync.Mutex
	path   string
	std    bool
	f      *rt_os.File
	r      *rt_bufio.Reader
	w      rt_fileWriter
	closed bool
}

// What a handle writes to: a buffer, or a file itself.
type rt_fileWriter interface {
	Write([]byte) (int, error)
	WriteString(string) (int, error)
}

var rt_stdinHandle = &rt_fileHandle{mu: &rt_stdinMu, path: "<stdin>", std: true, f: rt_os.Stdin, r: rt_stdin}
var rt_stdoutHandle = &rt_fileHandle{mu: new(rt_sync.Mutex), path: "<stdout>", std: true, f: rt_os.Stdout, w: rt_os.Stdout}
var rt_stderrHandle = &rt_fileHandle{mu: new(rt_sync.Mutex), path: "<stderr>", std: true, f: rt_os.Stderr, w: rt_os.Stderr}

// An error reading or writing a file, which withFile gives as its value.
type rt_fileError struct{ err error }

func (e rt_fileError) Error() string { return e.err.Error() }

// mode: 0 ReadMode, 1 WriteMode (the file emptied or made), 2 AppendMode.
func rt_openFile(path string, mode rt_Int) (*rt_fileHandle, error) {
	var f *rt_os.File
	var err error
	switch mode {
	case 0:
		f, err = rt_os.Open(path)
	case 1:
		f, err = rt_os.Create(path)
	default:
		f, err = rt_os.OpenFile(path, rt_os.O_APPEND|rt_os.O_CREATE|rt_os.O_WRONLY, 0o644)
	}
	if err != nil {
		return nil, err
	}
	h := &rt_fileHandle{mu: new(rt_sync.Mutex), path: path, f: f}
	if mode == 0 {
		h.r = rt_bufio.NewReader(f)
	} else {
		h.w = rt_bufio.NewWriter(f)
	}
	return h, nil
}

func (h *rt_fileHandle) fail(err error) { panic(rt_fileError{err}) }

// Fails if an operation on an open file did, the end of the file aside. An
// error on a standard handle is the end of the input, or output that is
// lost, as for getLine and putStr.
func (h *rt_fileHandle) check(err error) {
	if err != nil && err != rt_io.EOF && !h.std {
		h.fail(err)
	}
}

// Locks the handle, and fails if it is closed or not open for this.
func (h *rt_fileHandle) use(reading bool) {
	h.mu.Lock()
	switch {
	case h.closed:
		h.mu.Unlock()
		h.fail(rt_errors.New(h.path + ": the handle is closed"))
	case reading && h.r == nil:
		h.mu.Unlock()
		h.fail(rt_errors.New(h.path + ": the handle is not open for reading"))
	case !reading && h.w == nil:
		h.mu.Unlock()
		h.fail(rt_errors.New(h.path + ": the handle is not open for writing"))
	}
}

// The next line, without its end; "" at the end of the file, which
// hIsEOF tells apart.
func rt_fileGetLine(h *rt_fileHandle) string {
	h.use(true)
	defer h.mu.Unlock()
	s, err := h.r.ReadString('\n')
	h.check(err)
	return rt_strings.TrimRight(s, "\r\n")
}

// The next character, or -1 at the end of the file.
func rt_fileGetChar(h *rt_fileHandle) rt_Int {
	h.use(true)
	defer h.mu.Unlock()
	r, _, err := h.r.ReadRune()
	h.check(err)
	if err != nil {
		return -1
	}
	return rt_Int(r)
}

// The rest of the file.
func rt_fileGetContents(h *rt_fileHandle) string { return string(rt_fileGetBytes(h)) }

func rt_fileGetBytes(h *rt_fileHandle) []byte {
	h.use(true)
	defer h.mu.Unlock()
	b, err := rt_io.ReadAll(h.r)
	h.check(err)
	return b[:len(b):len(b)]
}

// The next line in bytes, without its '\n'.
func rt_fileGetLineBytes(h *rt_fileHandle) []byte {
	h.use(true)
	defer h.mu.Unlock()
	b, err := h.r.ReadBytes('\n')
	h.check(err)
	if n := len(b); n > 0 && b[n-1] == '\n' {
		b = b[: n-1 : n-1]
	}
	return b
}

// The next n bytes, or as many as there are before the end.
func rt_fileGet(h *rt_fileHandle, n rt_Int) []byte {
	h.use(true)
	defer h.mu.Unlock()
	if n > 1<<16 {
		// as it comes, since the file may be shorter than what is asked for
		b, err := rt_io.ReadAll(rt_io.LimitReader(h.r, int64(n)))
		h.check(err)
		return b[:len(b):len(b)]
	}
	b := make([]byte, max(n, 0))
	got, err := rt_io.ReadFull(h.r, b)
	if err != rt_io.ErrUnexpectedEOF {
		h.check(err)
	}
	return b[:got:got]
}

// What there is to read, waiting only if there is nothing yet: at most n
// bytes, and none only at the end.
func rt_fileGetSome(h *rt_fileHandle, n rt_Int) []byte {
	h.use(true)
	defer h.mu.Unlock()
	if n <= 0 {
		return nil
	}
	_, err := h.r.Peek(1)
	h.check(err)
	b := make([]byte, min(n, rt_Int(h.r.Buffered())))
	got, _ := h.r.Read(b)
	return b[:got:got]
}

func rt_fileIsEOF(h *rt_fileHandle) bool {
	h.use(true)
	defer h.mu.Unlock()
	_, err := h.r.Peek(1)
	h.check(err)
	return err != nil
}

func rt_filePutStr(h *rt_fileHandle, s string) {
	h.use(false)
	defer h.mu.Unlock()
	_, err := h.w.WriteString(s)
	h.check(err)
}

func rt_filePut(h *rt_fileHandle, b []byte) {
	h.use(false)
	defer h.mu.Unlock()
	_, err := h.w.Write(b)
	h.check(err)
}

func rt_fileFlush(h *rt_fileHandle) {
	if h.std {
		return
	}
	h.use(false)
	defer h.mu.Unlock()
	h.check(h.flush())
}

// Writes what is buffered.
func (h *rt_fileHandle) flush() error {
	if w, ok := h.w.(*rt_bufio.Writer); ok {
		return w.Flush()
	}
	return nil
}

// Closes the file, after writing what is buffered; closing it again does
// nothing, as in Haskell.
func (h *rt_fileHandle) close() error {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.closed || h.std {
		return nil
	}
	h.closed = true
	err := h.flush()
	if cerr := h.f.Close(); err == nil {
		err = cerr
	}
	return err
}

func rt_fileClose(h *rt_fileHandle) {
	if err := h.close(); err != nil {
		h.fail(err)
	}
}

func rt_fileShow(h *rt_fileHandle) string {
	if h.std {
		return h.path
	}
	return "<file " + h.path + ">"
}

func rt_sameFile(a, b *rt_fileHandle) bool { return a == b }

// Opens the file, runs body on it, and closes it, whatever happens: the
// body's value, or the error opening, reading, writing or closing the file.
// Any other failure, and an exit, go on after the file is closed.
func rt_withFile[A any](path string, mode rt_Int, body func(*rt_fileHandle) IO[A]) (a A, err error) {
	h, err := rt_openFile(path, mode)
	if err != nil {
		return a, err
	}
	defer func() {
		r := recover()
		cerr := h.close()
		if r != nil {
			v := r
			if f, ok := r.(rt_failure); ok {
				v = f.value
			}
			if fe, ok := v.(rt_fileError); ok {
				err = fe.err
				return
			}
			panic(r)
		}
		if cerr != nil {
			err = cerr
		}
	}()
	return rt_run(body(h)), nil
}
