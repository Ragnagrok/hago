// The weak memo table of Data.Memo, over Go's weak pointers. A program gets
// this part of the runtime only if it uses it; see runtime.go.
package main

import (
	rt_sync "sync"
	rt_weak "weak"
)

// --- runtime ---

// A result, behind a pointer of its own, which is what the table's weak
// pointer points at: a value has none, or one that other values share, or
// one the compiler may stop using when its type changes. The first field
// keeps a small result out of the blocks Go packs several small objects
// without pointers into, which are freed together.
type rt_Shared[T any] struct {
	_ *byte
	v T
}

func rt_getShared[T any](s *rt_Shared[T]) T { return s.v }

// f, remembering each result while something else holds it. The table keeps
// the keys and the weak pointers. Each time it has doubled, the entries
// whose result is gone are left out of a new one, so it never has more than
// twice the entries that were alive then, or 64; nothing runs in the
// background, so a program on one goroutine stays so.
//
// f runs without the lock, since it may ask for other keys: two threads
// that ask at once for one that is not there both compute it, and both get
// the result that was kept first.
func rt_memoWeak[K comparable, V any](f func(K) IO[V]) func(K) IO[*rt_Shared[V]] {
	var mu rt_sync.Mutex
	table := map[K]rt_weak.Pointer[rt_Shared[V]]{}
	limit := 64
	return func(k K) IO[*rt_Shared[V]] {
		return func() IOStep[*rt_Shared[V]] {
			mu.Lock()
			// the pointer of an entry that is not there is nil too
			s := table[k].Value()
			mu.Unlock()
			if s != nil {
				return rt_done(s)
			}
			s = &rt_Shared[V]{v: rt_run(f(k))}
			mu.Lock()
			defer mu.Unlock()
			if first := table[k].Value(); first != nil {
				return rt_done(first)
			}
			if len(table) >= limit {
				alive := map[K]rt_weak.Pointer[rt_Shared[V]]{}
				for k, p := range table {
					if p.Value() != nil {
						alive[k] = p
					}
				}
				table = alive
				limit = max(64, 2*len(alive))
			}
			table[k] = rt_weak.Make(s)
			return rt_done(s)
		}
	}
}
