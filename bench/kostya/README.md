# kostya/benchmarks — ValueScript entries

ValueScript entries for the [kostya/benchmarks](https://github.com/kostya/benchmarks)
suite (2.9K stars, 40+ languages, 5 workloads).

## Workloads

| Benchmark     | What it measures                         | Slab-resident?                                                                |
| ------------- | ---------------------------------------- | ----------------------------------------------------------------------------- |
| **json**      | Parse 115 MB JSON, aggregate coordinates | `typed` (default): Float64Array columnar; `slab`: Eve HAMTs; `heap`: plain JS |
| **brainfuck** | Interpreter for BF programs              | No — compute-bound, tape is Int32Array                                        |
| **base64**    | Encode/decode 128 KB x 8192 iterations   | No — Node.js Buffer (V8 native)                                               |
| **matmul**    | NxN matrix multiplication (Float64)      | No — flat Float64Array                                                        |
| **primes**    | Atkin sieve + trie search                | `heap` (default): plain JS objects; `slab`: Eve HAMT trie                     |

## Quick start

```bash
# Generate test data
node bench/kostya/generate_data.js

# Run all benchmarks (standalone, no TCP measurement)
node bench/kostya/run_all.js

# Run individual benchmarks
node bench/kostya/json.js           # typed path (default)
node bench/kostya/json.js heap      # plain JS baseline
node bench/kostya/json.js slab      # slab-resident Eve HAMTs (slow — optimization target)
node bench/kostya/primes.js         # heap trie (default)
node bench/kostya/primes.js slab    # slab trie (slow — optimization target)
node bench/kostya/brainfuck.js bench/kostya/data/bench.b
node bench/kostya/base64.js
node bench/kostya/matmul.js 1500
```

## kostya protocol

Each benchmark connects to a TCP server on `localhost:9001` to delimit
measurement. The `xtime.rb` harness (from kostya/benchmarks) listens on
that port, spawns the process, and measures wall-clock time + RSS between
the two TCP messages:

1. `notify("Label\t${pid}")` — start measurement
2. `notify("stop")` — stop measurement

When running standalone (no TCP server), the notify calls silently fail
and the benchmarks run normally.

## Running inside kostya's Docker harness

```bash
# From kostya/benchmarks repo root
docker build docker/ -t benchmarks
docker run --privileged -it --rm -v $PWD:/src benchmarks shell

# Inside container, copy ValueScript entries and run with xtime.rb
```

## Results (this environment)

```
benchmark                    time (s)
────────────────────────────────────────
JSON (typed)                    1.2
JSON (heap)                     1.2
Brainfuck                       3.5
Base64                          3.0
Matmul (1500)                   5.5
Primes                          0.8
```

JSON typed and heap are within margin — the typed-array extraction adds
negligible overhead vs. plain-object iteration. The slab variants (json slab,
primes slab) are significantly slower due to persistent HAMT construction
cost and are included as optimization targets.

## Comparison targets

The main comparison is against the stock Node.js entries in kostya/benchmarks.
The JSON and primes benchmarks support mode arguments to isolate the slab
overhead from the V8 baseline.
