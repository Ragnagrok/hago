// Files read and written through a handle, for System.IO's openFile and
// withFile: a file a line at a time, or written in pieces. Opening gives
// the error as a value; an error reading or writing an open file is a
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
// and hClose empty. The lock lets threads share it.
type rt_fileHandle struct {
	mu     rt_sync.Mutex
	path   string
	f      *rt_os.File
	r      *rt_bufio.Reader
	w      *rt_bufio.Writer
	closed bool
}

// An error reading or writing a file, which withFile gives as its value.
type rt_fileError struct{ err error }

func (e rt_fileError) Error() string { return e.err.Error() }

// mode: 0 ReadMode, 1 WriteMode (the file emptied or made), 2 AppendMode.
func rt_openFile(path string, mode int) (*rt_fileHandle, error) {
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
	h := &rt_fileHandle{path: path, f: f}
	if mode == 0 {
		h.r = rt_bufio.NewReader(f)
	} else {
		h.w = rt_bufio.NewWriter(f)
	}
	return h, nil
}

func (h *rt_fileHandle) fail(err error) { panic(rt_fileError{err}) }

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
	if err != nil && err != rt_io.EOF {
		h.fail(err)
	}
	return rt_strings.TrimRight(s, "\r\n")
}

// The next character, or -1 at the end of the file.
func rt_fileGetChar(h *rt_fileHandle) int {
	h.use(true)
	defer h.mu.Unlock()
	r, _, err := h.r.ReadRune()
	if err == rt_io.EOF {
		return -1
	}
	if err != nil {
		h.fail(err)
	}
	return int(r)
}

// The rest of the file.
func rt_fileGetContents(h *rt_fileHandle) string {
	h.use(true)
	defer h.mu.Unlock()
	b, err := rt_io.ReadAll(h.r)
	if err != nil {
		h.fail(err)
	}
	return string(b)
}

func rt_fileIsEOF(h *rt_fileHandle) bool {
	h.use(true)
	defer h.mu.Unlock()
	_, err := h.r.Peek(1)
	if err == rt_io.EOF {
		return true
	}
	if err != nil {
		h.fail(err)
	}
	return false
}

func rt_filePutStr(h *rt_fileHandle, s string) {
	h.use(false)
	defer h.mu.Unlock()
	if _, err := h.w.WriteString(s); err != nil {
		h.fail(err)
	}
}

func rt_fileFlush(h *rt_fileHandle) {
	h.use(false)
	defer h.mu.Unlock()
	if err := h.w.Flush(); err != nil {
		h.fail(err)
	}
}

// Closes the file, after writing what is buffered; closing it again does
// nothing, as in Haskell.
func (h *rt_fileHandle) close() error {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.closed {
		return nil
	}
	h.closed = true
	var err error
	if h.w != nil {
		err = h.w.Flush()
	}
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

func rt_filePath(h *rt_fileHandle) string { return h.path }

func rt_sameFile(a, b *rt_fileHandle) bool { return a == b }

// Opens the file, runs body on it, and closes it, whatever happens: the
// body's value, or the error opening, reading, writing or closing the file.
// Any other failure, and an exit, go on after the file is closed.
func rt_withFile[A any](path string, mode int, body func(*rt_fileHandle) IO[A]) (a A, err error) {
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
