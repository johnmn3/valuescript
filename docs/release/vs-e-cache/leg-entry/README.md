# vs -e on the leg: the warm entry a fresh clone hits (bazel-grok/jolt-clj-body-e-leg)

Provenance: John 7:06 PM ET 2026-11-30 (his Mac: a fresh clone's warm `bin/vs -e "(+ 1 2 3)"` took 2.3-2.6 s every
time); John 1:58 PM ET ("That should be ms"); coordinator 7:53 PM ET broadcast (the shared gate); coordinator 8:17 PM ET
(option (a), leg frozen).

Built:
- bin/vs: for `-e '<form>' [-q] [-- args]` on a tree with no native front, it keeps an entry at `<cache>/vs/run-e-leg/<cksum>`.
  - The entry holds the key, paths, stats, warn, e.wasm and e.cwasm.
  - Hit: the key and stat signatures match, so wasmtime runs `--allow-precompiled e.cwasm`.
  - Miss: the leg's own `compile` verb links the program, then `wasmtime compile`.
  - Anything else goes to the leg, unchanged.
- toolchain/eval-entry.vs: a WASI tool that writes the program (vs.main.read/eval-source) and the paths its compile reads (vs.main.compose/lib-chain).
- vs.main.read: last-form/eval-source moved there from vs.main.run, which keeps both names. The tool's compile went from 12m37s to 91 s.
- The front seed was re-minted on the box by the native front. The seed on 77056c3806 was already stale (build, fs, read, run, served and records changed since the last mint).
  - front.wasm is now 7,118,908 B, sha256 d8b2b6e96627ff14…
  - `vs: the front is the committed seed … (its sources unchanged)` shows on a cache with no front, and front.sources holds 28/28 after main 7895821ccc was merged.
- bazel/gen was regenerated at its producers.

Receipts:
- gate-fresh-clone.txt: a fresh depth-1 clone of a619523e6f (main 7895821ccc merged) with no aot/out and an empty XDG_CACHE_HOME, load 6.6.
  - Run 1 prints 6 in 1m57s.
  - Run 2 prints 6 in 52 ms.
  - 15 warm runs at load 9.8 took 29-43 ms (median 34). The bare wasmtime floor on the same e.cwasm is 25-38 ms.
  - The leg's own -e (VS_RUN_CACHE=0) takes 5.6-6.6 s.
- 03-correctness-leg.txt: 7/7 forms give the same out, err and rc with the cache off (the leg), on a miss and on a hit. This was taken at 6f2b42afe2, before the kernel-next merge, at load 30-75.
- checks.txt (6f2b42afe2): records 18819 stale 0 doubled 0, check-build-gen-fresh PASS, check-build-lock GREEN (3).
  - check-caps-drift is RED with 2 findings (docs/examples/lib greet.wasm, docs/examples/caps caps.wasm unbuilt on a fresh clone). Main gives the same RED.
  - After the merge, check-build-gen-fresh is PASS again (both halves).

Open: the coordinator's 9:11 PM ET condition (no new bash logic in bin/vs). See the mailbox STATUS of 21:2x ET.
