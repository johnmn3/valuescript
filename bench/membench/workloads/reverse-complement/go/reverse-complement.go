// reverse-complement — Benchmarks Game task, from the published
// spec. Lane C Track 1 port. Variant: rules-faithful. Must match
// the C reference (../c/reverse-complement.c) byte for byte on the
// same input.
package main

import (
	"bufio"
	"bytes"
	"io"
	"os"
)

var comp [256]byte

func init() {
	for i := 0; i < 256; i++ {
		comp[i] = byte(i)
	}
	pairs := map[byte]byte{
		'A': 'T', 'a': 'T', 'B': 'V', 'b': 'V', 'C': 'G', 'c': 'G',
		'D': 'H', 'd': 'H', 'H': 'D', 'h': 'D', 'K': 'M', 'k': 'M',
		'M': 'K', 'm': 'K', 'N': 'N', 'n': 'N', 'R': 'Y', 'r': 'Y',
		'S': 'S', 's': 'S', 'T': 'A', 't': 'A', 'U': 'A', 'u': 'A',
		'V': 'B', 'v': 'B', 'W': 'W', 'w': 'W', 'Y': 'R', 'y': 'R',
	}
	for from, to := range pairs {
		comp[from] = to
	}
}

func main() {
	input, _ := io.ReadAll(os.Stdin)
	out := bufio.NewWriter(os.Stdout)
	defer out.Flush()

	var header []byte
	var seq []byte
	flush := func() {
		if header == nil {
			return
		}
		out.Write(header)
		out.WriteByte('\n')
		i := len(seq)
		for i > 0 {
			take := i
			if take > 60 {
				take = 60
			}
			for j := 0; j < take; j++ {
				out.WriteByte(comp[seq[i-1-j]])
			}
			out.WriteByte('\n')
			i -= take
		}
	}
	for _, line := range bytes.Split(input, []byte("\n")) {
		if len(line) > 0 && line[0] == '>' {
			flush()
			header = append(header[:0], line...)
			seq = seq[:0]
		} else {
			seq = append(seq, line...)
		}
	}
	flush()
}
