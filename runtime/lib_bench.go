// What Test.Bench measures with. A program gets this part of the runtime
// only if it uses it; see runtime.go.
package main

import (
	rt_math "math"
	rt_reflect "reflect"
	rt_runtime "runtime"
	rt_slices "slices"
	rt_time "time"
)

// --- runtime ---

// Runs what is measured so many times.
type rt_Benchmark func(times int)

func rt_bench[A, B any](f func(A) B, x A) rt_Benchmark {
	wanted := rt_benchWanted[B]()
	return func(times int) {
		for range times {
			wanted(f(x))
		}
	}
}

func rt_benchIO[A any](f IO[A]) rt_Benchmark {
	wanted := rt_benchWanted[A]()
	return func(times int) {
		for range times {
			wanted(rt_run(f))
		}
	}
}

// The rest of a list is computed when something asks for it: a list, and
// those in it, or in a record or a Maybe, are gone through, so that what
// makes them is measured. What has none costs nothing more.
func rt_benchWanted[A any]() func(A) {
	t := rt_reflect.TypeFor[A]()
	if t.Kind() == rt_reflect.Func {
		panic("what is measured gives a function or an action, and nothing of it runs: give the function all it takes, and measure an action with benchIO")
	}
	if !rt_benchHasList(t, map[rt_reflect.Type]bool{}) {
		return func(A) {}
	}
	return func(v A) { rt_benchWalk(rt_reflect.ValueOf(v)) }
}

type rt_benchList interface{ rt_walk() }

func (c *Cons[T]) rt_walk() {
	deep := rt_benchHasList(rt_reflect.TypeFor[T](), map[rt_reflect.Type]bool{})
	for ; c != nil; c = c.F1.force() {
		if deep {
			rt_benchWalk(rt_reflect.ValueOf(c.F0))
		}
	}
}

func rt_benchHasList(t rt_reflect.Type, seen map[rt_reflect.Type]bool) bool {
	if seen[t] {
		return false
	}
	seen[t] = true
	if t.Implements(rt_reflect.TypeFor[rt_benchList]()) {
		return true
	}
	switch t.Kind() {
	case rt_reflect.Pointer, rt_reflect.Slice:
		return rt_benchHasList(t.Elem(), seen)
	case rt_reflect.Struct:
		for i := range t.NumField() {
			if t.Field(i).IsExported() && rt_benchHasList(t.Field(i).Type, seen) {
				return true
			}
		}
	}
	return false
}

func rt_benchWalk(v rt_reflect.Value) {
	if !rt_benchHasList(v.Type(), map[rt_reflect.Type]bool{}) {
		return
	}
	if l, ok := v.Interface().(rt_benchList); ok {
		l.rt_walk()
		return
	}
	switch v.Kind() {
	case rt_reflect.Pointer:
		if !v.IsNil() {
			rt_benchWalk(v.Elem())
		}
	case rt_reflect.Slice:
		for i := range v.Len() {
			rt_benchWalk(v.Index(i))
		}
	case rt_reflect.Struct:
		for i := range v.NumField() {
			if v.Type().Field(i).IsExported() {
				rt_benchWalk(v.Field(i))
			}
		}
	}
}

// The nanoseconds of one run, how far from that the middle half of the
// rounds goes (a part of it), and the bytes and allocations of one run. A
// round lasts a twentieth of a second at least; there are ten, or as many as
// fit in a second and a half, and three at least.
func rt_benchMeasure(b rt_Benchmark) []float64 {
	round := func(n int) float64 {
		start := rt_time.Now()
		b(n)
		return float64(rt_time.Since(start))
	}
	n, t := 1, round(1)
	for t < 50e6 && n < 1e9 {
		n = max(n+1, int(float64(n)*min(100, 60e6/max(t, 1))))
		t = round(n)
	}
	rounds := make([]float64, min(10, max(3, int(1.5e9/t))))
	rt_runtime.GC()
	// of the memory, the round with the least: in the others something else
	// that Go does now and then asked for some too
	bytes, pieces := rt_math.Inf(1), rt_math.Inf(1)
	var before, after rt_runtime.MemStats
	for i := range rounds {
		rt_runtime.ReadMemStats(&before)
		rounds[i] = round(n) / float64(n)
		rt_runtime.ReadMemStats(&after)
		bytes = min(bytes, float64(after.TotalAlloc-before.TotalAlloc)/float64(n))
		pieces = min(pieces, float64(after.Mallocs-before.Mallocs)/float64(n))
	}
	rt_slices.Sort(rounds)
	at := func(part float64) float64 { return rounds[int(rt_math.Round(part*float64(len(rounds)-1)))] }
	return []float64{at(0.5), (at(0.75) - at(0.25)) / 2 / at(0.5), rt_math.Round(bytes), rt_math.Round(pieces)}
}
