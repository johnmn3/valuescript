// The recognition fixture in Go: the C fixture's functions behind tinygo's //export, a heap buffer exported as
// alloc (no WIT, no wit-bindgen). Built by tinygo for wasm-unknown.
package main

import "unsafe"

var keep = map[uintptr][]byte{}

//export alloc
func alloc(n uint32) unsafe.Pointer {
	b := make([]byte, n+1)
	p := unsafe.Pointer(&b[0])
	keep[uintptr(p)] = b
	return p
}

//export dealloc
func dealloc(p unsafe.Pointer) { delete(keep, uintptr(p)) }

func cstr(p *byte) []byte {
	n := 0
	for *(*byte)(unsafe.Add(unsafe.Pointer(p), n)) != 0 {
		n++
	}
	return unsafe.Slice(p, n)
}

//export shout
func shout(s *byte) *byte {
	in := cstr(s)
	out := (*byte)(alloc(uint32(len(in))))
	o := unsafe.Slice(out, len(in)+1)
	for i, c := range in {
		if c >= 'a' && c <= 'z' {
			c -= 32
		}
		o[i] = c
	}
	o[len(in)] = 0
	return out
}

//export count_vowels
func countVowels(s *byte) int32 {
	k := int32(0)
	for _, c := range cstr(s) {
		switch c {
		case 'a', 'e', 'i', 'o', 'u':
			k++
		}
	}
	return k
}

//export sum_bytes
func sumBytes(p *byte, n int32) uint32 {
	t := uint32(0)
	for _, c := range unsafe.Slice(p, n) {
		t += uint32(c)
	}
	return t
}

//export fib
func fib(n uint32) uint64 {
	var a, b uint64 = 0, 1
	for i := uint32(0); i < n; i++ {
		a, b = b, a+b
	}
	return a
}

func main() {}
