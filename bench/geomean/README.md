# bench/geomean — one number for the whole VS bench suite

Adapted from the geomean harness in **cohost.cljc** (`dev/bench_programs.clj`

- `dev/bench_report.clj`, johnmn3/cohost.cljc): there, each case records
  both sides' median and both sides' answer value, a ratio exists only when
  both sides ran and the answers agree (`:same?`), the summary is the
  geometric mean of the ratios over exactly those cases, and cases with a
  side missing are listed by name. This folder keeps that discipline for
  the VS bench suite (1brc + plb2 + kostya + languages + jolt):

* `registry.mjs` — the bench entries: VS command, reference (a command to
  run in the same sitting, or a published number with its source named),
  the answer-token mode used for the agreement check, and any standing
  blocker. A blocked or reference-less bench is a registry fact, so it
  shows up in every report's missing list.
* `sitting.mjs` — runs one sitting on one box and writes
  `runs/<box>-<date>.json`. VS times are `vs run` wall clock (compile +
  run) unless the bench self-times (jolt `mean: X ms`, languages harness
  CSV mean), which is recorded as `self-timed` alongside the wall clock.
* `report.mjs` — prints the per-bench table, the suite geomean, per-suite
  geomeans, the coverage line (**k of N benches in the geomean**), and
  the missing list with reasons. Ratios are vs ÷ reference (< 1 = VS
  faster). Published references are cross-box numbers (spring READMEs,
  bddicken RESULTS.md, jolt's M1 Max scorecard) and are flagged per row —
  read those ratios as indicative; same-sitting rows are the hard ones.

Run a sitting:

```bash
node bench/geomean/sitting.mjs --box hatch [--suite plb2] [--only plb2/nqueen]
node bench/geomean/report.mjs bench/geomean/runs/hatch-2026-11-20.json
```
