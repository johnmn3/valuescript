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
