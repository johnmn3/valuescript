package membench

import "testing"

// The testing.B shape for the same anchor: one 16,000,000-byte backing
// array per iteration. `go test -bench . -run '^$'` with ReportAllocs
// prints B/op and allocs/op — the second, independent Go source for the
// pattern's cost. Retention rotates through a small ring of sinks so the
// allocation cannot be optimized away and does not accumulate unboundedly.
type benchRec struct{ a, b int64 }

var benchSinks [4][]benchRec
var benchTick int

func BenchmarkKnownSlice(b *testing.B) {
	b.ReportAllocs()
	for i := 0; i < b.N; i++ {
		s := make([]benchRec, 1_000_000)
		s[999_999].a = int64(i)
		benchSinks[benchTick%4] = s
		benchTick++
	}
	b.StopTimer()
	if benchSinks[0][999_999].a == -1 {
		b.Fatal("unreachable")
	}
}
