package main

import (
	"net/http/httptest"
	"testing"
)

func TestNotFound(t *testing.T) {
	w := httptest.NewRecorder()
	newShop("http://127.0.0.1:1").ServeHTTP(w, httptest.NewRequest("GET", "/nothing", nil))
	if w.Code != 404 || w.Body.String() != "not found" {
		t.Errorf("got %d %q", w.Code, w.Body.String())
	}
}
