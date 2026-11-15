// 1brc same-input reference — Track 3. Variant: rules-faithful.
// Written for this row (the bench had C/Rust/Node references but
// no Go one). The straightforward single-threaded program: read
// the file, split lines, aggregate integer tenths per station,
// print the bench's format — {name=min/mean/max, ...} sorted by
// whole entry string, then stations=N. The mean is
// round-half-away-from-zero over integer tenths, matching cref.c.
package main

import (
	"bytes"
	"fmt"
	"os"
	"sort"
)

type stats struct {
	min, max, count int
	sum             int64
}

func roundDiv(a int64, b int64) int64 {
	neg := a < 0
	aa := a
	if neg {
		aa = -a
	}
	q := (aa + b/2) / b
	if neg {
		return -q
	}
	return q
}

func fmtTenths(v int64) string {
	neg := v < 0
	a := v
	if neg {
		a = -v
	}
	if neg {
		return fmt.Sprintf("-%d.%d", a/10, a%10)
	}
	return fmt.Sprintf("%d.%d", a/10, a%10)
}

// parseTenths parses "-99.9" / "9.9" style temperatures to
// integer tenths without floating point.
func parseTenths(b []byte) int {
	i := 0
	neg := false
	if b[0] == '-' {
		neg = true
		i++
	}
	v := 0
	for i < len(b) && b[i] != '.' {
		v = v*10 + int(b[i]-'0')
		i++
	}
	v = v*10 + int(b[i+1]-'0')
	if neg {
		return -v
	}
	return v
}

func main() {
	data, err := os.ReadFile(os.Args[1])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	m := make(map[string]*stats)
	for len(data) > 0 {
		nl := bytes.IndexByte(data, '\n')
		var line []byte
		if nl < 0 {
			line = data
			data = nil
		} else {
			line = data[:nl]
			data = data[nl+1:]
		}
		if len(line) == 0 {
			continue
		}
		sep := bytes.IndexByte(line, ';')
		name := string(line[:sep])
		temp := parseTenths(line[sep+1:])
		s := m[name]
		if s == nil {
			m[name] = &stats{min: temp, max: temp, count: 1, sum: int64(temp)}
		} else {
			if temp < s.min {
				s.min = temp
			}
			if temp > s.max {
				s.max = temp
			}
			s.count++
			s.sum += int64(temp)
		}
	}
	entries := make([]string, 0, len(m))
	for name, s := range m {
		entries = append(entries, fmt.Sprintf("%s=%s/%s/%s", name,
			fmtTenths(int64(s.min)), fmtTenths(roundDiv(s.sum, int64(s.count))), fmtTenths(int64(s.max))))
	}
	sort.Strings(entries)
	out := "{"
	for i, e := range entries {
		if i > 0 {
			out += ", "
		}
		out += e
	}
	out += "}\n"
	fmt.Print(out)
	fmt.Printf("stations=%d\n", len(m))
}
