# vsc-commit receipts (jolt-clj-body, Release 3)

Branch bazel-grok/jolt-clj-body-vsc-commit-r4 (= r3 rebased on main 924bc16284 as one commit d327b81c4e, John 3:01 AM ET; the run-cache signature renamed run_stat_sig beside main's Windows stat_sig). r3: the release tip 14ce15ef8e merged into vsc-commit 58d8788db70
(041a838b801; eve-release's base 30d4ac95f38 is in the release at d61bce58aa), then two fixes from the real-front
N->N+1 run (eb40f22d198, ed597bf64c1). Box: 8 CPUs, 15 GB RAM, other seats' jobs running (load 12-33 throughout);
every timing line carries its load average. Times are America/New_York, 2026-12-01.

John's standing decisions: freshness stays build-level (the commit); the longest-preopen / in-entry freshness change
is declined (11:00 PM ET 2026-11-30). Nothing here changes either.

| file | what |
|---|---|
| tests-r3.txt | 041a838b801: commit-key 7/7, front-key 5/5, engine-stale PASS (load 28.6) |
| tests-r3b.txt | eb40f22d198: commit-key 8/8 (+6b), front-key 5/5, engine-stale PASS (load 31.6) |
| commit-key-r3c.txt | ed597bf64c1: commit-key 9/9 (+6c) |
| tests-r4.txt | d327b81c4e (r4): commit-key 9/9, front-key 5/5, engine-stale PASS (load 9.1) |
| build-r3.txt | aot/build.c on the merge, 38 s |
| gc1.txt, gate-c.sh | launcher gate: built out/vs on PATH, fresh XDG_CACHE_HOME, clean tree, `vs -e "(+ 1 2 3)"` typed |
| nn1-c.txt, nn1-c.sh | N->N+1 on the real native front (041a838b801; local throwaway commits, not pushed) |
| dirty-c.txt | the defect: uncommitted edit served stale / certified (eb40f22d198 fixed the first) |
| dirty-c2.txt, dirty-c3.txt, dirty-c.sh | the dirty proof on ed597bf64c1: edit seen (43), marked `<sha> dirty`, revert seen (42), re-certified |
| par-c.txt, par-c2.txt, par-c.sh | native 03-correctness parity on ed597bf64c1: caches off / miss / hit, stdout+stderr+exit compared: 7/7, 0 differences (load 11.7-17.2; par-c.txt has 5 forms, the run was cut at 2:59 AM, par-c2.txt the last 2) |
| gA.txt, gB.txt, gate-e.sh | bin/vs fallback gate on the release tip 14ce15ef8e (no aot/out), for comparison |

## Results

- Launcher gate (gc1, load 17.8): run1 6 in 624.0 s (front emit 18.7 s, 1336 C files 91 s), run2 6 in 95 ms, warm
  128/34/36/28/36 ms. The embedder alone (vs-embed-native mesh, 8 workers) 160/119/27 ms at load 17.6, so ~10 ms needs
  a quiet box: the lowest hit measured was 11 ms (dirty-c2, load 13.5).
- N->N+1: README-only commit adopted (no compile); library commit 41->42 rebuilt by the front's -e (26.5 s); a commit
  changing a front source: "the front's sources changed; rebuilding it with <cache>/front/.../front.wasm" — the old
  front built the new (387 s at load 27), then 110 ms.
- Defects fixed: (1) the commit hit served an entry whose file had an uncommitted edit (42 printed for 43) — the hit now
  stats the entry's 6-7 files as certified, no hash, no process; (2) under a clean stamp, the entry the front rebuilt from
  that edit was certified for HEAD — certifying/adopting now asks the tree (git diff) once, only on a miss or adoption;
  a dirty entry is marked `<sha> dirty`.
- Known limit, kept for John (not changed): an uncommitted edit to a FRONT source under a clean stamp is not seen until
  the next commit (a stamped clean HEAD does not hash the front's manifest) — "freshness is the commit".

## r4 (rebased on main 924bc16284), 2026-12-01 ~3:05 AM ET, load 6.9-9.1

- tests-r4.txt: commit-key 9/9, front-key 5/5, engine-stale PASS; cc -fsyntax-only -Wall clean on Linux and mingw.
- dirty-r4.txt: clean 42 -> uncommitted 43 seen (1.16 s, then 39 ms), entry `<sha> dirty` -> revert 42 seen, re-certified; hits 9-49 ms (load 7.2-7.4).
- par-r4.txt: 03-correctness 7/7, 0 differences (caches off / miss / hit); hits 39-50 ms (load 6.9-7.6).
