# binary-trees — Track 1 (rules-faithful), budget-sweep subset

Benchmarks Game task, re-derived from the published spec: build a
stretch tree of depth N+1 and check it; build a long-lived tree of
depth N; for depths 4, 6, …, N build and check 2^(N−depth+4) trees
each; print the long-lived tree's check last. Measured cell: **N=21**.

## Reference implementation

`c/binary-trees.c` (promoted from the Lane A gate fixture in
`../../fixtures/`, which remains the Phase 1 gate cell). Every other
port's stdout must match the C port's byte for byte at the same N.

## Rules-faithfulness checklist (every port)

- [x] Same algorithm and loop structure as the spec / C reference
- [x] One allocation per tree node; no pool, arena, or free list in
      any language (the classic C submission's pool is forbidden)
- [x] Default GC / allocator settings, untuned (no JVM flags, no
      GOGC/SetGCPercent, no malloc env tuning)
- [x] Output format byte-identical: tab-separated, same line order

## Ports and variant labels

| column        | file                       | variant        | representation                                               |
| ------------- | -------------------------- | -------------- | ------------------------------------------------------------ |
| C             | `c/binary-trees.c`         | rules-faithful | malloc/free per node                                         |
| Rust          | `rust/binary-trees.rs`     | rules-faithful | `Box<Node>`, drop frees                                      |
| Go            | `go/binary-trees.go`       | rules-faithful | `*Node`, GC                                                  |
| Java          | `java/BinaryTrees.java`    | rules-faithful | object per node, GC                                          |
| Node          | `node/binary-trees.js`     | rules-faithful | object per node, GC                                          |
| Clojure/JVM   | `clojure/binary_trees.clj` | rules-faithful | deftype per node, GC                                         |
| VS (wasmtime) | `vs/binary-trees.vs`       | rules-faithful | node = `[left right]` vector (one slab block)                |
| VS (Node)     | same source                | rules-faithful | run via `node vs/wasm-threads/mesh.mjs <wasm> --serial -- N` |

## Verification (sha256 of stdout; hatch box, correctness runs only)

| parameters | C           | Rust | Go                                                                                                                       | Java | Node | Clojure                                                                                                                                        | VS-wasm  | VS-node  |
| ---------- | ----------- | ---- | ------------------------------------------------------------------------------------------------------------------------ | ---- | ---- | ---------------------------------------------------------------------------------------------------------------------------------------------- | -------- | -------- |
| N=10       | `b7f92c56…` | same | same                                                                                                                     | same | same | same                                                                                                                                           | same     | same     |
| N=21       | `341de11a…` | same | prefix-exact (9/11 lines; run timed out at 280 s under box contention — completion re-runs in the pilot's server window) | same | same | not completed on hatch (JVM host-OOM-killed under contention at load ~14; identical at N=10 — completion re-runs in the pilot's server window) | see note | see note |

Full hashes: N=10 `b7f92c56b5d8aeb0a4d698842d1d87a57b4909865c3c84e5e10313e16663c3cb`;
N=21 `341de11a51feab3d8122b4b5d6a68b038a2d14434aa9bc2372f39300bf5f48e1`.

**VS (disposition, measured — also in the lane STATUS):** the port
is verified correct — N=10 completes byte-identical on both hosts.
The completion boundary on current main was measured directly:
at N=18 the stretch line prints byte-identical to the reference,
then the program dies in the depth loop; at N=21 it dies inside the
stretch-tree build, printing nothing. Both deaths are the runtime's
own error: _"out of memory: no memory left in the slab, building a
vector. A compiled program frees only what an atom's write
replaces."_ Dropped tree nodes are never atom writes, so nothing is
reclaimed. That is a runtime property this campaign exists to
measure, not a port defect; the pilot's VS cells will record the
death at their budgets. No hand-shaped variant is substituted (the
program stays the natural one).

**Note on evidence hygiene:** an early N=21 evidence batch was
overwritten by a duplicated run chain on the loaded box and briefly
showed a self-consistent but superseded hash set; the table above is
from clean single runs re-hashed from the files on disk.
