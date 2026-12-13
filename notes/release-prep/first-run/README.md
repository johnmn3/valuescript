# First-run profile, 9:32 AM ET

First-run profile (fresh clone, empty caches). Receipts are notes/release-prep/first-run/ on the branch.

**Setup.** origin/main 3298335813a; `git clone --filter=blob:none` into /workspace/rel-fresh took 111 s (the repo is 16 GB and private, so I skipped a full clone). XDG_CACHE_HOME, VS_AOT_CACHE and TMPDIR were fresh dirs under /workspace/rel-prep-cache. run1 got bigjob.lock at 9:10:29 AM ET (load1 7.7), and `bin/vs -e '(+ 1 2)'` ran under `strace -f -ttt -e trace=execve`.

**run1 result.** The first `-e` printed `3` and every traced process exited 0 by 9:11:39.646 AM ET, so the first run took **70.0 s**. The harness never got to the repeats: strace didn't return after its tracees exited (cause not found), and the run was killed at 9:24 AM ET on the coordinator's request. out/ held 12 files, plus 984 MB in prebuilt/.

| phase (from execve timestamps, t0 = 9:10:29.606 AM ET) | wall |
|---|---:|
| engine pack fetch: 3 gz parts by `gh api` (private repo), sha-checked (raw tar 1,029,283,840 B) | 19.8 s (6.8 / 6.1 / 6.8 s per part) |
| unpack: `gzip -dc \| tar`, then moves and seed_tools cp. pin.h has no linux ZST digest, so it took the gz path even though zstd is installed | 13.8 s |
| "preparing this install" 1/2, the `-e` evaluator (eval-any/instr/snap from prebuilt, `vs-aot --build` loads, no compiler) | 4.9 s |
| "preparing this install" 2/2, REPL start: two `bake-image` runs (host 7.8 s, engine 11.4 s), instrument steps, 3× `git diff --quiet HEAD` | 31.5 s |
| the eval itself (`vs-aot --host --term` repl-host, then exit) | 0.26 s |
| **total** | **70.0 s** |

No AOT compile and no clang/javac ran on the first `-e` (execve census: vs-aot 17, vs-load 14, git 20, gh 3). On first launch the notice also says "this tree pins a newer records release than the installed one; `vs upgrade` moves up". That's a gap: a fresh install is pointed at `vs upgrade`, which I didn't run.

**Repeats** (outside the lock, at 9:26 AM ET, load1 2.25, with VS_E_TIER=0 VS_AOT_NO_COMPILE=1): 224 / 168 / 164 / 173 / 206 ms. Repeat 1 rebuilt the fast evaluator in the background (about 1 s, from prebuilt) because the run-e-snap key includes the environment: VS_AOT_NO_COMPILE=1 made a second key, da46d259 next to 94ac5349. Once that was published, `hyperfine -N --runs 15` gave **18.3 ± 2.5 ms** (14.6–21.9). Warm meets ≤50 ms; the first run is 1,400× over.

u6's 43 s ("2/2 vs REPL start … 34 s") has the same shape without the fetch and unpack.

**Top contributors, and what removes each:**
1. REPL snapshot bake during the first `-e`: 31.5 s (45%). PLAN has no step that removes it. The 12-07 fix shipped the `-e` snapshot at a fixed size (vs-first-run-native.md, SNAP-PAGES), but the REPL's two bake-image runs still happen on the user's machine. Shipping the baked REPL image the same way, or not preparing the REPL on an `-e`, would remove it.
2. Engine pack fetch: 19.8 s for 1.03 GB raw. PLAN §2/§3 has the release store's per-host `native/<host>/<toolchain-id>/<base-sha16>.tar.zst`. §10 step 5's key narrowing avoids refetches but doesn't shrink the first one.
3. gz unpack: 13.8 s. PLAN §2 names .tar.zst; linux-x86_64's pin has `ENGINE_PREBUILT_ZST_SHA256 ""`.
4. Evaluator prepare: 4.9 s (the 12-07 change, prepared and not compiled).

**Gate runtime checks (fresh install, no lock):**
- `VS_RELEASE_PULL=0 bin/vs release check` → exit 0, 8.6 s: "RELEASE-CHECK: OK 0.9.5.65 · base 503c5facaf94d0e8 · chain 65 · caps libraries 175". It still pulled 67 blobs.

**Blocked:**
- `VS_TEST_DIR=test/vs VS_AOT_NO_COMPILE=1 VS_AOT_MAX_COMPILE=0 bin/vs test -v release_test` hit the 150 s timeout (exit 124). The name matched several *release_test files, and it started javac ×5 / java ×10. That was my mistake (MAX_COMPILE=0 lifts the cap), so I stopped it and left nothing running. release_test.vs (the G2/G5/G6 proofs) still needs a run under bigjob.lock once main moves.
- First-run repeats and the settle under the lock are waiting for main to move.
