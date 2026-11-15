// pidigits — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Exact digits.
// Row algorithm: Machin in scaled big.Int arithmetic (see
// ../c/pidigits.c).
package main

import (
	"fmt"
	"math/big"
	"os"
	"strconv"
)

func arctanInv(scale *big.Int, x int64) *big.Int {
	term := new(big.Int).Quo(scale, big.NewInt(x))
	sum := new(big.Int)
	x2 := big.NewInt(x * x)
	negate := false
	for k := int64(1); term.Sign() != 0; k += 2 {
		add := new(big.Int).Quo(term, big.NewInt(k))
		if negate {
			sum.Sub(sum, add)
		} else {
			sum.Add(sum, add)
		}
		term.Quo(term, x2)
		negate = !negate
	}
	return sum
}

func main() {
	digits := 1000
	if len(os.Args) > 1 {
		digits, _ = strconv.Atoi(os.Args[1])
	}
	guard := 15
	scale := new(big.Int).Exp(big.NewInt(10), big.NewInt(int64(digits+guard-1)), nil)
	pi := new(big.Int).Mul(arctanInv(scale, 5), big.NewInt(16))
	pi.Sub(pi, new(big.Int).Mul(arctanInv(scale, 239), big.NewInt(4)))
	pi.Quo(pi, new(big.Int).Exp(big.NewInt(10), big.NewInt(int64(guard)), nil))
	s := pi.String()
	for i := 0; i < digits; i += 10 {
		take := 10
		if digits-i < take {
			take = digits - i
		}
		chunk := s[i : i+take]
		fmt.Printf("%-10s\t:%d\n", chunk, i+take)
	}
}
