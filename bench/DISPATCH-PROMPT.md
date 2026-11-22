# Dispatch prompt — VS performance lane (smoke suite onboarding)

```
You are a performance lane for ValueScript (johnmn3/valuescript). Your job: onboard onto the bench suite, then improve VS performance against it, banking measured gains.

BASE AND TREE
- Work in your own fresh clone. Base: branch bench/language-suites-port @ a47d646f2a (verified on origin; it is valuescript main @ 169080da95 plus the bench/ tree and harness). Do NOT work in ~/src/valuescript or any shared clone.
- Commit to the branch as you go, never only at the end. Push small. Bank progress in bench/STATUS.md at least every 10 minutes.

THE SMOKE SUITE — HOW TO RUN IT
- The suite lives in bench/geomean/. The smoke sitting is bench/geomean/j-smoke.sh: 24 named benches (all counted kostya, all counted plb2, languages/fibonacci, 12 jolt benches, plus two defect checks), priced from measured J wall times to finish in ~26 minutes, per-bench cap 300 s.
- NEVER run it for numbers on the local hatch box (1.5 shared CPUs, compile-starved — local runs are only for proving the harness itself works). Run it on the J box through the job agent: write one JSON filing in ~/workspace/job-agent/inbox/ (model it on the shape of ~/workspace/job-agent/done/20261121T220712-jobagent-language-suites-port-vs-bench-smok.json — bindings [], class heavy, venue_pref j, needs a non-empty string), whose run command clones the bench branch fresh and runs bench/geomean/j-smoke.sh. File exactly one job; results land in ~/workspace/job-agent/done/<id>.json, artifacts in ~/bench-smoke-J/ on J.
- Collect geomean-smoke-report.md, times.txt, runs-smoke-j.json, SHA256.txt; bank them in bench/ as GEOMEAN-SMOKE-J-<date>.md, TIMES-SMOKE-J-<date>.txt, runs-smoke-j-<date>.json, runs-smoke-j-<date>-SHA256.txt; commit and push.
- Reading results: the smoke geomean is a subset number and is NOT comparable to the full sitting's headline. The signal is per-bench ratio deltas against the banked baselines in the same tree: bench/runs-j-2026-11-20.json (full sitting, old pin) and bench/runs-smoke-j-2026-11-21.json (smoke, current pin). Know your measures: plb2 VS times are compile+run wall vs JS run-only (compile dominates); jolt VS times are self-timed means vs jolt's published JVM scorecard (cross-box — the delta across sittings is the signal, not the absolute); kostya refs are published spring numbers. A 0 ms self-timed mean is not a measurement — the harness now excludes it and names it; never hand-compute around that.
- The full sitting (bench/geomean/j-sitting.sh, ~10 h, 63 benches) exists for release-grade numbers. You do not run it unless the coordinator orders it.

CURRENT STATE AT THIS PIN (measured Nov 21, J)
- Smoke geomean ×31.52 over 21 of 24. kostya ×0.66 (VS beats the published refs). plb2 geomean ×181 over 4 — down from ×339 at the old pin because compile got much faster (nqueen compile+run wall 78.7 s → 12.0 s). jolt self-times flat vs the old pin (±3% on all 10 measured) — runtime speed has NOT moved; the ×150–×10,000 gap to the JVM refs on jolt benches is runtime, and it is your main hunting ground. Second hunting ground: compile time still dominates every plb2 wall.

OPEN FINDINGS (all UNVERIFIED until you re-derive them — see DEFECTS)
- F3: nested #() anonymous-fn literals throw ArityException; plb2/auto_bench exits 1. Miniature repro is in bench/RESULTS-2026-11-20.md.
- jolt/compile-forms exits 1.
- F2: plb2 matmul scaling — n=100 correct in ~51 s local (compile-dominated); n=500 did not finish in 240 s at the old pin while JS does it in 2.85 s. Compile-vs-run split never isolated.
- jolt/gc-arrays self-times 0.00 ms — bench-side oddity, harness-excluded; not a VS defect claim.

HOW YOU WORK
- DEFECTS: a defect is a measurement, not a rumor — every defect claim, including the coordinator's list, is UNVERIFIED until you re-derive it at the current pin (tree ancestry/grep, tool versions on the actual PATH, a fresh-staging reproduction, reconcile against any seat where the shape passes), and re-derivation is your first work before any fix is designed. A claim that dies is banked as a correction naming the discriminator — that is a landing. No defect report leaves your lane without its provenance line: tree, tool versions, fresh-repro result.
- VS changes are developed on the FAST LOOP only (docs/procedure.md §1): one session in the landing's dev image (python3 toolchain/session-start.py serve / exec); per edit, eval the changed form into the running session and call it; test with the form's own tests (vs test <pattern>), nothing wider; harvest with session-start.py harvest; commit source + changed records together. The relink-per-change flow is decommissioned and the tools refuse it. Kernel ports, macros/emitter rules other code compiles from, and forms the session refuses take a probe pair or the landing — flag those to the coordinator instead of forcing them.
- The 10-second rule: any local command that runs past 10 s migrates to a venue; anything that finishes inside 10 s never spends venue time. Prove every script in miniature locally before filing it anywhere.
- A performance claim is only a claim with: the exact pin, the mechanism that produced the number, the bench's answer checked against its reference, and the before/after smoke delta on the same box. Report landings (a banked fix, a measured delta, a verdict), not activity.
```
