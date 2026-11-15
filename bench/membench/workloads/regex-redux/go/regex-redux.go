// regex-redux — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Must match the C
// reference byte for byte.
package main

import (
	"fmt"
	"io"
	"os"
	"regexp"
)

var patterns = []string{
	"agggtaaa|tttaccct",
	"[cgt]gggtaaa|tttaccc[acg]",
	"a[act]ggtaaa|tttacc[agt]t",
	"ag[act]gtaaa|tttac[agt]ct",
	"agg[act]taaa|ttta[agt]cct",
	"aggg[acg]aaa|ttt[cgt]ccct",
	"agggt[cgt]aa|tt[acg]accct",
	"agggta[cgt]a|t[acg]taccct",
	"agggtaa[cgt]|[acg]ttaccct",
}

var iub = map[byte]string{
	'B': "(C|G|T)", 'b': "(C|G|T)",
	'D': "(A|G|T)", 'd': "(A|G|T)",
	'H': "(A|C|T)", 'h': "(A|C|T)",
	'K': "(G|T)", 'k': "(G|T)",
	'M': "(A|C)", 'm': "(A|C)",
	'N': "(A|C|G|T)", 'n': "(A|C|G|T)",
	'R': "(A|G)", 'r': "(A|G)",
	'S': "(C|G)", 's': "(C|G)",
	'U': "(T)", 'u': "(T)",
	'V': "(A|C|G)", 'v': "(A|C|G)",
	'W': "(A|T)", 'w': "(A|T)",
	'Y': "(C|T)", 'y': "(C|T)",
}

func main() {
	input, _ := io.ReadAll(os.Stdin)

	seq := make([]byte, 0, len(input))
	inDesc := false
	for _, c := range input {
		switch {
		case c == '\n':
			inDesc = false
		case c == '>':
			inDesc = true
		case !inDesc:
			seq = append(seq, c)
		}
	}

	seqStr := string(seq)
	for _, pat := range patterns {
		re := regexp.MustCompile(pat)
		fmt.Printf("%s %d\n", pat, len(re.FindAllStringIndex(seqStr, -1)))
	}

	replacedLen := 0
	for _, c := range seq {
		if rep, ok := iub[c]; ok {
			replacedLen += len(rep)
		} else {
			replacedLen++
		}
	}
	fmt.Printf("\n%d\n%d\n%d\n", len(input), len(seq), replacedLen)
}
