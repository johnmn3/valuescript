# flat-heap — design evidence for a pure flat heap space in VS, and the measurement plan

Lane M, phase 2, agent id `flat-heap`. Started Nov 16 2026, 2:37 AM ET (clock read).

Status: READING (nothing below is a finding yet; sections fill in as sources are read).

## Provenance

- valuescript: branch `lane-m/vs-flat-analysis`, tip `34a796443` when this file was created.
- Eve (read only): `/home/user/eve-0932-pin`, detached at `67fbb79bfd1fff421aa3410d9eba2731fe4b06b0`.
- atom.broker main (read only): `/home/user/atom.broker`, `e8b087ce`.
- cohost main (read only): `/home/user/cohost.cljc`, `508d0e7`.
- Box: 4 cores, 15 GB; wasmtime 45.0.1.

Every claim below is tagged **measured here** (command + log), *read* (file:line at the pin) or *cited* (another
document's number, not re-run).

## Interim (Nov 16 2026, 2:58 AM ET) — three probes run, the write-up follows

Probes `probes/fh1.vs`, `fh2.vs`, `fh3.vs` ran alone on the box (`bin/run.sh` under `/home/user/lane-tools/bench.sh`);
logs `logs/fh{1,2,3}-batch1.log`, tables `logs/fh{1,2,3}-table.md` (made by `bin/tab.py`). Reading done: Eve's flat docs and
`freeze` / `place` / `chunk` writer / `atom` deref at `67fbb79bf`; VS `memory-model`, `contention-domains`, `abi`,
`extcid-v3-format`, kernel `tally` / `alloc` / `atom` / `eve` / `kval` / `string` / `lazy` / `vec`; the census
`VS-KERNEL-2.md` §3.6–3.7 and O10; L22 §11; cohost `MEMORY-PLAN.md` §7–§10 and the TeaVM host's region imports.
