# cost-model — where VS's read time goes, and which levers give 10x

Lane M phase 2, agent id `cost-model`. Created Nov 15 2026, 11:49 PM ET; updated as measurements land.
**Status: IN PROGRESS** — sections marked *(pending)* have no measurement yet.

## Provenance

- Tree: `/home/user/valuescript`, branch `lane-m/vs-flat-analysis`, HEAD `77ebaa7a8` (main `e62199fce` plus this lane's
  docs). No source file of the tree is changed by this agent.
- Tools on the PATH (printed here): wasmtime 45.0.1 (83166ba31), wabt 1.0.39 (`wasm-objdump`, `wasm2wat`).
- Box: 4 cores, 15 GB. Every timing below was taken through `/home/user/lane-tools/bench.sh` (one global lock).
- Scratch: `/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/cost-model/`; probe sources and
  trimmed logs are copied beside this file.
- Driver: `cm.sh <dir> <stem> <runs>` — `bin/vs compile <stem>.vs -o <stem>.wasm --debug` (names attached),
  `wasm-objdump -d`, then the module run `<runs>` times under
  `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/`.
- Harness (in every probe): `(m/lap!)`, `t0`, `(f v n)`, `t1`, `(m/lap!)` — `vs.memstat`'s per-class alloc / free counts
  over the timed call; "allocated" = blocks allocated × class size, "kept" = allocated − freed inside the window.
  n = 200,000 unless a row says otherwise. One warm-up call of 2,000 iterations first.

## 1. Sanity — three phase-1 rows reproduced (measured here)

`s1/s1.vs`, `s1/run1.log` (Nov 15, 11:50 PM ET, `bin/vs run`), `s1/run2.log` (two more runs of the compiled module):

| row | phase 1 | here, run 1 | bytes allocated / kept per op |
|---|---:|---:|---|
| bare loop + float add | 10 ns | 9.5 ns | 0 / 0 |
| bare loop + int add | — | 0.9 ns | 0 / 0 |
| inline `(.charCodeAt s i)` + int add | 15 ns | 11.4 ns | 0 / 0 |
| u16 through the `u16-at` helper, then the byte it names | 1,072 ns | 1,078.6 ns | 192 / 0 |
| the same, the helper's body written in place (a `let` for the index) | — | 1,335.7 ns | 192 / 0 |

Run-to-run spread on this box, same module: the bare float loop read 9.5, 9.7, 17.7 and 20.1 ns in four readings; a
process outside the bench lock (another seat's `scripts/check-js`) was running during the slow ones. Rows below are
the minimum of three runs.

## 2. First findings, from the disassembly of the sanity probe

**CORRECTION to the brief: the one-line helper IS inlined.** `wasm-objdump -d s1.wasm`, function
`cm.s1/offset-slot-read`: it holds no `call` of `cm.s1/u16-at`; the helper's body is in the loop (its
`rt-map?` / `host.method-call-1` / `num-mul` / `num-add` calls). THE INLINER (`src/vs/kernel/wasm/program_runtime.vs:15499-15966`,
read) copies any earlier single-arity `defn` of ≤ 8 plain params and ≤ 256 body nodes (64 in `vs.` namespaces) made of
literal / local / name / call / if / do / let / loop / collection literals / interop. So "the call" is not what the
1,072 ns measured, and writing the body in place by hand is no faster (1,336 ns).

**What the 1 µs is made of** (read from the same disassembly; timings of the parts are in §3–§4):

- The copy is compiled on the BOXED path. The inliner binds the non-trivial argument in a `let`
  (`(let [i' (* 2 (bit-and i 1023))] body)`), and that `let` sits in value position (the index of the outer
  `.charCodeAt`). The unboxed rung types a `let` only when the let is *elided* — every init and the body proven
  non-allocating (`jit_wasm.vs:3510-3511` `w5-rung-let-mt` → `w5-sc-elide?`, `:9415`), and the purity test knows
  nothing of `.charCodeAt` (`w5-sc-pure?`, `:9395-9411`: literals, locals, if / do, `num-*` rung ops, lets / loops of
  those). So the whole body falls to `w5-emit-typed`: each `+` and `*` is a call of the checked tower row
  (`prog:vs.core/num-add/2`, `num-mul/2`) over boxed operands, and each `.charCodeAt` is the analyzer's full method
  dispatch — `prog:vs.core/rt-map?`, `leg:runtime.box-bool`, then `leg:host.method-call-1` by name.
- Counted on the executed path of one iteration of the rung copy of `offset-slot-read` (`s1/osr.txt`, lines 101-778):
  15 calls — `r.so` 1 · `rt-map?` 2 · `box-bool` 2 · `host.method-call-1` 2 · `box-i32` 4 (operands under 4,096: the
  table answers) · `num-add/2` 2 · `num-mul/2` 1 · `r.sc` 1. The outer `.charCodeAt` and the two loop adds are inline.
- A number at or past 4,096 boxed inside a scope is a FRESH 32-byte block every time: `leg:runtime.box-i32`
  (`program_runtime.vs:18123-18153`) answers 0..4095 from a constant table, and past it reads a 65,536-entry memo that
  is filled only outside every scope ("A box made inside a scope is that scope's: its toss frees it, so the memo
  leaves it alone"). The probe's u16 values are 25,185.
- That first logged allocation MATERIALIZES the iteration's scope (`tally.vs:1855-1896`, THE LAZY SCOPE), and the
  recur's `r.sc` then tosses it: the log is closed and the blocks freed. 192 B allocated and 192 B freed per iteration.

**The same function exists twice.** Every program function is linked as a pair (`func[9146]` and `func[9147]`
`cm.s1/u16-at`): the first begins `i32.const 480 · i32.load · if · call <the second> · return`, and the second is the same
body with every `i32.load` replaced by `call leg:runtime.ks-load32`. One load and one branch per call on the fast copy.

*(pending: §3 the per-operation table, §4 disassembly attributions, §5 levers, §6 the ranked change list)*
