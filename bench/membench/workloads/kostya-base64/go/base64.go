// kostya-base64 — Track 2 port of vs/bench/kostya/base64.js.
// Variant: rules-faithful (see ../README.md). Codec: the standard
// library's encoding/base64.
package main

import (
	"encoding/base64"
	"fmt"
	"os"
	"strconv"
)

func xorshiftBytes(size int) []byte {
	buf := make([]byte, size)
	s := uint32(0x9E3779B9)
	for i := 0; i < size; i++ {
		s ^= s << 13
		s ^= s >> 17
		s ^= s << 5
		buf[i] = byte(s & 0xFF)
	}
	return buf
}

func fnv1a(p []byte) uint64 {
	h := uint64(14695981039346656037)
	for _, b := range p {
		h ^= uint64(b)
		h *= 1099511628211
	}
	return h
}

func main() {
	size := 131072
	if len(os.Args) > 1 {
		size, _ = strconv.Atoi(os.Args[1])
	}
	reps := 8192
	if len(os.Args) > 2 {
		reps, _ = strconv.Atoi(os.Args[2])
	}
	buf := xorshiftBytes(size)

	var sEncoded, sDecoded int
	var enc string
	var dec []byte
	for r := 0; r < reps; r++ {
		enc = base64.StdEncoding.EncodeToString(buf)
		sEncoded += len(enc)
		dec, _ = base64.StdEncoding.DecodeString(enc)
		sDecoded += len(dec)
	}

	fmt.Printf("sums %d %d\n", sEncoded, sDecoded)
	fmt.Printf("encoded %d %016x\n", len(enc), fnv1a([]byte(enc)))
	fmt.Printf("decoded %d %016x\n", len(dec), fnv1a(dec))
	fmt.Printf("input %016x\n", fnv1a(buf))
	fmt.Printf("head %.64s\n", enc)
	tail := enc
	if len(tail) > 16 {
		tail = tail[len(tail)-16:]
	}
	fmt.Printf("tail %s\n", tail)
}
