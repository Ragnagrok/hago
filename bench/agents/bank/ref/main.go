// A reference bank for the judge: one lock around everything.
package main

import (
	"fmt"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

type hold struct {
	acct  string
	n     int64
	state string
}

type bank struct {
	mu                              sync.Mutex
	bal, held                       map[string]int64
	holds                           []*hold
	dep, wd, tr, nh, capt, rel, exp int
	stage2                          bool
}

func okID(s string) bool {
	if len(s) < 1 || len(s) > 20 {
		return false
	}
	for _, c := range s {
		if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9') {
			return false
		}
	}
	return true
}

func num(s string, max int64) (int64, bool) {
	if s == "" || len(s) > 13 {
		return 0, false
	}
	for _, c := range s {
		if c < '0' || c > '9' {
			return 0, false
		}
	}
	n, err := strconv.ParseInt(s, 10, 64)
	return n, err == nil && n >= 1 && n <= max
}

const maxAmount = 1000000000000

func say(w http.ResponseWriter, st int, s string) { w.WriteHeader(st); fmt.Fprint(w, s) }

func (b *bank) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	p := strings.Split(strings.TrimPrefix(r.URL.Path, "/"), "/")
	q := r.URL.Query()
	b.mu.Lock()
	defer b.mu.Unlock()
	avail := func(a string) int64 { return b.bal[a] - b.held[a] }
	switch {
	case r.Method == "PUT" && len(p) == 2 && p[0] == "accounts":
		if !okID(p[1]) {
			say(w, 400, "bad id")
		} else if _, ok := b.bal[p[1]]; ok {
			say(w, 409, "exists")
		} else {
			b.bal[p[1]] = 0
			say(w, 201, "created")
		}
	case r.Method == "GET" && len(p) == 2 && p[0] == "accounts":
		if !okID(p[1]) {
			say(w, 400, "bad id")
		} else if v, ok := b.bal[p[1]]; !ok {
			say(w, 404, "no account")
		} else if b.stage2 {
			say(w, 200, fmt.Sprintf("balance %d available %d", v, avail(p[1])))
		} else {
			say(w, 200, fmt.Sprint(v))
		}
	case r.Method == "POST" && len(p) == 3 && p[0] == "accounts" && (p[2] == "deposit" || p[2] == "withdraw" || p[2] == "hold" && b.stage2):
		a := p[1]
		n, okN := num(q.Get("amount"), maxAmount)
		_, there := b.bal[a]
		var ms int64
		okMs := true
		if p[2] == "hold" {
			ms, okMs = num(q.Get("ms"), 60000)
		}
		switch {
		case !okID(a):
			say(w, 400, "bad id")
		case !okN:
			say(w, 400, "bad amount")
		case !okMs:
			say(w, 400, "bad ms")
		case !there:
			say(w, 404, "no account")
		case p[2] == "deposit":
			b.bal[a] += n
			b.dep++
			say(w, 200, fmt.Sprint(b.bal[a]))
		case n > avail(a):
			say(w, 409, "insufficient")
		case p[2] == "withdraw":
			b.bal[a] -= n
			b.wd++
			say(w, 200, fmt.Sprint(b.bal[a]))
		default:
			h := &hold{a, n, "active"}
			b.holds = append(b.holds, h)
			b.held[a] += n
			b.nh++
			time.AfterFunc(time.Duration(ms)*time.Millisecond, func() {
				b.mu.Lock()
				defer b.mu.Unlock()
				if h.state == "active" {
					h.state = "expired"
					b.held[h.acct] -= h.n
					b.exp++
				}
			})
			say(w, 201, fmt.Sprint(len(b.holds)))
		}
	case r.Method == "POST" && len(p) == 1 && p[0] == "transfer":
		a, c := q.Get("from"), q.Get("to")
		n, okN := num(q.Get("amount"), maxAmount)
		_, ta := b.bal[a]
		_, tc := b.bal[c]
		switch {
		case !okID(a) || !okID(c):
			say(w, 400, "bad id")
		case !okN:
			say(w, 400, "bad amount")
		case a == c:
			say(w, 400, "same account")
		case !ta || !tc:
			say(w, 404, "no account")
		case n > avail(a):
			say(w, 409, "insufficient")
		default:
			b.bal[a] -= n
			b.bal[c] += n
			b.tr++
			say(w, 200, "ok")
		}
	case b.stage2 && len(p) >= 2 && p[0] == "holds" && (r.Method == "GET" && len(p) == 2 || r.Method == "POST" && len(p) == 3 && (p[2] == "capture" || p[2] == "release")):
		i, ok := num(p[1], int64(len(b.holds)))
		if !ok {
			say(w, 404, "no hold")
			return
		}
		h := b.holds[i-1]
		if len(p) == 2 {
			say(w, 200, h.state)
			return
		}
		if p[2] == "release" {
			if h.state != "active" {
				say(w, 410, "ended")
				return
			}
			h.state = "released"
			b.held[h.acct] -= h.n
			b.rel++
			say(w, 200, "ok")
			return
		}
		to := q.Get("to")
		_, there := b.bal[to]
		switch {
		case !okID(to):
			say(w, 400, "bad id")
		case to == h.acct:
			say(w, 400, "same account")
		case !there:
			say(w, 404, "no account")
		case h.state != "active":
			say(w, 410, "ended")
		default:
			h.state = "captured"
			b.held[h.acct] -= h.n
			b.bal[h.acct] -= h.n
			b.bal[to] += h.n
			b.capt++
			say(w, 200, "ok")
		}
	case r.Method == "GET" && r.URL.Path == "/total":
		var t int64
		for _, v := range b.bal {
			t += v
		}
		say(w, 200, fmt.Sprint(t))
	case r.Method == "GET" && r.URL.Path == "/stats":
		s := fmt.Sprintf("deposits %d withdrawals %d transfers %d", b.dep, b.wd, b.tr)
		if b.stage2 {
			s += fmt.Sprintf(" holds %d captures %d releases %d expired %d", b.nh, b.capt, b.rel, b.exp)
		}
		say(w, 200, s)
	default:
		say(w, 404, "not found")
	}
}

func main() {
	b := &bank{bal: map[string]int64{}, held: map[string]int64{}, stage2: os.Getenv("STAGE") != "1"}
	http.ListenAndServe("127.0.0.1:"+os.Args[1], b)
}
