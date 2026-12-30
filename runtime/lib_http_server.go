// An HTTP server, for Network.HTTP.Server, over net/http: what it does with
// each connection, request and file. Which handler runs, and what with its
// answer, is in the module. A program gets this part of the runtime only if
// it uses one of its functions; see runtime.go.
package main

import (
	rt_gzip "compress/gzip"
	rt_context "context"
	rt_sha256 "crypto/sha256"
	rt_hex "encoding/hex"
	rt_errors "errors"
	rt_fmt "fmt"
	rt_io "io"
	rt_fs "io/fs"
	rt_iter "iter"
	rt_mime "mime"
	rt_multipart "mime/multipart"
	rt_net "net"
	rt_http "net/http"
	rt_url "net/url"
	rt_os "os"
	rt_signal "os/signal"
	rt_filepath "path/filepath"
	rt_slices "slices"
	rt_strconv "strconv"
	rt_strings "strings"
	rt_sync "sync"
	rt_atomic "sync/atomic"
	rt_syscall "syscall"
	rt_time "time"
)

// --- runtime ---

// Routes: Go's ServeMux says which one takes a request, and each has the
// number of its handler.
type rt_httpMux[H any] struct {
	mux      *rt_http.ServeMux
	handlers []H
}

type rt_httpRoute int

// What the mux is given to answer to: the route it picks, or its own answer.
type rt_httpPicker struct {
	rt_httpRecorder
	picked int // from 1 on
}

func (n rt_httpRoute) ServeHTTP(w rt_http.ResponseWriter, _ *rt_http.Request) {
	w.(*rt_httpPicker).picked = int(n)
}

func rt_httpNewMux[T, H any](routes List[T], pattern func(T) string, handler func(T) H) *rt_httpMux[H] {
	m := &rt_httpMux[H]{mux: rt_http.NewServeMux()}
	for l := routes; l != nil; l = l.F1.force() {
		m.handlers = append(m.handlers, handler(l.F0))
		m.add(pattern(l.F0))
	}
	return m
}

// net/http panics with what is wrong with a route, or with two that take the
// same requests, for which it names lines of this runtime too.
func (m *rt_httpMux[H]) add(pattern string) {
	defer func() {
		if r := recover(); r != nil {
			why := rt_fmt.Sprint(r)
			for {
				before, after, found := rt_strings.Cut(why, " (registered at ")
				if !found {
					break
				}
				_, after, _ = rt_strings.Cut(after, ")")
				why = before + after
			}
			if rt_strings.HasPrefix(why, "pattern ") {
				panic(rt_strings.ReplaceAll(why, "pattern ", "route "))
			}
			panic("route " + rt_strconv.Quote(pattern) + ": " + rt_strings.TrimPrefix(why, "parsing "+rt_strconv.Quote(pattern)+": "))
		}
	}()
	m.mux.Handle(pattern, rt_httpRoute(len(m.handlers)))
}

// The route that takes a request, or the mux's own answer: 404, 405, or a
// redirection to the path without a // or with a / at its end.
func (m *rt_httpMux[H]) pick(r *rt_http.Request) (H, *rt_httpRecorder) {
	p := &rt_httpPicker{}
	m.mux.ServeHTTP(p, r)
	if p.picked != 0 {
		return m.handlers[p.picked-1], nil
	}
	if p.status >= 400 {
		p.body = []byte(rt_strconv.Itoa(p.status) + " " + rt_httpWhy(p.status) + "\n")
	}
	var none H
	return none, &p.rt_httpRecorder
}

func rt_httpWhy(status int) string {
	if status == 404 {
		return "page not found"
	}
	return rt_strings.ToLower(rt_http.StatusText(status))
}

// A request of the program's, or a part of it, as Go's. What a server gives
// is used as it is, unless the program changed it or a route took it already.
func rt_httpGoRequest(o *rt_httpOrigin, method, url string, host *rt_thunk[string]) (*rt_http.Request, error) {
	if o != nil && o.r.Method == method && o.r.RequestURI == url {
		return o.r.WithContext(o.r.Context()), nil
	}
	u, err := rt_url.Parse(url)
	if err != nil {
		return nil, err
	}
	at := u.Host
	if at == "" {
		at = host.force()
	}
	if u.Path == "" && u.Opaque == "" {
		u.Path = "/"
	}
	ctx := rt_context.Background()
	if o != nil {
		ctx = o.r.Context()
	}
	r := &rt_http.Request{Method: method, URL: u, Host: at, RequestURI: url, Proto: "HTTP/1.1", ProtoMajor: 1, ProtoMinor: 1, Header: rt_http.Header{}, Body: rt_http.NoBody}
	return r.WithContext(ctx), nil
}

// What found makes of the handler of the route that takes a request, or own
// of the mux's answer.
func rt_httpFind[H, A, P any](m *rt_httpMux[H], o *rt_httpOrigin, method, url string, host *rt_thunk[string], pair func(string, string) P, found func(H, *rt_httpOrigin) A, own func(rt_Int, List[P], string) A) A {
	w := &rt_httpRecorder{header: rt_http.Header{}}
	r, err := rt_httpGoRequest(o, method, url, host)
	if err != nil {
		rt_http.Error(w, "400 bad request", 400)
	} else if h, its := m.pick(r); its != nil {
		w = its
	} else {
		return found(h, &rt_httpOrigin{r, o})
	}
	return own(rt_Int(w.status), rt_httpHeaderList(w.header, "", pair), string(w.body))
}

// The part of the path that a route's {name} took. Go gives "" for a name
// the route does not have, which is a mistake in the program.
func rt_httpPathValue(name string, o *rt_httpOrigin) string {
	for at := o; at != nil; at = at.outer {
		if v := at.r.PathValue(name); v != "" || rt_strings.Contains(at.r.Pattern, "{"+name+"}") || rt_strings.Contains(at.r.Pattern, "{"+name+"...}") {
			return v
		}
	}
	if o == nil {
		panic("pathValue " + rt_strconv.Quote(name) + " of a request that no route took")
	}
	panic("pathValue " + rt_strconv.Quote(name) + ": the route " + rt_strconv.Quote(o.r.Pattern) + " has no {" + name + "}")
}

var rt_httpMissing = rt_errors.New("missing")

func rt_httpRemote(o *rt_httpOrigin) (string, error) {
	if o == nil || o.r.RemoteAddr == "" {
		return "", rt_httpMissing
	}
	return o.r.RemoteAddr, nil
}

// The path of a url, decoded, and its query as it is.
func rt_httpPath(url string) string {
	u, err := rt_url.Parse(url)
	if err != nil {
		return ""
	}
	return u.Path
}

func rt_httpQuery(url string) string {
	url, _, _ = rt_strings.Cut(url, "#")
	_, q, _ := rt_strings.Cut(url, "?")
	return q
}

// The names and values of a query, in its order: what is not well written is
// left out, as Go does.
func rt_httpPairs(q string) rt_iter.Seq2[string, string] {
	return func(yield func(string, string) bool) {
		for part := range rt_strings.SplitSeq(q, "&") {
			n, v, _ := rt_strings.Cut(part, "=")
			name, err1 := rt_url.QueryUnescape(n)
			value, err2 := rt_url.QueryUnescape(v)
			if part != "" && err1 == nil && err2 == nil && !rt_strings.Contains(part, ";") && !yield(name, value) {
				return
			}
		}
	}
}

func rt_httpPairList[P any](q string, pair func(string, string) P) List[P] {
	var ps []P
	for n, v := range rt_httpPairs(q) {
		ps = append(ps, pair(n, v))
	}
	return rt_listOf(ps, rt_nilTail[P]())
}

func rt_httpPairNamed(name, q string) (string, error) {
	for n, v := range rt_httpPairs(q) {
		if n == name {
			return v, nil
		}
	}
	return "", rt_httpMissing
}

// The field of a form, sent in either of the two ways browsers have.
func rt_httpFormValue(name, contentType, body string) (string, error) {
	if kind, _, _ := rt_mime.ParseMediaType(contentType); kind == "application/x-www-form-urlencoded" {
		return rt_httpPairNamed(name, body)
	}
	p := rt_httpFormPart(name, false, contentType, body)
	if p == nil {
		return "", rt_httpMissing
	}
	b, err := rt_io.ReadAll(p)
	return rt_httpText(b), err
}

func rt_httpFormFile[R any](name, contentType, body string, mk func(string, []byte) R) (R, error) {
	var none R
	p := rt_httpFormPart(name, true, contentType, body)
	if p == nil {
		return none, rt_httpMissing
	}
	b, err := rt_io.ReadAll(p)
	if err != nil {
		return none, err
	}
	return mk(p.FileName(), b), nil
}

func rt_httpFormPart(name string, file bool, contentType, body string) *rt_multipart.Part {
	kind, params, err := rt_mime.ParseMediaType(contentType)
	if err != nil || kind != "multipart/form-data" || params["boundary"] == "" {
		return nil
	}
	parts := rt_multipart.NewReader(rt_strings.NewReader(body), params["boundary"])
	for {
		p, err := parts.NextPart()
		if err != nil {
			return nil
		}
		if p.FormName() == name && (p.FileName() != "") == file {
			return p
		}
	}
}

// A cookie holds any text: what cannot be in one is written %20, as
// JavaScript's encodeURIComponent does.
func rt_httpCookie(name, line string) (string, error) {
	for part := range rt_strings.SplitSeq(line, ";") {
		n, v, found := rt_strings.Cut(rt_strings.TrimSpace(part), "=")
		if !found || n != name {
			continue
		}
		if len(v) > 1 && v[0] == '"' && v[len(v)-1] == '"' {
			v = v[1 : len(v)-1]
		}
		if d, err := rt_url.PathUnescape(v); err == nil {
			v = d
		}
		return v, nil
	}
	return "", rt_httpMissing
}

func rt_httpSetCookie(name, value, path string, maxAge rt_Int, aged, secure, httpOnly bool, sameSite rt_Int) string {
	if !rt_httpIsToken(name) {
		panic("not the name of a cookie: " + rt_showString(name))
	}
	c := &rt_http.Cookie{Name: name, Value: rt_httpEscape(value, " \",;\\%"), Path: path, Secure: secure, HttpOnly: httpOnly}
	if aged {
		// Go's 0 is no limit, and -1 is Max-Age=0
		c.MaxAge = int(maxAge)
		if maxAge <= 0 {
			c.MaxAge = -1
		}
	}
	c.SameSite = []rt_http.SameSite{rt_http.SameSiteLaxMode, rt_http.SameSiteStrictMode, rt_http.SameSiteNoneMode}[sameSite]
	return c.String()
}

// Each byte that is not printable ASCII, or is one of these, as %XX.
func rt_httpEscape(s, these string) string {
	var sb rt_strings.Builder
	for i := range len(s) {
		if c := s[i]; c <= ' ' || c >= 0x7f || rt_strings.IndexByte(these, c) >= 0 {
			rt_fmt.Fprintf(&sb, "%%%02X", c)
		} else {
			sb.WriteByte(c)
		}
	}
	return sb.String()
}

func rt_httpLocation(url string) string { return rt_httpEscape(url, "") }

// The lines of one of the events a browser's EventSource reads.
func rt_httpEvent(data string) string {
	return "data: " + rt_httpEventLines.Replace(data) + "\n\n"
}

var rt_httpEventLines = rt_strings.NewReplacer("\r\n", "\ndata: ", "\r", "\ndata: ", "\n", "\ndata: ")

// --- one request ---

func (e *rt_httpExchange) Header() rt_http.Header { return e.w.Header() }

func (e *rt_httpExchange) WriteHeader(status int) {
	if e.status != 0 && status == 200 {
		status = e.status
	}
	e.started, e.sent = true, status
	e.extend()
	if e.compress && e.compressible(status) {
		e.zip = rt_httpZips.Get().(*rt_gzip.Writer)
		e.zip.Reset(e.w)
	}
	e.w.WriteHeader(status)
}

func (e *rt_httpExchange) Write(b []byte) (int, error) {
	e.extend()
	return e.to().Write(b)
}

// Where the body goes: to the client, or to be compressed first.
func (e *rt_httpExchange) to() rt_io.Writer {
	if e.zip != nil {
		return e.zip
	}
	return e.w
}

// What compresses is large (800 KB), so there are as many as answers at once.
var rt_httpZips = rt_sync.Pool{New: func() any {
	w, _ := rt_gzip.NewWriterLevel(nil, rt_httpZipLevel)
	return w
}}

const rt_httpZipLevel = 5

// Whether the answer that begins with this status goes compressed, whose
// headers then say so. One of events does not: it is many small ones, for as
// long as a page is open, and each would keep its own of the above.
func (e *rt_httpExchange) compressible(status int) bool {
	h := e.w.Header()
	kind, _, _ := rt_mime.ParseMediaType(h.Get("Content-Type"))
	switch {
	case status < 200, status == 204, status == 206, status == 304, !e.long, h.Get("Content-Encoding") != "", rt_strings.Contains(h.Get("Cache-Control"), "no-transform"), kind == "text/event-stream":
		return false
	case rt_strings.HasPrefix(kind, "text/"), rt_strings.HasSuffix(kind, "+json"), rt_strings.HasSuffix(kind, "+xml"):
	case rt_slices.Contains([]string{"application/json", "application/xml", "application/javascript", "application/wasm", "application/yaml"}, kind):
	default:
		return false
	}
	if n, err := rt_strconv.Atoi(h.Get("Content-Length")); err == nil && n < 1024 {
		return false
	}
	// also for who does not take it compressed, for a cache in between
	h.Add("Vary", "Accept-Encoding")
	if e.r.Method == "HEAD" || !rt_httpTakesGzip(e.r.Header) {
		return false
	}
	h.Set("Content-Encoding", "gzip")
	h.Del("Content-Length")
	h.Del("Accept-Ranges")
	if tag := h.Get("Etag"); tag != "" && !rt_strings.HasPrefix(tag, "W/") {
		h.Set("Etag", "W/"+tag) // the same content, in other bytes
	}
	return true
}

func rt_httpTakesGzip(h rt_http.Header) bool {
	for _, line := range h["Accept-Encoding"] {
		for part := range rt_strings.SplitSeq(line, ",") {
			name, q, _ := rt_strings.Cut(part, ";")
			if rt_strings.EqualFold(rt_strings.TrimSpace(name), "gzip") {
				_, n, _ := rt_strings.Cut(q, "=")
				weight, err := rt_strconv.ParseFloat(rt_strings.TrimSpace(n), 64)
				return err != nil || weight > 0
			}
		}
	}
	return false
}

// The end of what is compressed, of a handler that did what it had to.
func (e *rt_httpExchange) unzip() {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.zip != nil {
		e.extend()
		e.zip.Close()
		rt_httpZips.Put(e.zip)
		e.zip = nil
	}
}

// What sends a file calls this, for the system to copy it to the connection;
// in pieces, each of which has the whole time.
func (e *rt_httpExchange) ReadFrom(from rt_io.Reader) (n int64, err error) {
	l, ok := from.(*rt_io.LimitedReader)
	if e.zip != nil {
		// by Write, a piece at a time
		return rt_io.Copy(struct{ rt_io.Writer }{e}, from)
	}
	if !ok {
		e.extend()
		return rt_io.Copy(e.w, from)
	}
	for l.N > 0 && err == nil {
		e.extend()
		piece := &rt_io.LimitedReader{R: l.R, N: min(l.N, 1<<20)}
		var sent int64
		sent, err = rt_io.Copy(e.w, piece)
		n += sent
		l.N -= sent
		if sent == 0 {
			break
		}
	}
	return n, err
}

// Gives the client time to read what is about to be written.
func (e *rt_httpExchange) extend() {
	if e.slow <= 0 {
		return
	}
	if now := rt_time.Now(); e.until.Sub(now) < e.slow-e.slow/8 {
		e.until = now.Add(e.slow)
		rt_http.NewResponseController(e.w).SetWriteDeadline(e.until)
	}
}

func rt_httpRequest[P, R any](e *rt_httpExchange, pair func(string, string) P, mk func(string, string, *rt_thunk[List[P]], string, *rt_httpOrigin) R) R {
	r := e.r
	return mk(r.Method, r.RequestURI, rt_lazy(func() List[P] { return rt_httpHeaderList(r.Header, r.Host, pair) }), e.body, &rt_httpOrigin{r: r})
}

// Puts the status and the headers of an answer, and says whether a body goes
// after them.
func rt_httpStart[P any](e *rt_httpExchange, status rt_Int, headers List[P], name, value func(P) string) bool {
	rt_httpHead(e, status, headers, name, value)
	e.long = true
	e.WriteHeader(int(status))
	return e.r.Method != "HEAD" && status != 204 && status != 304
}

func rt_httpHead[P any](e *rt_httpExchange, status rt_Int, headers List[P], name, value func(P) string) {
	if status < 200 || status > 999 {
		panic("not the status of an answer: " + rt_strconv.Itoa(int(status)))
	}
	h := e.w.Header()
	rt_httpSetHeaders(h, headers, name, value)
	// or Go would guess it from what the body looks like
	if _, ok := h["Content-Type"]; !ok {
		h["Content-Type"] = nil
	}
}

func rt_httpSend[P any](e *rt_httpExchange, status rt_Int, headers List[P], name, value func(P) string, body string) {
	rt_httpHead(e, status, headers, name, value)
	// Go counts a short one by itself, and would send a long one in chunks
	if len(body) >= 2048 && status != 204 && status != 304 {
		e.w.Header()["Content-Length"] = []string{rt_strconv.Itoa(len(body))}
	}
	e.long = len(body) >= 1024
	e.WriteHeader(int(status))
	if body != "" && status != 204 && status != 304 {
		rt_io.WriteString(e.to(), body)
	}
}

// A stream's write and flush, which any thread may call: a chat writes to a
// client from the request of another. When the client went away, a thread of
// its own request is cancelled, as where it waits, and for any other it is
// a failure (rt_left).
func rt_httpWrite(e *rt_httpExchange, s string) { e.put(s, false) }

func rt_httpFlush(e *rt_httpExchange) { e.put("", true) }

func (e *rt_httpExchange) put(s string, flush bool) {
	if why := e.tryPut(s, flush); why != "" {
		if ctx := e.r.Context(); ctx.Err() != nil {
			rt_stopUnder(ctx)
		}
		panic(rt_left{e, why})
	}
}

// Writes or flushes, and says why it could not.
func (e *rt_httpExchange) tryPut(s string, flush bool) string {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.left || !e.done && e.r.Context().Err() != nil {
		return "the client is gone"
	}
	if e.done {
		return "the answer has ended"
	}
	e.extend()
	var err error
	if flush {
		if e.zip != nil {
			err = e.zip.Flush()
		}
		if err == nil {
			err = rt_http.NewResponseController(e.w).Flush()
		}
	} else {
		_, err = rt_io.WriteString(e.to(), s)
	}
	if rt_errors.Is(err, rt_http.ErrContentLength) {
		panic(err.Error()) // a mistake in the program
	}
	if err != nil {
		e.left = true
		return "the client is gone"
	}
	return ""
}

// The handler has ended, however it did: from here on e.w is net/http's, which
// gives its buffer to another connection, and no thread that the handler left
// behind may touch it. A write in progress ends first, in the time that a
// client has to read it (extend).
func (e *rt_httpExchange) finish() {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.done = true
	if e.r.Context().Err() != nil {
		e.left = true
	}
}

// --- files ---

// A directory of the disk, or files of the program's.
type rt_httpFiles struct {
	dir  string
	in   map[string]*rt_httpEmbedded
	page string // instead of what is not there, if it is not "": see rt_httpOrPage
}

type rt_httpEmbedded struct {
	content string
	tag     func() string
}

func rt_httpDirectory(dir string) *rt_httpFiles { return &rt_httpFiles{dir: dir} }

func rt_httpEmbeddedFiles[P any](dir string, files List[P], name func(P) string, content func(P) []byte) *rt_httpFiles {
	f := &rt_httpFiles{in: map[string]*rt_httpEmbedded{}}
	dir = rt_strings.Trim(dir, "/")
	for l := files; l != nil; l = l.F1.force() {
		n, ok := name(l.F0), true
		if dir != "" && dir != "." {
			n, ok = rt_strings.CutPrefix(n, dir+"/")
		}
		if ok {
			s := rt_httpText(content(l.F0))
			f.in[n] = &rt_httpEmbedded{s, rt_sync.OnceValue(func() string {
				h := rt_sha256.Sum256([]byte(s))
				return `"` + rt_hex.EncodeToString(h[:16]) + `"`
			})}
		}
	}
	return f
}

func rt_httpOrPage(page string, files *rt_httpFiles) *rt_httpFiles {
	return &rt_httpFiles{files.dir, files.in, page}
}

func rt_httpSendFile[P any](e *rt_httpExchange, status rt_Int, headers List[P], nameOf, value func(P) string, files *rt_httpFiles, name string) {
	content, modified, tag, isDir := files.open(name)
	if content == nil && !isDir && files.page != "" && !rt_strings.Contains(name[rt_strings.LastIndexByte(name, '/')+1:], ".") {
		name = files.page
		content, modified, tag, isDir = files.open(name)
	}
	if closer, ok := content.(rt_io.Closer); ok {
		defer closer.Close()
	}
	if isDir {
		// as a directory's address ends in /, for the links in its page
		path, query, _ := rt_strings.Cut(e.r.RequestURI, "?")
		if query != "" {
			query = "?" + query
		}
		e.w.Header().Set("Location", rt_httpLocation(path[rt_strings.LastIndexByte(path, '/')+1:]+"/"+query))
		e.WriteHeader(301)
		return
	}
	if content == nil {
		rt_http.Error(e, "404 page not found", 404)
		return
	}
	rt_httpHead(e, status, headers, nameOf, value)
	h := e.w.Header()
	if h["Content-Type"] == nil {
		delete(h, "Content-Type")
	}
	if tag != "" && h["Etag"] == nil {
		h["Etag"] = []string{tag}
	}
	if name == "" || rt_strings.HasSuffix(name, "/") {
		name += "index.html"
	}
	r := e.r
	if status != 200 {
		// a page for an error is sent whole
		e.status = int(status)
		r = &rt_http.Request{Method: r.Method, Header: rt_http.Header{}}
	}
	e.long = true // or its Content-Length says so
	rt_http.ServeContent(e, r, name, modified, content)
}

// The file with that name, below the directory: never outside, whatever the
// name has in it, and not one whose name or directory starts with a dot
// (.git, .env). A directory's is its index.html.
func (f *rt_httpFiles) open(name string) (content rt_io.ReadSeeker, modified rt_time.Time, tag string, isDir bool) {
	name = rt_strings.TrimPrefix(name, "/")
	index := name == "" || rt_strings.HasSuffix(name, "/")
	if index {
		name += "index.html"
	}
	if !rt_fs.ValidPath(name) || rt_strings.ContainsAny(name, "\x00\\") {
		return
	}
	for part := range rt_strings.SplitSeq(name, "/") {
		if part[0] == '.' && part != ".well-known" {
			return
		}
	}
	if f.in != nil {
		if c := f.in[name]; c != nil {
			return rt_strings.NewReader(c.content), modified, c.tag(), false
		}
		return nil, modified, "", !index && f.in[name+"/index.html"] != nil
	}
	file, err := rt_os.OpenInRoot(f.dir, rt_filepath.FromSlash(name))
	if err != nil {
		if rt_errors.Is(err, rt_fs.ErrNotExist) || rt_errors.Is(err, rt_syscall.ENOTDIR) {
			return
		}
		panic(rt_fmt.Sprintf("cannot send %s: %v", rt_filepath.Join(f.dir, name), err))
	}
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() {
		file.Close()
		if err == nil && info.IsDir() && !index {
			if page, err := rt_os.OpenInRoot(f.dir, rt_filepath.FromSlash(name+"/index.html")); err == nil {
				page.Close()
				isDir = true
			}
		}
		return
	}
	if tag := rt_httpTagOf(rt_filepath.Join(f.dir, name), file, info); tag != "" {
		return file, modified, tag, false // and no date: see below
	}
	return file, info.ModTime(), "", false
}

// A file of the disk is known by its content too, and not by its date: who
// makes an image of a container may give all of them one date, of years ago,
// and a browser would then keep the file of the version before. It is read for
// that the first time, and when its date or its size are others. A larger one
// has only its date, as it takes longer to read than it is worth.
const rt_httpTagUpTo = 64 << 20

type rt_httpTagged struct {
	size     int64
	modified rt_time.Time
	tag      string
}

var rt_httpTags = struct {
	rt_sync.Mutex
	of map[string]rt_httpTagged
}{of: map[string]rt_httpTagged{}}

func rt_httpTagOf(path string, file *rt_os.File, info rt_fs.FileInfo) string {
	if info.Size() > rt_httpTagUpTo {
		return ""
	}
	rt_httpTags.Lock()
	t, ok := rt_httpTags.of[path]
	rt_httpTags.Unlock()
	if ok && t.size == info.Size() && t.modified.Equal(info.ModTime()) {
		return t.tag
	}
	h := rt_sha256.New()
	n, err := rt_io.Copy(h, file)
	if _, back := file.Seek(0, rt_io.SeekStart); err != nil || back != nil || n != info.Size() {
		return ""
	}
	t = rt_httpTagged{info.Size(), info.ModTime(), `"` + rt_hex.EncodeToString(h.Sum(nil)[:16]) + `"`}
	rt_httpTags.Lock()
	if len(rt_httpTags.of) >= 10000 {
		clear(rt_httpTags.of) // where people leave files there is no end of them
	}
	rt_httpTags.of[path] = t
	rt_httpTags.Unlock()
	return t.tag
}

// --- a request without a network ---

type rt_httpRecorder struct {
	header rt_http.Header
	status int
	body   []byte
}

func (w *rt_httpRecorder) Header() rt_http.Header {
	if w.header == nil {
		w.header = rt_http.Header{}
	}
	return w.header
}

func (w *rt_httpRecorder) WriteHeader(status int) {
	if w.status == 0 {
		w.status = status
	}
}

func (w *rt_httpRecorder) Write(b []byte) (int, error) {
	w.WriteHeader(200)
	w.body = append(w.body, b...)
	return len(b), nil
}

func (w *rt_httpRecorder) Flush() {}

func rt_httpRecord[P any](method, url string, headers List[P], name, value func(P) string) *rt_httpExchange {
	h := rt_http.Header{}
	rt_httpSetHeaders(h, headers, name, value)
	r, err := rt_httpGoRequest(nil, method, url, rt_ready(h.Get("Host")))
	if err != nil {
		r = &rt_http.Request{Method: method, RequestURI: url}
	}
	r.Header = h
	return &rt_httpExchange{w: &rt_httpRecorder{header: rt_http.Header{}}, r: r, stopping: rt_context.Background(), kept: rt_context.Background()}
}

func rt_httpRecorded[P, R any](e *rt_httpExchange, pair func(string, string) P, mk func(rt_Int, List[P], string) R) R {
	e.finish()
	w := e.w.(*rt_httpRecorder)
	if e.r.Method == "HEAD" {
		w.body = nil
	}
	for n, vs := range w.header {
		if vs == nil {
			delete(w.header, n)
		}
	}
	return mk(rt_Int(w.status), rt_httpHeaderList(w.header, "", pair), rt_httpText(w.body))
}

// --- the server ---

func rt_httpListen(address string) (rt_net.Listener, error) {
	l, err := rt_net.Listen("tcp", address)
	if err == nil {
		return l, nil
	}
	why := err.Error()
	switch {
	case rt_errors.Is(err, rt_syscall.EADDRINUSE):
		why = "the port is in use, by another program or by another copy of this one"
	case rt_errors.Is(err, rt_syscall.EACCES):
		why = "permission denied (a port below 1024 needs a privilege)"
	case !rt_strings.Contains(address, ":"):
		why = "an address is a host and a port, or only the port, as in \":8080\""
	}
	return nil, rt_fmt.Errorf("cannot listen on %s: %s", address, why)
}

func rt_httpFail(why string) { panic(why) }

// What a server does with every request.
type rt_httpServer struct {
	handle     func(*rt_httpExchange) IO[struct{}]
	failed     func(*rt_httpExchange) IO[struct{}] // answers when handle fails
	stopping   rt_context.Context
	base       rt_context.Context // ends when the requests left at the end are cancelled
	read, slow rt_time.Duration
	compress   bool
	running    rt_atomic.Int64
	leaving    rt_atomic.Bool // it was asked to stop, and goes on for a while
}

var rt_httpStopping = rt_errors.New("the server is stopping")

// Serves until the thread is cancelled or, with signals, until SIGINT or
// SIGTERM. Then it takes no more requests, and waits for those in progress
// so long as stop says; those left are cancelled, and have a second to clean up.
// A second signal ends the program at once, as it does in any other.
//
// After SIGTERM it goes on as before for so long as delay says, for a proxy to see that it is leaving (isStopping), and
// each answer tells that its connection is not to be used again: a proxy that keeps some open would send a request by one that is being closed, and not know if it was done.
func rt_httpServe(l rt_net.Listener, maxHeader, read, write, idle, stop, delay rt_Int, compress bool, cert, key string, signals bool, handle, failed func(*rt_httpExchange) IO[struct{}]) error {
	base, cancel := rt_context.WithCancel(rt_context.Background())
	defer cancel()
	stopping, begin := rt_context.WithCancelCause(base)
	s := &rt_httpServer{handle: handle, failed: failed, stopping: stopping, base: base, read: rt_httpMicros(read), slow: rt_httpMicros(write), compress: compress}
	server := &rt_http.Server{
		Handler:           s,
		ReadHeaderTimeout: s.read,
		IdleTimeout:       rt_httpMicros(idle),
		MaxHeaderBytes:    int(maxHeader),
		BaseContext:       func(rt_net.Listener) rt_context.Context { return base },
	}
	thread := rt_scoped(rt_context.Background())
	asked := make(chan rt_os.Signal, 1)
	if signals {
		rt_signal.Notify(asked, rt_os.Interrupt, rt_syscall.SIGTERM)
	}
	ended := make(chan error, 1)
	go func() {
		if cert != "" {
			ended <- server.ServeTLS(l, cert, key)
		} else {
			ended <- server.Serve(l)
		}
	}()
	var err error
	select {
	case err = <-ended:
	case <-thread.Done():
	case which := <-asked:
		rt_signal.Stop(asked)
		if which == rt_syscall.SIGTERM && delay > 0 {
			s.leaving.Store(true)
			select {
			case err = <-ended:
			case <-thread.Done():
			case <-rt_time.After(rt_httpMicros(delay)):
			}
		}
	}
	rt_signal.Stop(asked)
	begin(rt_httpStopping)
	limit, done := rt_context.WithTimeout(rt_context.Background(), rt_httpMicros(stop))
	defer done()
	if server.Shutdown(limit) != nil {
		cancel()
		server.Close()
		for range 100 {
			if s.running.Load() == 0 {
				break
			}
			rt_time.Sleep(10 * rt_time.Millisecond)
		}
	}
	l.Close()
	if err == nil {
		rt_stopIfEnded(thread)
	}
	return err
}

// Whether the server of a request was asked to stop.
func rt_httpIsStopping(o *rt_httpOrigin) bool {
	if o == nil {
		return false
	}
	if server, ok := o.r.Context().Value(rt_http.ServerContextKey).(*rt_http.Server); ok {
		if s, ok := server.Handler.(*rt_httpServer); ok {
			return s.leaving.Load() || s.stopping.Err() != nil
		}
	}
	return false
}

func rt_httpMicros(n rt_Int) rt_time.Duration { return rt_time.Duration(n) * rt_time.Microsecond }

func (s *rt_httpServer) ServeHTTP(w rt_http.ResponseWriter, r *rt_http.Request) {
	s.running.Add(1)
	defer s.running.Add(-1)
	if s.leaving.Load() {
		w.Header().Set("Connection", "close")
	}
	rt_httpHandle(s, &rt_httpExchange{w: w, r: r, stopping: s.stopping, kept: s.base, read: s.read, slow: s.slow, compress: s.compress})
}

// The goroutine is net/http's, one for each connection, and while it is here
// it is a thread: rt_startedByHago knows it by this function. It was started
// by the server's, whose context is not a request's.
func rt_httpHandle(s *rt_httpServer, e *rt_httpExchange) {
	rt_shield()
	defer rt_httpEnded(s, e)
	rt_run(s.handle(e))
}

// What became of a handler that did not end. A failure is an answer with the
// status 500, if none was begun, and its reason is only for who runs the
// server; the server goes on.
func rt_httpEnded(s *rt_httpServer, e *rt_httpExchange) {
	r := recover()
	if _, ok := r.(rt_exit); ok {
		rt_end(r)
	}
	if r == nil {
		e.unzip()
	}
	e.finish()
	if r == nil {
		return
	}
	ctx, why, doing := e.r.Context(), rt_fmt.Sprint(r), e.r.Method+" "+e.r.RequestURI
	left, gone := rt_leftOf(r)
	if gone && left.who != e {
		// the client that went away is another's
		if other, ok := left.who.(*rt_httpExchange); ok {
			doing += ", writing to the client of " + other.r.Method + " " + other.r.RequestURI
		}
		gone = false
	}
	if _, ok := r.(rt_cancelled); ok || gone || ctx.Err() != nil && why == rt_context.Cause(ctx).Error() {
		panic(rt_http.ErrAbortHandler) // which closes the connection, and says nothing
	}
	if e.stopping.Err() != nil && why == rt_httpStopping.Error() {
		return
	}
	rt_report(doing+": ", r)
	if e.started {
		panic(rt_http.ErrAbortHandler)
	}
	clear(e.w.Header())
	rt_run(s.failed(e))
	e.unzip()
}

var rt_httpAnswered = rt_errors.New("")

// The handler of the route that takes the request, whose body is read first:
// so a handler is given a whole request, a client that goes away is noticed
// whatever the handler does (Go looks for it only after the body), and there
// is one place for the limit. An error if no handler is given it: why, whose
// status is e.refused, or rt_httpAnswered if it was answered here.
func rt_httpTake[H any](m *rt_httpMux[H], e *rt_httpExchange, limit rt_Int) (H, error) {
	// the deadline stays if the body was not read whole, for what net/http
	// reads of it afterwards
	has, limited := e.r.Body != nil && e.r.Body != rt_http.NoBody, e.read > 0
	connection := rt_http.NewResponseController(e.w)
	if has && limited {
		connection.SetReadDeadline(rt_time.Now().Add(e.read))
	}
	h, its := m.pick(e.r)
	if its != nil {
		to := e.w.Header()
		for n, vs := range its.header {
			// those of the text of an error are not for who answers it otherwise
			if its.status < 400 || n != "Content-Type" && n != "X-Content-Type-Options" {
				to[n] = vs
			}
		}
		if its.status >= 400 {
			return h, e.refuse(its.status)
		}
		e.WriteHeader(its.status)
		e.Write(its.body)
		return h, rt_httpAnswered
	}
	if !has {
		return h, nil
	}
	status := 413
	if e.r.ContentLength <= int64(limit) {
		status = e.readBody(int(limit))
	}
	if status == 0 {
		if limited {
			connection.SetReadDeadline(rt_time.Time{})
		}
		return h, nil
	}
	e.w.Header().Set("Connection", "close")
	return h, e.refuse(status)
}

func (e *rt_httpExchange) refuse(status int) error {
	e.refused = status
	return rt_errors.New(rt_httpWhy(status))
}

// Reads the body, and gives 0, or the status that says why it could not.
func (e *rt_httpExchange) readBody(limit int) int {
	from := rt_http.MaxBytesReader(e.w, e.r.Body, int64(limit))
	// as long as the client says, but not before it has sent some of it
	b := make([]byte, 0, min(max(e.r.ContentLength, 0), 64<<10)+512)
	for {
		n, err := from.Read(b[len(b):cap(b)])
		b = b[:len(b)+n]
		if err == rt_io.EOF {
			e.body = rt_httpText(b)
			return 0
		}
		if err != nil {
			var long *rt_http.MaxBytesError
			switch {
			case rt_errors.As(err, &long):
				return 413
			case rt_errors.Is(err, rt_os.ErrDeadlineExceeded):
				return 408
			}
			return 400
		}
		if len(b) == cap(b) {
			b = append(b, 0)[:len(b)]
		}
	}
}

// A line about a request, for logged.
func rt_httpLog(method, url string, status rt_Int, start rt_time.Time) {
	rt_fmt.Fprintf(rt_os.Stderr, "%s %s %s %d %.1f ms\n", start.Format("2006-01-02 15:04:05"), method, url, status, float64(rt_time.Since(start).Microseconds())/1000)
}
