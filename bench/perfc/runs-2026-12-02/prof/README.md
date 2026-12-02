# Native profiles of every scoreboard row and gate — 2026-12-02 (bench seat, perf research Q1/Q6)

Tree: main 82d7f54737 (before the views landed), rows as fixed on bench/research. Box: session `vm`, 4-core Xeon
2.1 GHz, load 0.5–1.2. Engine: native, warm (`VS_MAX_THREADS=1`). `perf record -e cpu-clock -F 499 --call-graph
dwarf,16384` around `bin/vs run bench/perfc/prof_rows.clj <op> 100000 4` (one op in a loop for 4 s; vec-seq-only at
n = 10,000), one op at a time, 12:48–12:54 PM ET.

- `batch.txt` — each op's ns/op, sample count (about 2,000–4,300) and the box load.
- `matrix.tsv` — op × mechanism: the share of the op's samples with that mechanism on the stack (inclusive, so the
  columns overlap: a boxed add under a scope close counts for both). `rest` = samples under none of them.

The per-op reports (inclusive and self share per named function), the folded stacks, the query tool `q.py`, the
runtime calls each compiled row makes and the helpers that named the native object's frames are NOT in this tree
(trimmed at the coordinator's request, 2026-12-02 1:11 PM ET). They are readable at
`bench/research@3a213986aca:bench/perfc/runs-2026-12-02/prof/` — `git show` that path, or check that commit out, untar
`stacks.tar.gz`, and `python3 q.py <op> any '<regex>'` answers "what share of this op has that function on the stack".

How frames were named: the native object's symbols are `F_<mangled name>` for named functions and `U_<index>` for the
rest. An index maps to a name through the link's `out.names` where it has one; the kernel's functions by aligning code
sizes against `kernel.wasm` and then by definition order in the `.vs` source between exported anchors (the count of
definitions between two exports equals their index distance; 1,676 of the kernel's 1,822 functions named exactly);
program_runtime's internals the same way.
