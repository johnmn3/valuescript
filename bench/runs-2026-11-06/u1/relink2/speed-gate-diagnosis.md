# The speed gate's STOP on relink 2's first land (2026-11-06, 1:17 PM ET) — diagnosed as the box's spread

**The red.** `byform-land` (land-1-stopped.log; its `logs/land-speed-gate.log`): `SPEED-GATE: new 3261508d85821993 6.92 s ·
previous b0bb278c7f0c6ec0 6.67 s · ratio 1.04 (tolerance 1.034) -> STOP`. The gate's three runs each: new 7.27 / 6.92 / 7.03,
previous 6.67 / 7.03 / 6.80 — overlapping ranges; the fastest-of-3 ratio 1.037 against the 1.034 tolerance.

**What the two probes are.** `wasm2wat` of `speed/probe-new.wasm` and `speed/probe-previous.wasm` (the sha256 loop
compiled by each pair over the core template), with function indices normalised: 14 differing lines, all of them one
added `unreachable` stub function and the `call` / `elem` / `export` index shifts it causes (the new core has 7004
functions, the previous 7003). The probe's own code is byte-equivalent. (The relink-2 fixes change emitted code only
where a let binding's init is a let / do / if with a boolean tail, and where F3r's bounds were unsound; the probe has
neither.)

**The re-measurement** (`speed-remeasure.log`: 7 alternating rounds of each probe on the quiet box, load 0.2–0.9, the
gate's own command line):

| probe                     | n | min      | median | max   |
| ------------------------- | - | -------- | ------ | ----- |
| new 3261508d85821993      | 7 | 6,861 ms | 7,025  | 7,217 |
| previous b0bb278c7f0c6ec0 | 7 | 6,908 ms | 6,992  | 7,359 |

ratio of the fastest new/previous **0.993**; of the medians **1.005**. The same previous pair read 6.95 s at relink 1's
land (12:32 PM) and 6.67 s at this one (1:17 PM): a same-pair spread of 1.042 on this box, over the gate's 1.034, which
was measured on another box (toolchain/speed-gate TOLERANCE, 2026-10-30).

**Disposition.** The land is re-run once, over the unchanged link work, with this diagnosis beside it; no bound is raised.
If the gate's spread on this box keeps stopping landings whose probes are byte-equivalent, the tolerance row needs its
own measurement here (a same-pair fastest-of-3 across several gates), receipted, before it is changed — that is a
toolchain change for the operator's word, not this lane's.
