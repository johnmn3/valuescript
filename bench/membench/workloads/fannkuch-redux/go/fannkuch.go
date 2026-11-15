// fannkuch-redux — Track 1 (optional row). Variant:
// rules-faithful. The Benchmarks Game task per the C
// reference's spec: rotation-counter permutation order,
// prefix flips until the first element is 1, alternating
// checksum, maximum flips.
package main

import (
	"fmt"
	"os"
	"strconv"
)

func main() {
	n := 7
	if len(os.Args) > 1 {
		n, _ = strconv.Atoi(os.Args[1])
	}
	perm := make([]int, n)
	work := make([]int, n)
	count := make([]int, n)
	for i := range perm {
		perm[i] = i
	}
	checksum := 0
	maxflips := 0
	sign := 1
	for {
		first := perm[0]
		if first != 0 {
			copy(work, perm)
			flips := 0
			f := first
			for f != 0 {
				for lo, hi := 0, f; lo < hi; lo, hi = lo+1, hi-1 {
					work[lo], work[hi] = work[hi], work[lo]
				}
				flips++
				f = work[0]
			}
			checksum += sign * flips
			if flips > maxflips {
				maxflips = flips
			}
		}
		sign = -sign
		i := 1
		for {
			head := perm[0]
			for k := 0; k < i; k++ {
				perm[k] = perm[k+1]
			}
			perm[i] = head
			count[i]++
			if count[i] <= i {
				break
			}
			count[i] = 0
			i++
			if i >= n {
				fmt.Printf("checksum = %d\n", checksum)
				fmt.Printf("Pfannkuchen(%d) = %d\n", n, maxflips)
				return
			}
		}
	}
}
