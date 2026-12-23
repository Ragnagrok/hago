package main

import (
	"fmt"
	"net/http"
)

type bank struct{}

func newBank() *bank { return &bank{} }

func (b *bank) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.WriteHeader(http.StatusNotFound)
	fmt.Fprint(w, "not found")
}
