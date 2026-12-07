STATUS — C — 2026-12-07 15:43 ET
Base: origin/main 8062c6b678 (key dcc1e17d29594d57, VERIFIED check-pin.sh --key). Host: my own cloud container (4 cores, 57 GB free),
  not the box and not John's Mac. INTEGRATOR.md does not exist yet (no W0 note).
Moved: C1 toolchain/engine-prebuilt/key-touch.sh on disp-1207/c-key-touch eff88e94a9 (TIER1 GREEN).
  Usage: toolchain/engine-prebuilt/key-touch.sh origin/main origin/disp-1207/<branch>
  It compares main with the LANDING (fast-forward, or git merge-tree --write-tree), so a branch forked from an older main is charged
  only for what it brings (a plain tree diff charged a-esc-local 9,225 records/ files that are main's own harvest).
  Output on origin/main 8062c6b678 (VERIFIED, this container, 15:40 ET):
    a-esc-local 6bdb59ff7d   merge clean   key-touching yes  2 files (src/vs 1, test/vs 1)  engine-sources unchanged  kernel no
    a-esc-trial              (not run)
    a-p5-local  21e0b315d7   merge clean   key-touching yes  5 files (src/vs 5)             engine-sources unchanged  kernel yes: program_runtime eve hamt hmemo attest
    a-p4-local  c7d552a658   merge clean   key-touching yes  5 files (src/vs 4, test/vs 1)  engine-sources unchanged  kernel yes: program_runtime thread_word eve
    a-veq       03ba758adc   fast-forward  key-touching yes  2 files (src/vs 1, test/perf 1) engine-sources unchanged kernel yes: program_runtime
    i-launch-cost c6ac2878ed MERGE CONFLICT toolchain/engine-prebuilt/pin.h; key-touching yes 1 file (toolchain/cc-wasm) engine-sources CHANGED vs-aot.c  kernel no
    disp-1207/ready          fast-forward  key-touching no
READY disp-1207/c-key-touch eff88e94a9 base=8062c6b678 key-touching=no kernel=no verified=key-touch.sh on 7 branches + identity + usage error, this container; TIER1 GREEN not-verified=macOS (uses git merge-tree, needs git >= 2.38; bash 3.2-safe constructs only, not run on a Mac)
Next: C2 key audit (docs/KEY-AUDIT.md), C3 run_cache_key on the native front, C4 scoreboard harness. Mac seat (C5) needs John's Mac attached; nothing landed to verify yet.

STATUS — C — 2026-12-07 15:58 ET
Moved:
  C2 docs/KEY-AUDIT.md + docs/receipts/key-audit-2026-12-07.txt on disp-1207/c-hygiene 2ceeb2fafd (docs only, key-touching=no, TIER1 GREEN).
    - records/ must STAY in the key (D3): veil-page is the one packed program that reads records/ (eve's served stream keyed by
      HEAD:records; THE SESSION's dev image linked from records/), and gate.sh never runs `edit --dom`. PIN.md lines 3-4 are wrong.
    - test/ + dev-only dotfiles are read by no pack artifact; dropping them would have saved 1 of 3 mappable pack rebuilds since
      Dec 4; test/perf alone (D2) 0 of 3.
    - LARGER LEVER (integrator): .github/workflows/engine-prebuilt.yml has no actions/cache, so every CI pack starts from empty
      stores (~/.cache/vs/aot, ~/.cache/vs/pack-cache/<host>) and the pack's incremental design never runs there.
    - SIDE FINDING (B/integrator): main's src/vs/kernel/wasm/valuescript-dev.key = 919a8118a56dc79c-6903b446b53ee72c, but main's
      records tree is e9cacbe1de99a6c7 (6903b446 is c5b555e4be's). landed-image answers nil on main: every session-route compile on
      a fresh clone links its own dev image from records/ first. Re-land the dev image + key with the next records landing.
  C3 (ER-7) native front: `bin/vs test -v run_cache_key` -> PASS 66 passed, 0 failed (VERIFIED, this container, pinned linux pack,
    3:51 PM ET; cold run 296 s incl. the test program's own clang.wasm build). Builder A/B with a real second builder running now.
    mesh.c's run-cache key read statically (same name); not exercised: no pack ships vs-embed, so bin/vs never hands off to it on a
    fresh clone.
  ER-15: 8502a45061 17a4014604 7ab6206482 5174a8692d are ancestors of main (VERIFIED); no unpushed receipt on any remote branch. The
    box's local worktrees are not reachable from my container: NOT VERIFIED there.
  ER-10: zig remnants: none (VERIFIED: rg hits are a comment quoting "Drop zig entirely", the no-zig-anywhere test, an unrelated fixture).
For A (and anyone): the 429s from Maven Central hit the Clojure CLI's parallel fetches. Workaround that worked here: fetch the missing
  jars from Google's Central mirror, check the .sha1, place them in ~/.m2:
    curl -sf -o ~/.m2/repository/<path>.jar https://maven-central.storage-download.googleapis.com/maven2/<path>.jar
  (clojure 1.12.0, spec.alpha 0.5.238, core.specs.alpha 0.4.74). `clojure -M -e '(clojure-version)'` -> 1.12.0 after.
Next: C3 A/B receipt; C4 scoreboard (17/17, DONE, geomeans both routes, JVM arm live); C5/ER-10 Linux gate in a fresh clone with no cc
  on PATH, then the Mac script (docs/release/mac-seat.sh) for John.
Decisions needed from John: D2, D3 (my recommendation: keep records/; drop test/ + dev-only only if you want 1-in-3), D5, D11.
