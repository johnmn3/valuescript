// kostya-matmul — Track 2 port of vs/bench/kostya/matmul.js.
// Variant: rules-faithful — the original's algorithm verbatim
// (flat row-major, B transposed, dot products k ascending).
package main

import (
	"fmt"
	"os"
	"strconv"
)

func matGen(n int, seed float64) []float64 {
	m := make([]float64, n*n)
	tmp := seed / float64(n) / float64(n)
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			m[i*n+j] = tmp * float64(i-j) * float64(i+j)
		}
	}
	return m
}

func matMul(a, b []float64, n int) []float64 {
	c := make([]float64, n*n)
	bt := make([]float64, n*n)
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			bt[i*n+j] = b[j*n+i]
		}
	}
	for i := 0; i < n; i++ {
		rowA := i * n
		for j := 0; j < n; j++ {
			rowBt := j * n
			sum := 0.0
			for k := 0; k < n; k++ {
				sum += a[rowA+k] * bt[rowBt+k]
			}
			c[rowA+j] = sum
		}
	}
	return c
}

func calc(n int) (float64, float64) {
	n = n >> 1 << 1
	a := matGen(n, 1.0)
	b := matGen(n, 2.0)
	c := matMul(a, b, n)
	sum := 0.0
	for _, x := range c {
		sum += x
	}
	return c[(n/2)*n+(n/2)], sum
}

func main() {
	n := 1500
	if len(os.Args) > 1 {
		n, _ = strconv.Atoi(os.Args[1])
	}
	center, sum := calc(n)
	fmt.Printf("center %.10f\n", center)
	fmt.Printf("sum %.10f\n", sum)
}
