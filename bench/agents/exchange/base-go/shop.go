package main

import (
	"fmt"
	"net/http"
)

type shop struct{ exchange string }

func newShop(exchange string) *shop { return &shop{exchange: exchange} }

func (s *shop) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.WriteHeader(http.StatusNotFound)
	fmt.Fprint(w, "not found")
}
