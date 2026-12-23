package main

import (
	"fmt"
	"net/http"
	"os"
)

func main() {
	if len(os.Args) != 3 {
		fmt.Fprintln(os.Stderr, "usage: shop PORT EXCHANGE-URL")
		os.Exit(2)
	}
	if err := http.ListenAndServe("127.0.0.1:"+os.Args[1], newShop(os.Args[2])); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
