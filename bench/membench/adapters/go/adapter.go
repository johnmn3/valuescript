// Go allocation adapter — runtime/metrics reader.
//
// adapter_quality: "exact". Go's runtime keeps allocator-exact cumulative
// counters; this adapter reads them around a measured region:
//
//	/gc/heap/allocs:bytes    cumulative bytes allocated (the bytes/op source)
//	/gc/heap/allocs:objects  cumulative objects allocated
//	/gc/heap/frees:bytes     cumulative bytes freed
//	/gc/heap/live:bytes      bytes of live heap objects (runtime estimate)
//	pause keys               discovered at runtime (names differ across Go
//	                         versions); whichever of the candidates exist
//	                         are reported in the record.
//
// Sample buffers are built once and reused across reads so the act of
// measuring allocates as little as possible; the residual harness noise
// is what the conformance tolerance accounts for.
//
// MEASUREMENT PROTOCOL (learned from conformance): small-object counts
// sit in per-P cache stats and flush lazily — a closing Read taken
// immediately after a burst of small allocations under-counts (observed:
// 172 of 100,000 objects missing, exactly 172*record-size bytes). Callers
// measuring a region that ends in small allocations must settle first
// (runtime.GC() flushes the caches) before the closing Read. Large
// allocations are counted immediately and need no settle.
package membench

import (
	"runtime/metrics"
	"sync"
)

// Keys the adapter always tries to read. Pause-key candidates are probed
// because their names changed across Go versions.
var coreKeys = []string{
	"/gc/heap/allocs:bytes",
	"/gc/heap/allocs:objects",
	"/gc/heap/frees:bytes",
	"/gc/heap/frees:objects",
	"/gc/heap/live:bytes",
	"/gc/heap/objects:objects",
}

var pauseKeyCandidates = []string{
	"/sched/pauses/total/gc:seconds",
	"/sched/pauses/stopping/gc:seconds",
	"/gc/pauses:seconds",
}

// Snapshot is one reading of the counters.
type Snapshot struct {
	AllocsBytes   uint64
	AllocsObjects uint64
	FreesBytes    uint64
	FreesObjects  uint64
	LiveBytes     uint64
	LiveObjects   uint64
	PauseKeys     []string // pause keys that exist on this Go version
}

var (
	once    sync.Once
	samples []metrics.Sample
	index   map[string]int
	pauses  []string
)

func initSamples() {
	avail := make(map[string]bool)
	for _, d := range metrics.All() {
		avail[d.Name] = true
	}
	keys := append([]string{}, coreKeys...)
	for _, k := range pauseKeyCandidates {
		if avail[k] {
			keys = append(keys, k)
			pauses = append(pauses, k)
		}
	}
	samples = make([]metrics.Sample, len(keys))
	index = make(map[string]int, len(keys))
	for i, k := range keys {
		samples[i].Name = k
		index[k] = i
	}
}

func uintAt(name string) uint64 {
	i, ok := index[name]
	if !ok {
		return 0
	}
	v := samples[i].Value
	if v.Kind() != metrics.KindUint64 {
		return 0
	}
	return v.Uint64()
}

// Read takes one snapshot of the counters.
func Read() Snapshot {
	once.Do(initSamples)
	metrics.Read(samples)
	return Snapshot{
		AllocsBytes:   uintAt("/gc/heap/allocs:bytes"),
		AllocsObjects: uintAt("/gc/heap/allocs:objects"),
		FreesBytes:    uintAt("/gc/heap/frees:bytes"),
		FreesObjects:  uintAt("/gc/heap/frees:objects"),
		LiveBytes:     uintAt("/gc/heap/live:bytes"),
		LiveObjects:   uintAt("/gc/heap/objects:objects"),
		PauseKeys:     append([]string{}, pauses...),
	}
}

// Delta returns after − before for the byte/object counters.
func Delta(before, after Snapshot) (allocBytes, allocObjects, freedBytes uint64) {
	return after.AllocsBytes - before.AllocsBytes,
		after.AllocsObjects - before.AllocsObjects,
		after.FreesBytes - before.FreesBytes
}
