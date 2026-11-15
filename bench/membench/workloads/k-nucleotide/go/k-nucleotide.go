// k-nucleotide — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Must match the C
// reference byte for byte (sort: count desc, ties frame asc).
package main

import (
	"fmt"
	"io"
	"os"
	"sort"
	"strings"
)

func extractThree(input string) string {
	var sb strings.Builder
	inThree := false
	for _, line := range strings.Split(input, "\n") {
		if strings.HasPrefix(line, ">") {
			inThree = strings.HasPrefix(line, ">THREE")
		} else if inThree {
			sb.WriteString(strings.ToUpper(line))
		}
	}
	return sb.String()
}

func printTable(seq string, k int) {
	counts := map[string]int{}
	for i := 0; i+k <= len(seq); i++ {
		counts[seq[i:i+k]]++
	}
	total := float64(len(seq) - k + 1)
	type entry struct {
		frame string
		count int
	}
	entries := make([]entry, 0, len(counts))
	for f, c := range counts {
		entries = append(entries, entry{f, c})
	}
	sort.Slice(entries, func(i, j int) bool {
		if entries[i].count != entries[j].count {
			return entries[i].count > entries[j].count
		}
		return entries[i].frame < entries[j].frame
	})
	for _, e := range entries {
		fmt.Printf("%s %d %.3f\n", e.frame, e.count, float64(e.count)/total*100.0)
	}
	fmt.Println()
}

func countFrame(seq, frame string) int {
	n := 0
	for i := 0; i+len(frame) <= len(seq); i++ {
		if seq[i:i+len(frame)] == frame {
			n++
		}
	}
	return n
}

func main() {
	data, _ := io.ReadAll(os.Stdin)
	seq := extractThree(string(data))
	printTable(seq, 1)
	printTable(seq, 2)
	for _, frame := range []string{"GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT"} {
		fmt.Printf("%d\t%s\n", countFrame(seq, frame), frame)
	}
}
