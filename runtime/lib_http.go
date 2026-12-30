// An HTTP client, for Network.HTTP, and what it and Network.HTTP.Server
// share. A program gets this part of the runtime only if it uses one of its
// functions; see runtime.go.
package main

import (
	rt_gzip "compress/gzip"
	rt_context "context"
	rt_fmt "fmt"
	rt_io "io"
	rt_http "net/http"
	rt_slices "slices"
	rt_strings "strings"
	rt_sync "sync"
	rt_time "time"
	rt_unsafe "unsafe"
)

// --- runtime ---

// What a server knows of a Request besides what it holds: nil for one that
// the program made. r is Go's, with the values of the route that took it; outer
// is the same for the route that this one is inside of.
type rt_httpOrigin struct {
	r     *rt_http.Request
	outer *rt_httpOrigin
}

var rt_httpNowhere *rt_httpOrigin

// The context of the request that an origin is, which ends when its client
// goes away; none ends for a request that no server gave.
func rt_httpOriginContext(o *rt_httpOrigin) rt_context.Context {
	if o == nil {
		return rt_context.Background()
	}
	return o.r.Context()
}

// One request being answered: see lib_http_server.go.
type rt_httpExchange struct {
	w        rt_http.ResponseWriter
	r        *rt_http.Request
	body     string
	stopping rt_context.Context // ends when the server begins to stop
	kept     rt_context.Context // ends only when the server is made to stop: what a handler runs under
	read     rt_time.Duration   // how long a client may take to send the body
	slow     rt_time.Duration   // and to read some of the answer
	compress bool               // if the client takes it so
	long     bool               // it may be worth it: a file that is not there is not
	zip      *rt_gzip.Writer    // what does it
	refused  int                // the status of what no handler is given
	status   int                // that of a file, instead of 200
	sent     int                // the status that was sent
	started  bool
	mu       rt_sync.Mutex // threads that write the same answer take turns
	done     bool          // the handler has ended, so nothing writes any more
	left     bool          // the client went away before that
	until    rt_time.Time  // the deadline the connection has
}

func rt_httpText(b []byte) string { return rt_unsafe.String(rt_unsafe.SliceData(b), len(b)) }

// Puts a list of headers in Go's. A line end in a value would begin another
// header, which whoever the value comes from would have written: it is a
// space, as net/http makes it.
func rt_httpSetHeaders[P any](h rt_http.Header, l List[P], name, value func(P) string) {
	for ; l != nil; l = l.F1.force() {
		n := name(l.F0)
		if !rt_httpIsToken(n) {
			panic("not the name of a header: " + rt_showString(n))
		}
		v := value(l.F0)
		if rt_strings.ContainsAny(v, "\r\n\x00") {
			v = rt_strings.NewReplacer("\r\n", " ", "\r", " ", "\n", " ", "\x00", " ").Replace(v)
		}
		n = rt_http.CanonicalHeaderKey(n)
		h[n] = append(h[n], v)
	}
}

func rt_httpIsToken(s string) bool {
	for i := range len(s) {
		c := s[i]
		if c >= 0x7f || c <= ' ' || rt_strings.IndexByte("()<>@,;:\\\"/[]?={}", c) >= 0 {
			return false
		}
	}
	return s != ""
}

// Go's headers as a list, by name; host is "" where there is none.
func rt_httpHeaderList[P any](h rt_http.Header, host string, pair func(string, string) P) List[P] {
	names := make([]string, 0, len(h)+1)
	for n := range h {
		names = append(names, n)
	}
	if host != "" {
		names = append(names, "Host")
	}
	rt_slices.Sort(names)
	var l List[P]
	for i := len(names) - 1; i >= 0; i-- {
		n := names[i]
		vs := h[n]
		if n == "Host" {
			vs = []string{host}
		}
		for j := len(vs) - 1; j >= 0; j-- {
			l = &Cons[P]{pair(n, vs[j]), rt_ready(l)}
		}
	}
	return l
}

func rt_httpSameName(a, b string) bool { return rt_strings.EqualFold(a, b) }

// A request, and what mk makes of its answer, with the whole body.
func rt_httpDo[P, R any](method, url string, headers List[P], name, value func(P) string, body string, pair func(string, string) P, mk func(rt_Int, List[P], string) R) (R, error) {
	return rt_httpAsk(rt_http.DefaultClient, -1, method, url, headers, name, value, body, pair, mk)
}

// The same by that client, and an answer with a longer body is an error, if
// most is not -1.
func rt_httpAsk[P, R any](client *rt_http.Client, most int64, method, url string, headers List[P], name, value func(P) string, body string, pair func(string, string) P, mk func(rt_Int, List[P], string) R) (R, error) {
	ctx := rt_scoped(rt_context.Background())
	var none R
	q, err := rt_http.NewRequestWithContext(ctx, method, url, rt_strings.NewReader(body))
	if err != nil {
		return none, err
	}
	rt_httpSetHeaders(q.Header, headers, name, value)
	if host := q.Header.Get("Host"); host != "" {
		q.Host = host
	}
	r, err := client.Do(q)
	if err != nil {
		rt_stopIfEnded(ctx)
		return none, err
	}
	defer r.Body.Close()
	from := rt_io.Reader(r.Body)
	if most >= 0 {
		from = rt_io.LimitReader(from, most+1)
	}
	b, err := rt_io.ReadAll(from)
	if err != nil {
		rt_stopIfEnded(ctx)
		return none, err
	}
	if most >= 0 && int64(len(b)) > most {
		return none, rt_fmt.Errorf("the answer has more than %d MB", most>>20)
	}
	return mk(rt_Int(r.StatusCode), rt_httpHeaderList(r.Header, "", pair), rt_httpText(b)), nil
}
