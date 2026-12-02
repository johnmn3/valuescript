# DATA — the scoreboard rows, the gates, and where the profiles are (bench seat, 2026-12-02)
Tree: main 82d7f54737 (+ the bench files of branch bench/research). Box: 4-core Xeon 2.1 GHz VM, load 0.5-1.0.
Engine: the NATIVE engine, warm (the program compiled to C by ModC, built -O2 by clang; kernel + core + program in ONE module).
Numbers: ns per operation. JVM = Clojure 1.12.7 on openjdk 21 at n = 1e6 (C2). VS at n = 1e5, VS_MAX_THREADS=1.

## 1. The 31 scoreboard rows (native geomean VS/JVM over these: x23.4)
| row | native ns | leg (wasmtime) ns | JVM ns | native/JVM | prof ns/op (this batch) | note |
|---|---|---|---|---|---|---|
| record-new | 1.042e+04 | 1.181e+04 | 5.73 | x1.82e+03 | 1.179e+04 |  |
| char-scan | 1195 | 1359 | 1.32 | x902 | 1279 |  |
| multimethod-call | 1.474e+04 | 1.641e+04 | 16.6 | x889 | 1.587e+04 |  |
| list-walk | 5599 | 5876 | 7.23 | x774 | 6400 |  |
| alloc-map2 | 8188 | 9115 | 12.2 | x671 | 8937 | FIXED row (probe, 1 process) |
| protocol-mono | 1447 | 1552 | 3.13 | x462 | 1583 |  |
| vec-assoc | 2.596e+04 | 2.866e+04 | 62.9 | x413 | 2.903e+04 |  |
| record-field | 839.7 | 965 | 3.26 | x258 | 931 |  |
| vec-reduce | 1290 | 1378 | 5.06 | x255 | 1445 |  |
| vec-seq-walk | 4067 | 4333 | 16.7 | x243 | 4626 |  |
| atom-swap | 5229 | 5443 | 23.6 | x222 | 5419 |  |
| protocol-bi | 1608 | 1536 | 7.95 | x202 | 1595 |  |
| alloc-vec2 | 2107 | 2471 | 16.1 | x131 | 2425 | FIXED row (probe, 1 process) |
| map-get-int | 3097 | 2917 | 25 | x124 | 2993 |  |
| vec-nth | 758.1 | 810.7 | 11 | x68.8 | 834.3 |  |
| kw-lookup | 751.5 | 873 | 12.1 | x62.1 | 841.6 | FIXED row (probe, 1 process) |
| vec-conj | 1101 | 1217 | 23.7 | x46.5 | 1317 |  |
| str-concat | 1326 | 1465 | 47.7 | x27.8 | 1438 |  |
| kw-eq | 24.7 | 26.2 | 1.14 | x21.7 | 23.14 | FIXED row (probe, 1 process) |
| map-assoc | 2126 | 2118 | 117 | x18.1 | 2417 |  |
| aset-long | 8.946 | 11.64 | 1.01 | x8.85 | 10.67 |  |
| aget-long | 9.014 | 11.81 | 1.24 | x7.25 | 9.726 |  |
| double-mul-add | 1.881 | 1.88 | 1.87 | x1 | 2.018 |  |
| double-add | 0.6214 | 0.6205 | 0.625 | x0.995 | 0.672 |  |
| double-cmp | 1.844 | 1.922 | 1.88 | x0.983 | 2.03 |  |
| long-add | 0.3733 | 0.9248 | 0.506 | x0.737 | 0.4473 |  |
| lazy-map-reduce | 9.189 | 10.99 | 19.8 | x0.464 | 9.377 |  |
| defn-call-double | 1.837 | 1.836 | 5.94 | x0.309 | 2.008 |  |
| defn-call-long | 0.4647 | 1.347 | 4.75 | x0.0978 | 0.5356 |  |
| hof-call | 0.4689 | 1.233 | 7.37 | x0.0636 | 0.5256 |  |
| closure-call | 0.5554 | 1.3 | 28.9 | x0.0192 | 0.622 |  |

The target the operator set: geomean x0.81 or better, i.e. a 10-100x reduction across the board.

## 2. Hand gates already measured (q6_gates.clj; native / leg / JVM, ns per op)
| gate | native | leg | JVM | what it isolates |
|---|---|---|---|---|
| char-at-0 | 778.2 | 856.9 | 0.987 | .charAt at index 0 |
| char-at-999 | 1377 | 1934 | 0.678 | .charAt at index 999 |
| char-nth | 1100 | 1348 | 6.75 | (nth s i), no .charAt receiver test |
| char-at-only | 873.8 | 1267 | 1.31 | .charAt, result only nil?-tested |
| char-eq-only | 232.7 | 203.4 | 0.997 | (= c \a) on two chars |
| kw-ident | 20.57 | 26.01 | 0.269 | (identical? k :a), k a let constant |
| kw-eq-arg | 24.7 | 26.23 | 1.14 | (= k :a), k an argument |
| bool-branch | 1.703 | 2.886 | 0.3 | (if b (inc acc) acc), the loop shape of kw-eq with no call |
| list-next-only | 3222 | 3752 | 6.76 | (next s) per element, counting |
| list-first-only | 1714 | 1797 | 4.69 | (first l) per op |
| list-rest-walk | 4963 | 5111 | 6.94 | (rest s)/(seq s) walk |
| vec-next-only | 3216 | 3350 | 15.4 | next over (seq v) |
| vec-seq-only | 6.412e+04 | 6.705e+04 | 20.1 | (seq v) of a 1,000-vector, per call |
| atom-swap-small | 3783 | 4031 | 16.9 | (swap! a + (bit-and i 1)): value stays under 65,536 until late |
| atom-swap-zero | 3874 | 4006 | 15.8 | (swap! a + 0) |
| atom-reset | 1771 | 1981 | 11.9 | (reset! a i) |
| atom-reset-small | 1178 | 1345 | 11.1 | (reset! a (bit-and i 1023)) |
| atom-deref | 914.5 | 945 | 8.07 | (+ acc @a) |
| volatile-swap | 5189 | 5476 | 11.2 | (vswap! v + i) |

## 3. The profiles (perf, software clock 499 Hz, DWARF call graphs, ~2,000+ samples an op, warm native)

- `/home/user/m/prof/reports/<op>.txt` — per op: inclusive % and self % per function, named. `[file.vs:line]` is the
  function's definition in `/home/user/valuescript/src/vs/kernel/wasm/`. A name like `?program[a..b]` is an unnamed
  runtime function between the named functions a and b of program_runtime.vs (the line range is given).
- `/home/user/m/prof/q.py` — query the stacks (run `python3 /home/user/m/prof/q.py` with no arguments for usage):
  `q.py <op> any '<regex>'` = the share of the op's time with that function on the stack, i.e. what the op saves if it
  were free. USE IT for every number you state; a bound not produced by q.py or by a measurement cited from this file
  must be written "unknown until measured".
- `/home/user/m/prof/matrix.tsv` — every op x mechanism (inclusive %, overlapping).
- `/home/user/m/prof/emitted/<row>.calls.txt` — the runtime calls the compiled row function makes, in order (from the
  emitted C). The C itself: `/home/user/m/xdg2/vs/aot/73171ab2e01a0b05d2f77512189249b5fc55129376d0061b4b4fa5fa4fee1f16/c/`
  (`module.n.perfc_2eprof_2drows.*.c` hold the row functions; names are mangled: `_2e` is `.`, `_2f` `/`, `_2d` `-`).
- The rows' source: `/home/user/valuescript/bench/perfc/prof_rows.clj` (= prim_rows.clj's rows + q6_gates.clj's).
- The op names for q.py are the row / gate names of sections 1 and 2.

Legs seen in every profile (program_runtime.vs:31944-31970): `leg:r.so` = tally_scope_open, `leg:r.sc` =
tally_scope_close, `leg:r.cy` = tally_keep_set, `leg:r.hs` = tally_hold + k_ec_hold, `leg:r.ls` = tally_drop + release.
`ks_load32` (ks.vs:369) is the keystream shim every kernel data load goes through: a call that loads, tests the global
KS_ON_G and returns the raw word when encryption is off.

## 4. Sources

- Kernel (the tally, the allocator, HAMT, vectors, lists, strings, SHA): `/home/user/valuescript/src/vs/kernel/wasm/*.vs`
  (tally.vs, alloc.vs, hamt.vs, vec.vs, list.vs, string.vs, sha256.vs, ks.vs, atom.vs, retire.vs).
- The program runtime (rows `prog:*`, legs `leg:*`): `src/vs/kernel/wasm/program_runtime.vs` (94k lines: grep, never read whole).
- Core library: `src/vs/core.vs`. The emitter: `src/vs/jit_wasm.vs`. The analyzer: `src/vs/analyzer.vs`.
- The memory model: `docs/memory-model.md`. Perf-C's mechanisms M1-M8, plan P0-P5 and John's rulings: `docs/wave8-perf/PLAN.md`
  (read its section 0 and 0.1 before proposing anything about numbers, views or layouts). The research plan and what is
  built but not landed: `docs/perf-research/RESEARCH-PLAN.md` section 0.4; those branches are fetched as
  `origin/perfc/view-type`, `origin/perfc/view-door-land`, `origin/perfc/unshared-atom`, `origin/perfc/doseq-cursor`,
  `origin/perfc/vec-cursor`, `origin/perfc/p5-seal`, `origin/perfc/p4-scopes`, `origin/perfc/p3-numbers` (read with
  `git -C /home/user/valuescript show <ref>:<path>` or `git diff origin/main...<ref> --stat`).
- Bench validity (which rows were fixed and why): `docs/perf-research/BENCH-VALIDITY.md`.

## 5. Rules for every proposal

- READ-ONLY. Do not edit files, do not run `bin/vs`, builds, tests or benchmarks: the box is measuring. grep / read / git
  show / q.py only.
- A lever must respect the memory model (the conduct file's rule 12; docs/memory-model.md): the tally decides; no arena,
  no zeroing, no collector or reachability scan, free lists out of band; a per-thread scratch only under rule 12's four
  conditions. And John's rulings in PLAN.md section 0: zero boxing for numbers; a value is BUILT only where it is
  stored; the persistent types' layout does not change; REFUSED: a tagged-immediate handle, a per-thread stack that
  holds values. A lever that needs a ruling changed says so in `needs_ruling` and still gets listed.
- No estimate without a measurement (rule 19). A row's bound is `now x (1 - share)` with the share from q.py, or a
  number measured in this file. Anything else: "unknown until measured", plus a hand gate that would measure it.
