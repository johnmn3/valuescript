// spectral-norm — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Float protocol:
// same operations, same order as the C reference.
package main

import (
	"fmt"
	"math"
	"os"
	"strconv"
)

func a(i, j int) float64 {
	ij := i + j
	return 1.0 / float64((ij*(ij+1))/2+i+1)
}

func multiplyAv(v, out []float64) {
	n := len(v)
	for i := 0; i < n; i++ {
		sum := 0.0
		for j := 0; j < n; j++ {
			sum += a(i, j) * v[j]
		}
		out[i] = sum
	}
}

func multiplyAtv(v, out []float64) {
	n := len(v)
	for i := 0; i < n; i++ {
		sum := 0.0
		for j := 0; j < n; j++ {
			sum += a(j, i) * v[j]
		}
		out[i] = sum
	}
}

func multiplyAtaV(v, out, tmp []float64) {
	multiplyAv(v, tmp)
	multiplyAtv(tmp, out)
}

func main() {
	n := 5500
	if len(os.Args) > 1 {
		n, _ = strconv.Atoi(os.Args[1])
	}
	u := make([]float64, n)
	v := make([]float64, n)
	tmp := make([]float64, n)
	for i := range u {
		u[i] = 1.0
	}
	for it := 0; it < 10; it++ {
		multiplyAtaV(u, v, tmp)
		multiplyAtaV(v, u, tmp)
	}
	uv, vv := 0.0, 0.0
	for i := 0; i < n; i++ {
		uv += u[i] * v[i]
		vv += v[i] * v[i]
	}
	fmt.Printf("%.9f\n", math.Sqrt(uv/vv))
}
