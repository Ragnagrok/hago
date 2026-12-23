package main

import (
	"fmt"
	"net/http"
	"os"
)

func main() {
	if len(os.Args) != 2 {
		fmt.Fprintln(os.Stderr, "usage: bank PORT")
		os.Exit(2)
	}
	if err := http.ListenAndServe("127.0.0.1:"+os.Args[1], newBank()); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
