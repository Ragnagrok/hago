// Requests to an address that somebody else wrote, for Network.HTTP's
// sendOutside.
package main

import (
	rt_fmt "fmt"
	rt_net "net"
	rt_http "net/http"
	rt_netip "net/netip"
	rt_syscall "syscall"
	rt_time "time"
)

// --- runtime ---

const rt_httpOutsideUpTo = 10 << 20

// It is looked at where the connection is made, once the name is a number:
// before, a name may lead to one thing when it is looked at and to another
// when it is used, and a page may send to somewhere else. No proxy of the
// environment's, which would be who connects.
var rt_httpOutside = &rt_http.Client{Transport: &rt_http.Transport{
	DialContext: (&rt_net.Dialer{Timeout: 30 * rt_time.Second, Control: func(_, address string, _ rt_syscall.RawConn) error {
		to, err := rt_netip.ParseAddrPort(address)
		if err != nil || !rt_httpIsOutside(to.Addr()) {
			return rt_fmt.Errorf("%s is not an address of the internet", address)
		}
		return nil
	}}).DialContext,
	ForceAttemptHTTP2:   true,
	MaxIdleConns:        100,
	IdleConnTimeout:     90 * rt_time.Second,
	TLSHandshakeTimeout: 10 * rt_time.Second,
}}

// What is of a network of one's own, of the machine itself or of no one, by
// IANA's tables, and what has one of those inside.
var rt_httpInside = func() (all []rt_netip.Prefix) {
	for _, p := range []string{
		"0.0.0.0/8", "100.64.0.0/10", "192.0.0.0/24", "192.0.2.0/24", "192.88.99.0/24", "198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24", "240.0.0.0/4",
		"::/96", "64:ff9b::/96", "64:ff9b:1::/48", "100::/64", "2001::/23", "2001:db8::/32", "2002::/16", "3fff::/20", "5f00::/16", "fec0::/10",
	} {
		all = append(all, rt_netip.MustParsePrefix(p))
	}
	return
}()

func rt_httpIsOutside(a rt_netip.Addr) bool {
	a = a.Unmap().WithZone("")
	if !a.IsGlobalUnicast() || a.IsPrivate() {
		return false
	}
	for _, p := range rt_httpInside {
		if p.Contains(a) {
			return false
		}
	}
	return true
}

func rt_httpDoOutside[P, R any](method, url string, headers List[P], name, value func(P) string, body string, pair func(string, string) P, mk func(rt_Int, List[P], string) R) (R, error) {
	return rt_httpAsk(rt_httpOutside, rt_httpOutsideUpTo, method, url, headers, name, value, body, pair, mk)
}
