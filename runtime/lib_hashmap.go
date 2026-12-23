// Persistent hash maps, for Data.HashMap.Strict, and the hash of a text, for
// Data.Hashable. A program gets this part of the runtime only if it uses one
// of its functions; see runtime.go.
package main

import (
	rt_bits "math/bits"
)

// --- runtime ---

// A hash array mapped trie (Bagwell, 2001), with the entries of a node
// apart from the nodes below it and no node that could be an entry of the
// one above (Steindorfer and Vinju's CHAMP, 2015): two maps with the same
// keys have the same shape, whatever the order they were put in, but for
// keys with the same hash. A node has up to 32 places, one for each value of
// five bits of the hash; under the last ones, those with the same hash are
// a list. A nil map is empty.
type rt_HashMap[K, V any] struct {
	size int
	root *rt_hashNode[K, V]
}

type rt_hashNode[K, V any] struct {
	// which places have an entry, and which a node
	has, below uint32
	entries    []rt_hashEntry[K, V]
	nodes      []*rt_hashNode[K, V]
	// who may change it in place, while a map is being built, as in a
	// Data.Map (see rt_owner); nil for no one
	owner *rt_owner
}

type rt_hashEntry[K, V any] struct {
	hash uint64
	k    K
	v    V
}

const rt_hashBits = 64

func rt_hashMapSize[K, V any](m *rt_HashMap[K, V]) rt_Int {
	if m == nil {
		return 0
	}
	return rt_Int(m.size)
}

// The entry of a key, or nil.
func (m *rt_HashMap[K, V]) find(eq func(K, K) bool, hash uint64, k K) *rt_hashEntry[K, V] {
	if m == nil {
		return nil
	}
	n := m.root
	for shift := uint(0); shift < rt_hashBits; shift += 5 {
		bit := uint32(1) << (hash >> shift & 31)
		if n.has&bit != 0 {
			e := &n.entries[rt_bits.OnesCount32(n.has&(bit-1))]
			if e.hash == hash && eq(e.k, k) {
				return e
			}
			return nil
		}
		if n.below&bit == 0 {
			return nil
		}
		n = n.nodes[rt_bits.OnesCount32(n.below&(bit-1))]
	}
	for i := range n.entries {
		if eq(n.entries[i].k, k) {
			return &n.entries[i]
		}
	}
	return nil
}

func rt_hashMapFind[K, R, V any](eq func(K, K) bool, none R, some func(V) R, hash rt_Int, k K, m *rt_HashMap[K, V]) R {
	if e := m.find(eq, uint64(hash), k); e != nil {
		return some(e.v)
	}
	return none
}

func rt_hashMapMember[K, V any](eq func(K, K) bool, hash rt_Int, k K, m *rt_HashMap[K, V]) bool {
	return m.find(eq, uint64(hash), k) != nil
}

// The node itself if it is the owner's, or a copy that is. What the owner
// has it changes in place, so its copy shares neither slice with the node;
// with no owner each slice is copied when it changes.
func (n *rt_hashNode[K, V]) own(owner *rt_owner) *rt_hashNode[K, V] {
	if owner == nil {
		return &rt_hashNode[K, V]{n.has, n.below, n.entries, n.nodes, nil}
	}
	if n.owner == owner {
		return n
	}
	return &rt_hashNode[K, V]{n.has, n.below, append([]rt_hashEntry[K, V](nil), n.entries...), append([]*rt_hashNode[K, V](nil), n.nodes...), owner}
}

// A slice with one more, one changed or one less. What is there is changed
// only if it belongs to a node being built.
func rt_hashAdd[T any](mine bool, xs []T, i int, x T) []T {
	if mine {
		var last T
		xs = append(xs, last)
		copy(xs[i+1:], xs[i:])
		xs[i] = x
		return xs
	}
	ys := make([]T, len(xs)+1)
	copy(ys, xs[:i])
	ys[i] = x
	copy(ys[i+1:], xs[i:])
	return ys
}

func rt_hashSet[T any](mine bool, xs []T, i int, x T) []T {
	if !mine {
		xs = append(make([]T, 0, len(xs)), xs...)
	}
	xs[i] = x
	return xs
}

func rt_hashDrop[T any](mine bool, xs []T, i int) []T {
	if len(xs) == 1 {
		return nil
	}
	if mine {
		var none T
		copy(xs[i:], xs[i+1:])
		xs[len(xs)-1] = none
		return xs[:len(xs)-1]
	}
	ys := make([]T, len(xs)-1)
	copy(ys, xs[:i])
	copy(ys[i:], xs[i+1:])
	return ys
}

// With an entry: combined with the one there is, which f is given second, or
// in its place if there is no f. Whether there is one more is put in more.
func (n *rt_hashNode[K, V]) insert(owner *rt_owner, eq func(K, K) bool, f func(V, V) V, e rt_hashEntry[K, V], shift uint, more *bool) *rt_hashNode[K, V] {
	mine := owner != nil
	if shift >= rt_hashBits {
		c := n.own(owner)
		for i := range n.entries {
			if eq(n.entries[i].k, e.k) {
				if f != nil {
					e.v = f(e.v, n.entries[i].v)
				}
				c.entries = rt_hashSet(mine, c.entries, i, e)
				return c
			}
		}
		*more = true
		c.entries = rt_hashAdd(mine, c.entries, len(n.entries), e)
		return c
	}
	bit := uint32(1) << (e.hash >> shift & 31)
	i := rt_bits.OnesCount32(n.has & (bit - 1))
	j := rt_bits.OnesCount32(n.below & (bit - 1))
	switch {
	case n.below&bit != 0:
		old := n.nodes[j]
		sub := old.insert(owner, eq, f, e, shift+5, more)
		if sub == old {
			return n
		}
		c := n.own(owner)
		c.nodes = rt_hashSet(mine, c.nodes, j, sub)
		return c
	case n.has&bit == 0:
		*more = true
		c := n.own(owner)
		c.entries = rt_hashAdd(mine, c.entries, i, e)
		c.has |= bit
		return c
	case n.entries[i].hash == e.hash && eq(n.entries[i].k, e.k):
		if f != nil {
			e.v = f(e.v, n.entries[i].v)
		}
		c := n.own(owner)
		c.entries = rt_hashSet(mine, c.entries, i, e)
		return c
	}
	// two keys in one place, which goes to a node of its own
	*more = true
	sub := rt_hashPair(owner, n.entries[i], e, shift+5)
	c := n.own(owner)
	c.entries = rt_hashDrop(mine, c.entries, i)
	c.has &^= bit
	c.nodes = rt_hashAdd(mine, c.nodes, j, sub)
	c.below |= bit
	return c
}

// A node with two entries whose keys are not the same.
func rt_hashPair[K, V any](owner *rt_owner, a, b rt_hashEntry[K, V], shift uint) *rt_hashNode[K, V] {
	if shift >= rt_hashBits {
		return &rt_hashNode[K, V]{entries: []rt_hashEntry[K, V]{a, b}, owner: owner}
	}
	p, q := a.hash>>shift&31, b.hash>>shift&31
	if p == q {
		return &rt_hashNode[K, V]{below: 1 << p, nodes: []*rt_hashNode[K, V]{rt_hashPair(owner, a, b, shift+5)}, owner: owner}
	}
	if p > q {
		a, b = b, a
	}
	return &rt_hashNode[K, V]{has: 1<<p | 1<<q, entries: []rt_hashEntry[K, V]{a, b}, owner: owner}
}

// The map with another root: itself if it is the owner's, as its root is.
func (m *rt_HashMap[K, V]) with(owner *rt_owner, size int, root *rt_hashNode[K, V]) *rt_HashMap[K, V] {
	if owner != nil && root == m.root {
		m.size = size
		return m
	}
	return &rt_HashMap[K, V]{size, root}
}

func (m *rt_HashMap[K, V]) insert(owner *rt_owner, eq func(K, K) bool, f func(V, V) V, hash uint64, k K, v V) *rt_HashMap[K, V] {
	e := rt_hashEntry[K, V]{hash, k, v}
	if m == nil {
		return &rt_HashMap[K, V]{1, &rt_hashNode[K, V]{has: 1 << (hash & 31), entries: []rt_hashEntry[K, V]{e}, owner: owner}}
	}
	more := false
	root := m.root.insert(owner, eq, f, e, 0, &more)
	size := m.size
	if more {
		size++
	}
	return m.with(owner, size, root)
}

func rt_hashMapInsert[K, V any](owner *rt_owner, eq func(K, K) bool, hash func(K) rt_Int, k K, v V, m *rt_HashMap[K, V]) *rt_HashMap[K, V] {
	return m.insert(rt_activeOwner(owner), eq, nil, uint64(hash(k)), k, v)
}

func rt_hashMapInsertWith[K, V any](owner *rt_owner, eq func(K, K) bool, f func(V, V) V, hash func(K) rt_Int, k K, v V, m *rt_HashMap[K, V]) *rt_HashMap[K, V] {
	return m.insert(rt_activeOwner(owner), eq, f, uint64(hash(k)), k, v)
}

// The owner, if what it builds is still being built.
func rt_activeOwner(owner *rt_owner) *rt_owner {
	if rt_owns(owner, owner) {
		return owner
	}
	return nil
}

// Without a key, which is there. What is left may be a node with one entry
// alone, which its parent takes as its own.
func (n *rt_hashNode[K, V]) remove(owner *rt_owner, eq func(K, K) bool, hash uint64, k K, shift uint) *rt_hashNode[K, V] {
	mine := owner != nil
	c := n.own(owner)
	if shift >= rt_hashBits {
		for i := range c.entries {
			if eq(c.entries[i].k, k) {
				c.entries = rt_hashDrop(mine, c.entries, i)
				break
			}
		}
		return c
	}
	bit := uint32(1) << (hash >> shift & 31)
	i := rt_bits.OnesCount32(c.has & (bit - 1))
	if c.has&bit != 0 {
		c.has &^= bit
		c.entries = rt_hashDrop(mine, c.entries, i)
		return c
	}
	j := rt_bits.OnesCount32(c.below & (bit - 1))
	sub := c.nodes[j].remove(owner, eq, hash, k, shift+5)
	if len(sub.entries) == 1 && len(sub.nodes) == 0 {
		c.has |= bit
		c.entries = rt_hashAdd(mine, c.entries, i, sub.entries[0])
		c.below &^= bit
		c.nodes = rt_hashDrop(mine, c.nodes, j)
		return c
	}
	c.nodes = rt_hashSet(mine, c.nodes, j, sub)
	return c
}

func rt_hashMapDelete[K, V any](owner *rt_owner, eq func(K, K) bool, hash func(K) rt_Int, k K, m *rt_HashMap[K, V]) *rt_HashMap[K, V] {
	h := uint64(hash(k))
	if m.find(eq, h, k) == nil {
		return m
	}
	if m.size == 1 {
		return nil
	}
	owner = rt_activeOwner(owner)
	return m.with(owner, m.size-1, m.root.remove(owner, eq, h, k, 0))
}

// Every entry, in the order of the hashes, from the last to the first, as a
// list or a fold from the right is made.
func (n *rt_hashNode[K, V]) each(f func(*rt_hashEntry[K, V])) {
	for i := len(n.nodes) - 1; i >= 0; i-- {
		n.nodes[i].each(f)
	}
	for i := len(n.entries) - 1; i >= 0; i-- {
		f(&n.entries[i])
	}
}

func rt_hashMapFoldr[K, V, B any](f func(K, V, B) B, z B, m *rt_HashMap[K, V]) B {
	if m != nil {
		m.root.each(func(e *rt_hashEntry[K, V]) { z = f(e.k, e.v, z) })
	}
	return z
}

// The same keys, with other values.
func rt_hashMapMap[K, V, W any](f func(K, V) W, m *rt_HashMap[K, V]) *rt_HashMap[K, W] {
	if m == nil {
		return nil
	}
	return &rt_HashMap[K, W]{m.size, rt_hashNodeMap(f, m.root)}
}

func rt_hashNodeMap[K, V, W any](f func(K, V) W, n *rt_hashNode[K, V]) *rt_hashNode[K, W] {
	c := &rt_hashNode[K, W]{has: n.has, below: n.below}
	if len(n.entries) > 0 {
		c.entries = make([]rt_hashEntry[K, W], len(n.entries))
		for i, e := range n.entries {
			c.entries[i] = rt_hashEntry[K, W]{e.hash, e.k, f(e.k, e.v)}
		}
	}
	if len(n.nodes) > 0 {
		c.nodes = make([]*rt_hashNode[K, W], len(n.nodes))
		for i, sub := range n.nodes {
			c.nodes[i] = rt_hashNodeMap(f, sub)
		}
	}
	return c
}

// What f makes of each entry, for those it does not leave out.
func rt_hashMapSelect[K, V, M, W any](eq func(K, K) bool, f func(K, V) M, isJust func(M) bool, fromJust func(M) W, m *rt_HashMap[K, V]) *rt_HashMap[K, W] {
	if m == nil {
		return nil
	}
	var r *rt_HashMap[K, W]
	owner := rt_newOwner()
	defer rt_endOwner(owner)
	m.root.each(func(e *rt_hashEntry[K, V]) {
		if x := f(e.k, e.v); isJust(x) {
			r = r.insert(owner, eq, nil, e.hash, e.k, fromJust(x))
		}
	})
	return r
}

// Every entry of the first put in the second, combined with what is there.
func rt_hashMapUnionWith[K, V any](eq func(K, K) bool, f func(V, V) V, a, b *rt_HashMap[K, V]) *rt_HashMap[K, V] {
	if a == nil {
		return b
	}
	if b == nil {
		return a
	}
	into, from, g := b, a, f
	if a.size > b.size {
		into, from, g = a, b, func(x, y V) V { return f(y, x) }
	}
	owner := rt_newOwner()
	defer rt_endOwner(owner)
	from.root.each(func(e *rt_hashEntry[K, V]) { into = into.insert(owner, eq, g, e.hash, e.k, e.v) })
	return into
}

// From a list, combining the values of a key: f new old. The nodes are
// changed as it goes, since nothing else can see them.
func rt_hashMapFromList[K, V, P any](eq func(K, K) bool, hash func(K) rt_Int, f func(V, V) V, key func(P) K, value func(P) V, xs List[P]) *rt_HashMap[K, V] {
	var m *rt_HashMap[K, V]
	owner := rt_newOwner()
	defer rt_endOwner(owner)
	for ; xs != nil; xs = xs.F1.force() {
		k := key(xs.F0)
		m = m.insert(owner, eq, f, uint64(hash(k)), k, value(xs.F0))
	}
	return m
}

// The hash of a number: every bit of it changes about half of those of the
// result (the end of SplitMix64).
func rt_hashInt(salt, x rt_Int) rt_Int {
	z := uint64(x) ^ uint64(salt)*0x9e3779b97f4a7c15 + 0x9e3779b97f4a7c15
	z = (z ^ z>>30) * 0xbf58476d1ce4e5b9
	z = (z ^ z>>27) * 0x94d049bb133111eb
	return rt_Int(z ^ z>>31)
}

// The hash of a text, eight bytes at a time.
func rt_hashString(salt rt_Int, s string) rt_Int {
	h := uint64(salt)*0x9e3779b97f4a7c15 ^ uint64(len(s))
	mix := func(x uint64) {
		hi, lo := rt_bits.Mul64(h^x^0xa0761d6478bd642f, 0xe7037ed1a0b428db)
		h = hi ^ lo
	}
	for ; len(s) >= 8; s = s[8:] {
		mix(uint64(s[0]) | uint64(s[1])<<8 | uint64(s[2])<<16 | uint64(s[3])<<24 | uint64(s[4])<<32 | uint64(s[5])<<40 | uint64(s[6])<<48 | uint64(s[7])<<56)
	}
	if len(s) > 0 {
		var x uint64
		for i := 0; i < len(s); i++ {
			x |= uint64(s[i]) << (8 * i)
		}
		mix(x)
	}
	return rt_hashInt(0, rt_Int(h))
}
