// CSV, for Data.Csv, over encoding/csv. A program gets this part of the
// runtime only if it uses one of its functions; see runtime.go.
package main

import (
	rt_bufio "bufio"
	rt_csv "encoding/csv"
	rt_errors "errors"
	rt_io "io"
	rt_iter "iter"
	rt_os "os"
	rt_strconv "strconv"
	rt_strings "strings"
	rt_sync "sync"
)

// --- runtime ---

// Rows may have different lengths, and the byte order mark that some
// spreadsheets write at the front is skipped.
func rt_csvReader(separator rune, from rt_io.Reader) *rt_csv.Reader {
	b := rt_bufio.NewReader(from)
	if bom, _ := b.Peek(3); string(bom) == "\xef\xbb\xbf" {
		b.Discard(3)
	}
	r := rt_csv.NewReader(b)
	r.Comma = separator
	r.FieldsPerRecord = -1
	r.ReuseRecord = true
	return r
}

func rt_csvError(err error) error {
	var e *rt_csv.ParseError
	if !rt_errors.As(err, &e) {
		return err
	}
	msg := "a quote in a field that does not start with one"
	if e.Err == rt_csv.ErrQuote {
		msg = "a quoted field that has no closing quote, or goes on after it"
	}
	if e.StartLine != e.Line {
		msg += ", in the row that starts at line " + rt_strconv.Itoa(e.StartLine)
	}
	return rt_errors.New("line " + rt_strconv.Itoa(e.Line) + ", column " + rt_strconv.Itoa(e.Column) + ": " + msg)
}

// A row as a list whose cells are made at once: one is read whole or not at
// all.
func rt_csvRow(fields []string) List[string] {
	cells := make([]struct {
		c Cons[string]
		t rt_thunk[List[string]]
	}, len(fields))
	var l List[string]
	for i := len(fields) - 1; i >= 0; i-- {
		cells[i].t.v, cells[i].t.state = l, 2
		cells[i].c = Cons[string]{fields[i], &cells[i].t}
		l = &cells[i].c
	}
	return l
}

func rt_csvDecode(separator rune, s string) (List[List[string]], error) {
	r := rt_csvReader(separator, rt_strings.NewReader(s))
	var rows []List[string]
	for {
		row, err := r.Read()
		if err == rt_io.EOF {
			return rt_vecToList(rows), nil
		}
		if err != nil {
			return nil, rt_csvError(err)
		}
		rows = append(rows, rt_csvRow(row))
	}
}

func rt_csvEncode(separator rune, rows List[List[string]]) string {
	var sb rt_strings.Builder
	w := rt_csv.NewWriter(&sb)
	w.Comma = separator
	var row []string
	for ; rows != nil; rows = rows.F1.force() {
		row = row[:0]
		for l := rows.F0; l != nil; l = l.F1.force() {
			row = append(row, l.F0)
		}
		if len(row) == 1 && row[0] == "" {
			// encoding/csv writes an empty line, which is not read as a row
			w.Flush()
			sb.WriteString("\"\"\n")
			continue
		}
		w.Write(row)
	}
	w.Flush()
	return sb.String()
}

// The rows of a file, for withFile: each time they are gone through, the
// file is read from its start, the first time as it was opened to see that
// it is there.
type rt_csvFile struct {
	path      string
	separator rune
	mu        rt_sync.Mutex
	opened    *rt_os.File
	err       error // what ended the rows before the file did
	closed    bool
}

func rt_csvOpen(path string, separator rune) (*rt_csvFile, error) {
	f, err := rt_os.Open(path)
	if err != nil {
		return nil, err
	}
	return &rt_csvFile{path: path, separator: separator, opened: f}, nil
}

func rt_csvRows(c *rt_csvFile) rt_iter.Seq[List[string]] {
	return func(yield func(List[string]) bool) {
		f := c.start()
		if f == nil {
			return
		}
		defer f.Close()
		r := rt_csvReader(c.separator, f)
		for {
			row, err := r.Read()
			if err == rt_io.EOF {
				return
			}
			if err != nil {
				if parsing := rt_csvError(err); parsing != err {
					err = rt_errors.New(c.path + ": " + parsing.Error())
				}
				c.mu.Lock()
				c.err = err
				c.mu.Unlock()
				return
			}
			if !yield(rt_csvRow(row)) {
				return
			}
		}
	}
}

// The file at its start, or nil once there was an error.
func (c *rt_csvFile) start() *rt_os.File {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed {
		panic(c.path + ": its rows are read after withFile ended")
	}
	f := c.opened
	c.opened = nil
	if f == nil && c.err == nil {
		f, c.err = rt_os.Open(c.path)
	}
	if c.err != nil {
		return nil
	}
	return f
}

// Ends the reading, and gives the error there was.
func rt_csvClose(c *rt_csvFile) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.opened != nil {
		c.opened.Close()
		c.opened = nil
	}
	c.closed = true
	return c.err
}
