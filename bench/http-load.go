// Asks a server for one path over and over, on so many connections for so
// many seconds, and prints how many answers it had in each, for bench/http.sh.
//
//	go run bench/http-load.go 127.0.0.1:8080 /hello 64 2
package main

import (
	"bufio"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"strconv"
	"sync"
	"sync/atomic"
	"time"
)

func main() {
	address, path := os.Args[1], os.Args[2]
	connections, _ := strconv.Atoi(os.Args[3])
	seconds, _ := strconv.ParseFloat(os.Args[4], 64)
	request := []byte("GET " + path + " HTTP/1.1\r\nHost: " + address + "\r\nUser-Agent: load\r\nAccept: */*\r\n\r\n")
	end := time.Now().Add(time.Duration(seconds * float64(time.Second)))
	var answers atomic.Int64
	var wg sync.WaitGroup
	for range connections {
		wg.Go(func() {
			c, err := net.Dial("tcp", address)
			if err != nil {
				log.Fatal(err)
			}
			defer c.Close()
			in := bufio.NewReader(c)
			for time.Now().Before(end) {
				c.Write(request)
				r, err := http.ReadResponse(in, nil)
				if err != nil || r.StatusCode != 200 {
					log.Fatal("no answer: ", err)
				}
				io.Copy(io.Discard, r.Body)
				answers.Add(1)
			}
		})
	}
	wg.Wait()
	fmt.Printf("%.0f\n", float64(answers.Load())/seconds)
}
