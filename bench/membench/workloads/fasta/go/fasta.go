// fasta — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Must match the C
// reference (../c/fasta.c) byte for byte at the same n: LCG draws
// are IEEE float64, cumulative tables built by successive addition
// in table order.
package main

import (
	"bufio"
	"os"
	"strconv"
)

const alu = "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG" +
	"GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA" +
	"CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT" +
	"ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA" +
	"GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG" +
	"AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC" +
	"AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA"

var last = 42

func genRandom() float64 {
	last = (last*3877 + 29573) % 139968
	return float64(last) / 139968.0
}

type prob struct {
	c byte
	p float64
}

func cumulative(t []prob) {
	sum := 0.0
	for i := range t {
		sum += t[i].p
		t[i].p = sum
	}
}

func pick(t []prob, r float64) byte {
	for _, e := range t {
		if r < e.p {
			return e.c
		}
	}
	return t[len(t)-1].c
}

func main() {
	n := 1000
	if len(os.Args) > 1 {
		if v, err := strconv.Atoi(os.Args[1]); err == nil {
			n = v
		}
	}
	iub := []prob{
		{'a', 0.27}, {'c', 0.12}, {'g', 0.12}, {'t', 0.27},
		{'B', 0.02}, {'D', 0.02}, {'H', 0.02}, {'K', 0.02},
		{'M', 0.02}, {'N', 0.02}, {'R', 0.02}, {'S', 0.02},
		{'V', 0.02}, {'W', 0.02}, {'Y', 0.02},
	}
	homo := []prob{
		{'a', 0.3029549426680}, {'c', 0.1979883004921},
		{'g', 0.1975473066391}, {'t', 0.3015094502008},
	}
	cumulative(iub)
	cumulative(homo)

	out := bufio.NewWriter(os.Stdout)
	defer out.Flush()

	out.WriteString(">ONE Homo sapiens alu\n")
	{
		count := 2 * n
		pos := 0
		line := make([]byte, 0, 61)
		for count > 0 {
			take := count
			if take > 60 {
				take = 60
			}
			line = line[:0]
			for i := 0; i < take; i++ {
				line = append(line, alu[pos])
				pos = (pos + 1) % len(alu)
			}
			line = append(line, '\n')
			out.Write(line)
			count -= take
		}
	}
	writeRandom := func(t []prob, count int) {
		line := make([]byte, 0, 61)
		for count > 0 {
			take := count
			if take > 60 {
				take = 60
			}
			line = line[:0]
			for i := 0; i < take; i++ {
				line = append(line, pick(t, genRandom()))
			}
			line = append(line, '\n')
			out.Write(line)
			count -= take
		}
	}
	out.WriteString(">TWO IUB ambiguity codes\n")
	writeRandom(iub, 3*n)
	out.WriteString(">THREE Homo sapiens frequency\n")
	writeRandom(homo, 5*n)
}
