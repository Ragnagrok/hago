// A Go program that uses the package hago makes of Shop.hgo.
package main

import (
	"fmt"
	"strings"
	"sync"

	"example.com/uses/shop"
)

// What a call that fails panics with.
func failure(f func()) (err error) {
	defer func() { err, _ = recover().(error) }()
	f()
	return nil
}

func main() {
	fmt.Println(shop.Total(3, "pear"), shop.Version(), string(shop.Initial("ñu")), shop.Big(25))
	fmt.Println(shop.Price("apple"))
	fmt.Println(shop.Price("fig"))
	fmt.Println(shop.Parse("1 2 3"))
	fmt.Println(shop.Parse("1 x"))
	fmt.Println(shop.Check(1), shop.Check(0))
	fmt.Println(shop.Halves([]int{1, 2, 3, 4, 5}))
	fmt.Println(shop.Shout([]byte("bytes")), shop.Sum([]uint8{1, 2, 255}), shop.Added([]int{4, 5}))
	shop.Greet("Go")
	err := failure(func() { shop.First(nil) })
	fmt.Println(strings.HasPrefix(err.Error(), "an empty list (at "), strings.Contains(err.Error(), "Shop.hgo:"))

	var all sync.WaitGroup
	squares := make([][]int, 4)
	for i := range squares {
		all.Go(func() {
			squares[i] = shop.Squares([]int{i, i + 1})
			if failure(func() { shop.First(nil) }) == nil {
				fmt.Println("no failure in a goroutine")
			}
		})
	}
	all.Wait()
	fmt.Println(squares)
}
