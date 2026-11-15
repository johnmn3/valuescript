// sawtooth-churn — Lane C Track 3 port. Variant: rules-faithful
// (to the parameter card in ../README.md, also published in the lane
// STATUS 2026-10-25).
//
// One shared xorshift32 stream; draw order per object: size, payload,
// keep (k mod 16 < 3). Each round's kept objects form the retained
// structure; the previous round's is dropped whole (unreferenced)
// after the new one is built and checksummed. Default GC, untuned.
package main

import (
	"fmt"
	"os"
	"strconv"
)

var rngState uint32

func nextU32() uint32 {
	rngState ^= rngState << 13
	rngState ^= rngState >> 17
	rngState ^= rngState << 5
	return rngState
}

func main() {
	rounds := int64(24)
	burst := int64(200000)
	if len(os.Args) > 1 {
		if v, err := strconv.ParseInt(os.Args[1], 10, 64); err == nil {
			rounds = v
		}
	}
	if len(os.Args) > 2 {
		if v, err := strconv.ParseInt(os.Args[2], 10, 64); err == nil {
			burst = v
		}
	}
	rngState = 0x9E3779B9

	var prev [][]uint32

	for r := int64(0); r < rounds; r++ {
		var retained [][]uint32
		var totalWords int64
		for i := int64(0); i < burst; i++ {
			u := nextU32()
			c := u % 100
			var words uint32
			if c < 70 {
				words = 2 + ((u >> 8) % 3)
			} else if c < 95 {
				words = 8 + ((u >> 8) % 24)
			} else {
				words = 64 + ((u >> 8) % 64)
			}
			payload := make([]uint32, words)
			for j := range payload {
				payload[j] = nextU32()
			}
			k := nextU32()
			if (k & 15) < 3 { // k mod 16 < 3
				retained = append(retained, payload)
				totalWords += int64(words)
			}
		}
		h := uint32(2166136261)
		for _, obj := range retained {
			for _, w := range obj {
				h ^= w
				h *= 16777619
			}
		}
		fmt.Printf("round %d retained %d words %d checksum %08x\n",
			r, len(retained), totalWords, h)
		prev = retained // previous round's structure drops here, whole
	}
	_ = prev // the final round's retained slice stays live to end of main
	fmt.Printf("done rounds=%d objects=%d\n", rounds, rounds*burst)
}
