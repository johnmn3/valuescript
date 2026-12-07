STATUS — A — 2026-12-07 15:50 ET
Base: origin/main 8062c6b678 (VERIFIED, ls-remote). Host: my own cloud container (4 cores, 15 GB, 57 GB free), not the box.
BLOCKED A1/A3: disp-1207/a-esc-local, a-esc-trial, a-p5-local, a-p4-local, i-launch-cost are not on origin (ls-remote) and
  6bdb59ff7d 9f83a98122 21e0b315d7 c7d552a658 e4b1f5f06b are unknown to GitHub (gh api commits/<sha>: 422). Needs PLAN §7 step 1.
  INTEGRATOR.md does not exist yet (no W0 note), so no READY lines from A.
Moved (source only, no READY yet):
  disp-1207/a-veq 523b2a7801 (kernel=yes, key-touching=yes, for K-1): eqv_m string front door + counts before seals;
    test/perf/levers/a4.clj. TIER1 GREEN. NOT VERIFIED on a pair (no kernel pair of my own, per brief).
  SeniorCareMarket/eve disp-1207/a-eve-ident 60f46ff: node-equiv identity-first (same Ctx+offset, not at a batch) + a test.
    Brief A4(c) asked for a patch file + D9 instead; the branch is a side branch, eve main untouched. NOT VERIFIED:
    clojure -M:jvm-test fails building its classpath, Maven Central 429 x3 (clojure 1.12.0 pom, test.check 1.1.1 pom),
    while one curl of the same pom answers 200; bb test:bb (babashka v1.13.231) fails loading eve.flat.sister
    "Can't have 2 overloads with same arity" with or without the change (pre-existing at eve 068d85e).
Same 429 blocks the scoreboard's JVM side (clojure -M) here.
Next: native modi baseline (60 records) + profile; scoreboard native/wasmtime rows.
