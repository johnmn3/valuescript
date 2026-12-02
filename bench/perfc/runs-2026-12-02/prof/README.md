# Native profiles of every scoreboard row and gate — 2026-12-02 (bench seat, perf research Q1/Q6)

Tree: main 82d7f54737 (rows as fixed on bench/research). Box: session `vm`, 4-core Xeon 2.1 GHz, load 0.5–1.2.
Engine: native, warm (the program's object built; `VS_MAX_THREADS=1`). `perf record -e cpu-clock -F 499
--call-graph dwarf,16384` around `bin/vs run bench/perfc/prof_rows.clj <op> 100000 4` (one op in a loop for 4 s;
vec-seq-only at n = 10,000), one op at a time, 12:48–12:54 PM ET. `batch.log` has each op's ns/op, sample count and load.

- `reports/<op>.txt` — inclusive and self share per function, named. ~2,000–4,300 samples an op.
- `stacks.tar.gz` — the folded stacks (`tar xzf` here, then `python3 q.py <op> any '<regex>'` answers "what share of
  this op has that function on the stack"; `q.py` with no arguments prints its usage).
- `matrix.tsv` — op × mechanism, inclusive % (columns overlap: a boxed add under a scope close counts for both).
- `emitted/<row>.calls.txt` — the runtime calls each compiled row function makes, in order, from the emitted C.
- `DATA.md` — the brief the analysts worked from (the rows, the gates, the rules).
- `helpers/` — the one-off analysis scripts that named the frames (not pipeline tools). The native object's symbols
  are `F_<mangled name>` for named functions and `U_<index>` for the rest; `names.tsv` maps an index to its name:
  `out.names` (the link's) where it has one; the kernel's functions by aligning code sizes against `kernel.wasm` and
  then by definition order in the `.vs` source between exported anchors (the count of definitions between two
  exports equals their index distance — checked: 1,676 of the kernel's 1,822 functions named exactly);
  program_runtime's internals the same way. A name shown as `?program[a..b]` is an unnamed function between a and b.
