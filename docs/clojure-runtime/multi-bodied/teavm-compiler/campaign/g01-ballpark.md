# G0.1 ballpark from existing takes

Source: `lane-m/teavm-g01-vm4c` @ `a27c4f0b` plus grok-mailbox RESULT entries. Times are America/New_York. No new runs; nothing written to git.

## What was actually measured

| Take | When (ET) | What banked | Gate | Recorded cause of noise / stop |
|---|---|---|---|---|
| **#397 s1** | 16:13–18:10 | Full session: 8 bench2 + 32/33 hp rows (`results.json` + scoreboard) | G0.1 FAIL | 6 rows `half_pct` > 10% (early harness, scale calibration). `reflective-call` TeaVM crashed in wasm `reduce` (no times). |
| **#397 s2** | stopped 18:00 | Partial: all 8 bench2 rows in `session-2.log` only (killed mid-session; no `results.json`, no hp) | bench2 `hash-map-assoc-1e5` JVM 13.91% | Coordinator stop after s1 decided the gate. |
| **#419 smoke** | 18:34–18:53 | 6-row targeted smoke (n=15), no sessions | FAIL | `hp boxed-double-+` JVM 15.91% (JIT bimodality). `host-main.cjs` was a neighbor (~62% CPU). |
| **#422 smoke** | 19:14–19:38 | Flag test then same 6-row smoke; JVM adopted `-XX:-BackgroundCompilation`; no sessions | FAIL | `hp destructure-keys` TeaVM 17.38%. `host-main.cjs` still on the box. |
| **#437 smoke** | 21:25–21:47 | Same 6-row smoke, no sessions | FAIL | `hp transducer-map-filter` TeaVM 13.89%; one proc 444 ms vs ~130–180. jank `clang++` on the harness CPU; load1 5.03. |
| **#438 smoke** | from 22:09; no RESULT yet | Same 6-row smoke, all 12 seat-rows PASS. Sessions not banked. | smoke PASS | Stage-0 neighbors: jolt on CPU 1, `host-main.cjs` on CPU 2 (the harness CPU) at 55%. |

Excluded from the table: #397 fib-25 smokes with n=5 (different protocol) and #422 flag A/B diagnostics (JVM-only). #422/#437/#438 smokes inherit the JVM background-compilation flag adopted in #422.

## Headline

- **bench2 geomean: 5.01–5.17×** (#397 s1 5.005× over 8 rows; #397 s2 5.166× over the same 8, from the session log). Median-across-runs composite: **5.06×**.
- **hp geomean: 3.76×** (#397 s1 3.755× over 32 rows; `reflective-call` TeaVM has no time). No second full hp session. Swapping the 5 overlapping smoke rows for their later medians leaves the 32-row geomean at **3.76×** (loose 3.69–3.81× if every row took its min or max ratio).
- **Worst 3 rows** (median ratio across takes; s1-only where that is all we have):
  1. **bench2 fib-25 — 27.8×** (27.17–31.52). s1 TeaVM was a high outlier at 554 ms; the other five takes sit at 27.2–27.9×.
  2. **hp fib-boxed-30 — 27.1×** (s1 only).
  3. **bench2 reduce-map-range-1e6 — 13.2×** (13.01–13.36, two sessions).
- **Spread vs a 10% ballpark:** the *suite* geomeans are tight enough (bench2 only 3% apart across the two full takes; hp effectively unchanged). The *repeated rows* are mixed: 6 of 13 have ratio spread ≤10%, 7 exceed it. The worst is `boxed-double-+` at 35% (JVM JIT / neighbor noise). 27 hp rows were seen only in #397 s1, so they have no cross-run check.

## Per-row table

`n` is the number of paired takes. Ratio is TeaVM/JVM. Mid = median across takes. Spread = (max−min)/median. `*` = that take failed the G0.1 `half_pct ≤ 10%` gate (median still used). `s1` = only #397 session 1.

| Suite | Row | n | JVM ms mid (min–max) | TeaVM ms mid (min–max) | × mid (min–max) | Ratio spread |
|---|---|---:|---|---|---|---|
| bench2 | `reduce-map-range-1e6` | 2 | 33.3 (33.3–33.4) | 440 (433–446) | 13.18× (13.01–13.36) | 3% |
| bench2 | `vector-conj-1e6` | 2 | 102 (99.9–103) | 512 (508–515) | 5.04× (4.99–5.09) | 2% |
| bench2 | `hash-map-assoc-1e5` | 2 | 108 (108–109) | 414 (361–468) | 3.82× (3.32–4.32) | 26% * |
| bench2 | `fib-25` | 6 | 17.5 (17.3–18.1) | 486 (482–554) | 27.80× (27.17–31.52) | 16% |
| bench2 | `str-join-1e5` | 2 | 59.3 (58.8–59.9) | 238 (234–243) | 4.02× (3.99–4.05) | 2% |
| bench2 | `sort-1e5` | 2 | 95.1 (94.9–95.4) | 513 (504–521) | 5.39× (5.32–5.46) | 3% |
| bench2 | `lazy-filter-1e6` | 2 | 185 (184–186) | 374 (359–388) | 2.02× (1.95–2.08) | 7% |
| bench2 | `atom-swap-2e7` | 2 | 263 (262–264) | 365 (363–367) | 1.39× (1.38–1.40) | 2% |
| hp | `kw-invoke-arraymap` | 1 | 23.8 | 191 | 8.03× | s1 |
| hp | `get-arraymap` | 1 | 23.0 | 199 | 8.63× | s1 |
| hp | `destructure-keys` | 5 | 31.0 (29.6–36.4) | 286 (274–308) | 9.24× (8.28–9.56) | 14% * |
| hp | `proto-inline-mono` | 1 | 17.3 | 94.5 | 5.45× | s1 |
| hp | `proto-inline-poly4` | 1 | 34.6 | 84.6 | 2.45× | s1 |
| hp | `proto-extend-poly4` | 1 | 23.9 | 120 | 5.02× | s1 |
| hp | `satisfies?` | 1 | 660 | 1354 | 2.05× | s1 |
| hp | `instance?` | 1 | 3.74 | 16.0 | 4.27× | s1 |
| hp | `multimethod` | 5 | 35.1 (34.2–35.4) | 169 (164–190) | 4.91× (4.68–5.45) | 16% * |
| hp | `ifn-megamorphic8` | 1 | 23.8 | 101 | 4.22× | s1 |
| hp | `apply-restfn` | 1 | 84.4 | 159 | 1.89× | s1 |
| hp | `call-restfn` | 1 | 8.45 | 80.5 | 9.53× | s1 |
| hp | `boxed-reduce-+` | 5 | 14.4 (13.2–15.4) | 34.4 (34.0–34.8) | 2.38× (2.26–2.59) | 14% * |
| hp | `prim-loop-+` | 1 | 7.80 | 26.5 | 3.39× | s1 |
| hp | `boxed-double-+` | 5 | 8.72 (8.05–11.2) | 43.0 (40.7–58.7) | 5.02× (3.64–5.42) | 35% * |
| hp | `fib-boxed-30` | 1 | 5.72 | 155 | 27.14× | s1 |
| hp | `fib-prim-30` | 1 | 3.87 | 6.88 | 1.78× | s1 |
| hp | `lazy-map-filter` | 1 | 76.0 | 85.9 | 1.13× | s1 |
| hp | `transducer-map-filter` | 5 | 20.1 (19.1–22.6) | 159 (137–166) | 7.30× (7.03–8.25) | 17% * |
| hp | `seq-walk-vector` | 1 | 14.3 | 20.4 | 1.43× | s1 |
| hp | `persistent-conj` | 1 | 59.7 | 282 | 4.72× | s1 |
| hp | `transient-conj` | 1 | 36.3 | 51.9 | 1.43× | s1 |
| hp | `hashmap-assoc-str` | 1 | 42.1 | 105 | 2.50× | s1 |
| hp | `hashmap-get-str` | 1 | 25.2 | 96.0 | 3.81× | s1 |
| hp | `hashset-vec-keys` | 1 | 17.4 | 42.4 | 2.43× | s1 |
| hp | `nth-count-vector` | 1 | 21.9 | 99.1 | 4.52× | s1 |
| hp | `reflective-call` | 0 | (JVM ran) | FAILED (wasm `reduce` crash, 15/15 procs) | — | — |
| hp | `hinted-call` | 1 | 3.84 | 13.5 | 3.51× | s1 |
| hp | `dynamic-var-deref` | 1 | 19.1 | 79.3 | 4.16× | s1 |
| hp | `redef-var-call` | 1 | 7.92 | 55.0 | 6.94× | s1 |
| hp | `atom-swap` | 1 | 23.8 | 32.8 | 1.38× | s1 |
| hp | `str-build` | 1 | 15.6 | 52.6 | 3.37× | s1 |
| hp | `delay-deref` | 1 | 11.8 | 27.7 | 2.33× | s1 |

## Noisy rows, as recorded

- **#397 s1** (RESULT #397, 18:10 ET): `destructure-keys` JVM 20.36%; `multimethod` JVM 10.54%; `boxed-reduce-+` TeaVM 12.35%; `boxed-double-+` JVM 11.77% and TeaVM 17.30%; `transducer-map-filter` TeaVM 10.08%; `reflective-call` TeaVM FAILED. Dispatch notes these as harness/scale-calibration failures on the pre-fix-2 tree (`5801d8e5`).
- **#397 s2 log:** `hash-map-assoc-1e5` JVM 13.91%. That is the 26% ratio swing on this row (3.32× in s1 vs 4.32× in s2).
- **#419:** `boxed-double-+` JVM 15.91%, proc medians split ~8.1–8.6 vs ~11–13. RESULT + dispatch: JIT bimodality; `host-main.cjs` neighbor. This is the 3.64× outlier (JVM was slow, not TeaVM fast). Later takes with `-XX:-BackgroundCompilation` sit at 5.0–5.1×.
- **#422:** `destructure-keys` TeaVM 17.38%, proc medians split ~287–325 vs ~406–422. `host-main.cjs` still present. Sessions not run.
- **#437:** `transducer-map-filter` TeaVM 13.89%, one proc 444 ms (load1 5.03) vs a ~130–180 cluster. jank `clang++` was on the harness CPU. Sessions not run.
- **#438 smoke:** all 12 PASS (`half_pct` all ≤ 9.61, most &lt; 4%). No session results banked yet; no RESULT in the mailbox.

This is a ballpark, not a G0.1 close. G0.1 still requires three quiet sessions with every row’s CI half-width ≤ 10% of its median.
