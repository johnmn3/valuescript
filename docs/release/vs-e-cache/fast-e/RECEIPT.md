# fast-e — a NEW `vs -e` expression (lane-m/fast-e), receipts

John 3:0x AM ET 2026-12-01 (pt107u/pt108u): `(+ 1 2 4)` after `(+ 1 2 3)` took 3.4 s on his Mac (4.7 s user); serving a
repeat by its text is cheating. Measured on the box (8 cores, load 8-14 throughout), a fresh clone — no aot/out, so
bin/vs's leg path, John's Mac's shape.

## Where a new expression's time went (before, main 1d47c441c3f; `(+ 1 2 4)`: user 9.78 s, wall 8.27 s, load ~8)
| step | wall |
|---|---|
| eval-entry tool (wasmtime run toolchain/eval-entry.wasm) | 0.8 s |
| leg `compile` of e.vs, of which: | 6.3 s |
| · builder `compile pair` of the form + the spliced printer | 3.4-3.9 s (the bare form: 0.31 s, 0.30 s of it the builder's boot) |
| · pairlink over valuescript-core+lib (a 1.9 MB module) + source map | ~0.7 s |
| · the leg's opt-0 validation compile | 0.35-0.5 s |
| · bash bookkeeping (sha256sum, greps, mktemp) | ~1 s spread |
| `wasmtime compile` of the 1.9 MB module (the whole core to machine code again) | 0.6-0.7 s (2.2 s user) |
| run | 0.03 s |

~3.0 s of the builder's 3.4 s was emitting scripts/eval-render.vs — constant code, compiled again for every expression.
Bisect (builder alone): the float arm's two loops inline in the printer's cond cost ~2.7 s. wasmtime's machine code for
the builder IS cached (a precompiled builder.cwasm: 3.40 s vs 3.45 s).

## Changes
- 3efa1a30736 scripts/eval-render.vs: the two loops are fns bound around the printer — still one expression, spliced
  the same. Builder compile of a spliced form 4.19 s -> ~2.0 s. Output identical old vs new on a 32-value probe
  (nil, bools, keywords, symbols, strings, ints, floats incl. -0.0 / 1e20 / 2^53+1 / NaN / ±Inf / rounding edges, maps,
  sets, seqs, ranges, a fn).
- 767fc0ead1d bin/vs: the miss's leg compile under VS_COMPILE_VALIDATE=0 — bin/vs's own `wasmtime compile` validates the
  same module with the same features; a refusal keeps nothing and the leg's -e runs (it validates and names the fn).
- test/vs-e-new/new-expr.vs: THE HONEST BENCHMARK — a warm-up, then five never-seen expressions (numbers drawn from the
  clock): `(+ 1 2 a)`, `(+ 1 2 b)`, `(do (defn sqc [x] (* x x)) (sqc k))`, `(str "ab" a "-" b)`, `(+ 0.5 c)`; each
  checked against its computed value AND the VS_RUN_CACHE=0 slow path's output. Run: `vs-aot --host --inherit-env
  --dir /::/ new-expr.wasm <vsroot> <scratch>` (its wasm from `scripts/vs-wasm-leg --cli compile`).

## Numbers (new-expr.vs, wall ms; box load in the row)
| tree | add-a | add-b | defn-call | str-op | float-op | median | load | verdict |
|---|---|---|---|---|---|---|---|---|
| main 1d47c441c3f (worktree) | 6779 | 7003 | 7161 | 7056 | 6819 | 7003 | 10.6-11.4 | 5/5 ok |
| lane 767fc0ead1d | 5446 | 5651 | 5594 | 6054 | 5919 | 5651 | 12.7-13.9 | 5/5 ok |
| lane 767fc0ead1d, again | 4798 | 5463 | 5438 | 5441 | 6025 | 5441 | 8.2-12.1 | 5/5 ok |

`time bin/vs -e "(+ 1 2 N)"`, a new N each: before user 9.78 s / wall 8.27 s (load 8); after user 6.0-6.2 s / wall
5.0-6.1 s (load 10). The warm repeat of identical text (the entry) stays 0.04 s and is NOT what this measures.

## The gap to ~50 ms, and the next step
Every new expression is still a WHOLE PROGRAM: the builder boots (0.3 s), compiles the form AND the printer, pairlink
copies the core into a 1.9 MB module, and wasmtime turns the whole core into machine code again (0.6 s wall, 2.2 s
user). winch (wasmtime's baseline compiler) refuses wasm exceptions, so it is no way out.
MEASURED next step (box, not landed): the printer compiled ONCE as its own window (`compile pair w0:1`, keyed by the
builder's and the printer's content), only the form's window per expression (`compile pair w1:1`: 0.54 s vs 3.5 s),
the p.rec runs concatenated as the leg's plain windowed link does, pairlink over core+lib 0.30 s, wasmtime compile
0.56 s, run 0.03 s: ~1.4 s wall a new expression, value right. Its blocker: the printer as top-level form 0 moves
RUN-TRIP's form number (`(throw "boom")` reads `form 1`, the slow path `form 0`) — the form's records need their form
number rebased (a .vs reader of the p.rec stream) or a builder switch. Below ~1 s needs what this lane may not touch:
a form module that IMPORTS a core precompiled once by content (pairlink is the kernel's), and a resident builder (a
booted image or a long-lived vs-embed-native mesh) — a coordinator / John call.

## Step 1 landed — THE PRINTER WINDOW (bin/vs ewin + toolchain/eval-window.vs), 3:44 AM ET 2026-12-01
The printer is `(def vs-e-render <eval-render.vs>)`, compiled once per commit and switches as its own window
(<cache>/vs/run-e-leg/printer/<commit>/<FNV>); a new expression compiles only its own forms (`compile pair w1:…`, the
builder argv the leg's own `--print-argv compile` prints, taken only when it composes nothing), its records renumbered
form k+1 -> k by toolchain/eval-window.vs (a .vs reader/writer of THE PAIR's record stream), linked after the printer's
run over the template the leg's core-modules.awk picks, then `wasmtime compile`. Any anomaly (a compose, an X/U row,
an unresolved callee, a form naming vs-e-render or reflecting on its ns, a missing template) falls back to the leg's
whole compile — never a different answer. VS_E_WINDOW=0 turns it off.
| tree | add-a | add-b | defn-call | str-op | float-op | throw | median | load | verdict |
|---|---|---|---|---|---|---|---|---|---|
| lane, printer window | 3157 | 2913 | 2893 | 2827 | 3115 | 3147 | 3115 | 11.9-12.9 | 6/6 ok (throw: `RUN-TRIP form 0 throw boom<N>`, exit 1, = slow path) |
`time bin/vs -e` new exprs: user 3.5-3.6 s, wall 2.8-3.1 s (load ~11); before this step user 6.0 s, wall 5.0-6.1 s.
Warm repeat of identical text: 0.030 s (user 0.022 s). The first new expression on a new commit also mints the
printer window (~2 s once).
Trace of one new expression (wall): builder `compile pair` of the form 0.92 s · eval-entry 0.65 s · `wasmtime compile`
0.58 s (2.2 s user: the whole core again) · leg --print-argv 0.33 s · rebase + link ~0.3 s.

## Step 1b — eval-entry's HASH MEMO (cb4c09e2527), 3:47 AM ET
eval-entry.vs keeps `<stat-sig> <sha256> <path>` in <cache>/vs/run-e-leg/sha-memo (the front's stat law): the tool
0.65 s -> 0.17-0.22 s a new expression; its `sources` manifest byte-identical to the old tool's; seed re-minted.
Trace of one new expression now (load 17.7, wall 2.80 s): builder `compile pair` 0.90 · `wasmtime compile` 0.75 ·
link 0.32 · leg --print-argv 0.30 · eval-entry 0.17 · rebase 0.11 · git diff-index 0.10 · run 0.07.
new-expr.vs at load 17-23: 3258 / 4481 / 3906 / 3978 / 3882 / 3258 ms, median 3906, 6/6 ok (the box's load, not the
change: the trace's per-step times all fell or held).
## Not landed, and why
- THE RESIDENT BUILDER: the builder (valuescript.wasm) has no request loop; `compile pair` is one shot (0.30 s of every
  call is its start: `--version` alone 0.30 s user). The one long-lived compiler, THE SESSION (`vs-embed session lazy
  macros` on the dev :redef image), is a different image and posture, so its records are not `compile pair`'s — serving
  -e from it could answer differently. A declared stub in place of the printer's def for the form window was tried
  (would save the printer's analysis, ~0.2 s): its records and module differ from the def's (cmp), so not taken.
  Asked for a go on a `serve` loop in boot.vs (QUESTION, bazel-grok/teavm-driver 3c7b1500b4a).
- THE CORE IMPORTED (John's 3): pairlink copies the template; an importing link is boot.vs's — design and QUESTION posted
  with it. It would take `wasmtime compile` from 0.6-0.75 s (2.2 s user) to a few ms.
