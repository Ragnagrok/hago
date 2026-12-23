// A reference shop for the judge: one lock for the state, never held while the exchange is asked.
package main

import (
	"fmt"
	"io"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

type order struct {
	acct, sku  string
	qty, total int64
	cancelled  bool
}

type quote struct {
	price int64
	at    time.Time
	wait  chan struct{} // closed when the call in flight ends
	ok    bool
}

type shop struct {
	mu                                 sync.Mutex
	bal, stock                         map[string]int64
	orders                             []*order
	made, refused, down, cancelled, nc int
	quotes                             map[string]*quote
	stage2                             bool
	exchange                           string
	client                             *http.Client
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

func num(s string, min, max int64) (int64, bool) {
	if s == "" || len(s) > 13 {
		return 0, false
	}
	for _, c := range s {
		if c < '0' || c > '9' {
			return 0, false
		}
	}
	n, err := strconv.ParseInt(s, 10, 64)
	return n, err == nil && n >= min && n <= max
}

func say(w http.ResponseWriter, st int, s string) { w.WriteHeader(st); fmt.Fprint(w, s) }

func (s *shop) ask(sku string) (int64, bool) {
	r, err := s.client.Get(s.exchange + "/price/" + sku)
	if err != nil {
		return 0, false
	}
	defer r.Body.Close()
	b, _ := io.ReadAll(r.Body)
	p, ok := num(strings.TrimSpace(string(b)), 0, 1<<62)
	if r.StatusCode != 200 || !ok {
		return 0, false
	}
	return p, true
}

func (s *shop) price(sku string) (int64, bool) {
	if !s.stage2 {
		s.mu.Lock()
		s.nc++
		s.mu.Unlock()
		return s.ask(sku)
	}
	s.mu.Lock()
	q := s.quotes[sku]
	if q != nil && q.wait == nil && q.ok && time.Since(q.at) < 500*time.Millisecond {
		s.mu.Unlock()
		return q.price, true
	}
	if q != nil && q.wait != nil {
		w := q.wait
		s.mu.Unlock()
		<-w
		s.mu.Lock()
		defer s.mu.Unlock()
		return q.price, q.ok
	}
	q = &quote{wait: make(chan struct{})}
	s.quotes[sku] = q
	s.nc++
	s.mu.Unlock()
	p, ok := s.ask(sku)
	s.mu.Lock()
	q.price, q.ok, q.at = p, ok, time.Now()
	close(q.wait)
	q.wait = nil
	if !ok {
		delete(s.quotes, sku)
	}
	s.mu.Unlock()
	return p, ok
}

func (s *shop) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	p := strings.Split(strings.TrimPrefix(r.URL.Path, "/"), "/")
	q := r.URL.Query()
	switch {
	case r.Method == "PUT" && len(p) == 2 && (p[0] == "accounts" || p[0] == "items"):
		n, ok := num(q.Get(map[string]string{"accounts": "balance", "items": "stock"}[p[0]]), 0, 1000000000000)
		m := map[string]map[string]int64{"accounts": s.bal, "items": s.stock}[p[0]]
		s.mu.Lock()
		defer s.mu.Unlock()
		if _, there := m[p[1]]; !okID(p[1]) {
			say(w, 400, "bad id")
		} else if !ok {
			say(w, 400, "bad amount")
		} else if there {
			say(w, 409, "exists")
		} else {
			m[p[1]] = n
			say(w, 201, "created")
		}
	case r.Method == "GET" && len(p) == 2 && (p[0] == "accounts" || p[0] == "items"):
		m := map[string]map[string]int64{"accounts": s.bal, "items": s.stock}[p[0]]
		s.mu.Lock()
		defer s.mu.Unlock()
		if v, ok := m[p[1]]; ok {
			say(w, 200, fmt.Sprint(v))
		} else if p[0] == "accounts" {
			say(w, 404, "no account")
		} else {
			say(w, 404, "no item")
		}
	case r.Method == "POST" && len(p) == 1 && p[0] == "orders":
		a, sku := q.Get("account"), q.Get("item")
		n, okN := num(q.Get("qty"), 1, 1000000)
		s.mu.Lock()
		_, ta := s.bal[a]
		_, ti := s.stock[sku]
		s.mu.Unlock()
		switch {
		case !okID(a) || !okID(sku):
			say(w, 400, "bad id")
			return
		case !okN:
			say(w, 400, "bad amount")
			return
		case !ta:
			say(w, 404, "no account")
			return
		case !ti:
			say(w, 404, "no item")
			return
		}
		price, ok := s.price(sku)
		s.mu.Lock()
		defer s.mu.Unlock()
		switch {
		case !ok:
			s.down++
			say(w, 502, "exchange down")
		case s.stock[sku] < n:
			s.refused++
			say(w, 409, "no stock")
		case s.bal[a] < price*n:
			s.refused++
			say(w, 409, "insufficient")
		default:
			s.stock[sku] -= n
			s.bal[a] -= price * n
			s.orders = append(s.orders, &order{a, sku, n, price * n, false})
			s.made++
			say(w, 201, fmt.Sprintf("%d %d", len(s.orders), price*n))
		}
	case s.stage2 && len(p) == 2 && p[0] == "orders" && (r.Method == "GET" || r.Method == "DELETE"):
		s.mu.Lock()
		defer s.mu.Unlock()
		i, ok := num(p[1], 1, int64(len(s.orders)))
		if !ok {
			say(w, 404, "no order")
			return
		}
		o := s.orders[i-1]
		if r.Method == "GET" {
			t := fmt.Sprintf("%s %s %d %d", o.acct, o.sku, o.qty, o.total)
			if o.cancelled {
				t += " cancelled"
			}
			say(w, 200, t)
		} else if o.cancelled {
			say(w, 410, "cancelled")
		} else {
			o.cancelled = true
			s.stock[o.sku] += o.qty
			s.bal[o.acct] += o.total
			s.cancelled++
			say(w, 200, "ok")
		}
	case r.Method == "GET" && r.URL.Path == "/stats":
		s.mu.Lock()
		defer s.mu.Unlock()
		t := fmt.Sprintf("orders %d refused %d down %d", s.made, s.refused, s.down)
		if s.stage2 {
			t += fmt.Sprintf(" cancelled %d calls %d", s.cancelled, s.nc)
		}
		say(w, 200, t)
	default:
		say(w, 404, "not found")
	}
}

func main() {
	s := &shop{bal: map[string]int64{}, stock: map[string]int64{}, quotes: map[string]*quote{},
		stage2: os.Getenv("STAGE") != "1", exchange: os.Args[2], client: &http.Client{Timeout: 2 * time.Second}}
	http.ListenAndServe("127.0.0.1:"+os.Args[1], s)
}
