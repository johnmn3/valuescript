// Go adapter conformance.
//
// Pattern A (byte-exact anchor): build one []rec of 1,000,000 records,
// rec = struct{ a, b int64 } — exactly 16 bytes an element, so the backing
// array is exactly 16,000,000 bytes in ONE allocation, retained in a sink.
// The runtime/metrics allocs:bytes delta across the build must equal
// 16,000,000 plus bounded harness noise.
//
// Pattern B (object-count anchor): 100,000 individual new(rec) allocations
// retained via a preallocated pointer slice. allocs:objects delta must be
// 100,000 ± 10 and allocs:bytes delta 1,600,000 ± 1%.
//
// Tolerances: bytes ±1%, objects ±10, live ±5%. Justification: the
// counters are allocator-exact; the only error is the harness's own
// allocation between the two reads (sample buffers are preallocated and
// reused in the adapter; the pattern functions allocate nothing but the
// pattern). live:bytes is a runtime estimate that also moves with GC
// bookkeeping, hence the wider ±5%.
package main

import (
	"encoding/json"
	"fmt"
	"os"
	"runtime"

	membench "membench/adapters/go"
)

type rec struct{ a, b int64 }

var sinkSlice []rec
var sinkPtrs []*rec
var sinkSum int64

//go:noinline
func buildSlice(n int) {
	s := make([]rec, n)
	for i := range s {
		s[i].a = int64(i)
	}
	sinkSlice = s
	sinkSum += s[n-1].a
}

//go:noinline
func buildPtrs(n int) {
	for i := 0; i < n; i++ {
		p := new(rec)
		p.a = int64(i)
		sinkPtrs[i] = p
	}
	sinkSum += sinkPtrs[n-1].a
}

func pctErr(got, want uint64) float64 {
	if want == 0 {
		return 0
	}
	d := float64(got) - float64(want)
	if d < 0 {
		d = -d
	}
	return d / float64(want) * 100
}

func main() {
	const nA = 1_000_000
	const wantA = uint64(nA * 16)
	const nB = 100_000
	const wantBBytes = uint64(nB * 16)

	// Settle: warm the adapter's buffers, GC, then read the baseline.
	_ = membench.Read()
	runtime.GC()
	runtime.GC()
	beforeA := membench.Read()
	buildSlice(nA)
	afterA := membench.Read()
	allocA, objsA, _ := membench.Delta(beforeA, afterA)
	runtime.GC()
	settledA := membench.Read()
	liveDeltaA := settledA.LiveBytes - beforeA.LiveBytes

	sinkPtrs = make([]*rec, nB) // preallocated BEFORE the pattern-B baseline
	runtime.GC()
	beforeB := membench.Read()
	buildPtrs(nB)
	// The runtime keeps small-object alloc counts in per-P cache stats and
	// flushes them lazily; without a settle, the closing read under-counts
	// (first run: 172 of 100,000 objects / exactly 172*16 bytes missing).
	// A GC flushes the caches; the retained pointers survive it.
	runtime.GC()
	afterB := membench.Read()
	allocB, objsB, _ := membench.Delta(beforeB, afterB)

	errA := pctErr(allocA, wantA)
	errLive := pctErr(liveDeltaA, wantA)
	errB := pctErr(allocB, wantBBytes)
	objsBErr := int64(objsB) - int64(nB)
	if objsBErr < 0 {
		objsBErr = -objsBErr
	}

	pass := errA <= 1.0 && errLive <= 5.0 && errB <= 1.0 && objsBErr <= 10
	verdict := "pass"
	if !pass {
		verdict = "fail"
	}

	rec := map[string]any{
		"adapter":         "go-runtime-metrics",
		"language":        "go",
		"adapter_quality": "exact",
		"runtime":         runtime.Version(),
		"alloc_bytes":     allocA,
		"alloc_count":     objsA,
		"live_bytes":      settledA.LiveBytes,
		"pause_keys":      beforeA.PauseKeys,
		"conformance": map[string]any{
			"pattern_a":        "retain []struct{a,b int64} of 1,000,000 (one 16,000,000 B backing array)",
			"predicted_bytes":  wantA,
			"reported_bytes":   allocA,
			"error_pct":        errA,
			"tolerance_pct":    1.0,
			"alloc_objects_a":  objsA,
			"live_delta_bytes": liveDeltaA,
			"live_error_pct":   errLive,
			"live_tolerance_pct": 5.0,
			"pattern_b":        "100,000 individual new(rec), retained",
			"predicted_b_bytes":  wantBBytes,
			"reported_b_bytes":   allocB,
			"b_error_pct":        errB,
			"predicted_b_objects": nB,
			"reported_b_objects":  objsB,
			"b_objects_error":     objsBErr,
			"verdict":             verdict,
		},
		"notes": []string{
			"counters are the Go runtime's own allocator counters (runtime/metrics), read with preallocated sample buffers",
			"live:bytes is the runtime's live-heap estimate; wider tolerance for GC bookkeeping movement",
		},
	}
	enc, _ := json.Marshal(rec)
	fmt.Println(string(enc))
	if sinkSum == -1 {
		fmt.Fprintln(os.Stderr, "unreachable")
	}
	if !pass {
		os.Exit(1)
	}
}
