# kostya-base64 — Track 2 (rules-faithful to the original's computation)

Port of `vs/bench/kostya/base64.js` (the kostya/benchmarks
base64 workload; see `../ATTRIBUTION.md`). The original: a
131072-byte buffer, encoded and decoded 8192 times each, with
the total lengths accumulated.

## Documented deviations from the JS original

1. **Input content**: the original encodes `'a' × 131072` — a
   constant buffer whose encoding is a repeating 4-char pattern,
   which flatters every codec equally and exercises almost
   nothing. This row fills the buffer from the lane's xorshift32
   stream (seed 0x9E3779B9, low byte per draw; the sawtooth-churn
   PRNG) — same size, same reps, a real codec workload. Sizes and
   iteration counts are the original's.
2. **Harness**: the TCP notify + wall-clock reporting is
   stripped; ports print the length sums, FNV-1a/64 hashes of the
   encoded text, the decoded bytes, and the input, plus the
   encoded head/tail as an alphabet fingerprint.

## Ports

Node uses Buffer base64 (as the original), Go
`encoding/base64`, Java `java.util.Base64`, Clojure the same via
interop. C and Rust hand-roll the codec (no std facility). VS
hand-rolls it over **byte arrays**: a first version over a vector
of boxed values slab-OOM'd at the full size (one block per
element — the binary-trees/sawtooth boundary); the byte-array
representation — one block per tape — runs the full size
cleanly, and is the natural VS systems representation (the
Clojure port uses byte arrays for the same reason). VS FNV runs
on signed-long bit patterns via `unchecked-multiply` (VS bit ops
reject BigInt operands and checked `*` throws on overflow).

## Verification (identical output bytes)

| parameters          | result                                                                                                                                                      |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| size=131072, reps=3 | **all 8 cells identical** — sums 524292 393216; encoded 174764 bytes, FNV `ee729e1d571226f4`; decoded FNV = input FNV `e969e9b86864d9d5` (round trip exact) |
