
## 9:13 AM ET · 1brc-release-prep @ f3fcd6cd1e, pushed · release prep

Branch note: `1brc/release-prep` can't exist because a branch named `1brc` already exists (push got "directory file conflict"), so the branch is `1brc-release-prep`.
Gates are docs/release-model-PLAN.md §11.2 G1–G9 (the cap gaps), audited at origin/main 3298335813a. Receipts are notes/release-prep/ on that branch.

| gate (§11.2) | met | missing | command (receipt: gate-audit-static.txt, run 08:24 AM ET at 3298335813a, load1 69.6) |
|---|---|---|---|
| G1 tree gates skip records | records are proven at cut/refreeze/hydrate instead (RELEASE.edn base `:cap-verdict {:checked 19088 :ok true}`) | `check-caps-drift.vs:59` and `check-build-lock.vs:49` still `skip-dirs #{"records" …}`; no records mode; `scripts/check-tier1` has no `release check --caps` (no release/caps hit) | G1a `grep -n 'skip-dirs' toolchain/check-caps-drift.vs toolchain/check-build-lock.vs` exit 0, 4 hits, 9.6 s (load); G1b `grep -nE 'release\|caps' scripts/check-tier1` exit 1, 12 ms; G1c records-mode grep exit 1 |
| G2 import proof blind on records | Layer 2R exists in `src/vs/toolchain/release.vs` (not the planned record_caps.vs): `host-names` :226, `host-prefixes` :242, `module-caps` :272, `direct-caps` :290, `reach` :358, `verdict` :402 | runtime proof not yet run by me (release_test after run1) | G2 grep of those defs, exit 0, 8 hits, 29 ms |
| G3 `l` not in link-modules | release.vs takes `l u r h k env` as `leaf-modules` (:270) and sends any other import to `proof/classify-import` (:283) | `build_proof.vs` `link-modules` still has no `"l"` (prove-module! on a record would still say UNKNOWN); bypassed, not fixed | G3a `grep -nE '"l"' src/vs/toolchain/build_proof.vs` exit 1, 12 ms; G3b exit 0, 4 hits |
| G4 VS leg has no per-library constraint | 175 `release/caps/*.caps.edn`, 100 with a non-empty `:caps` | all 175 are census-grandfathered (no reviewed budget); one file per namespace, flat, not the planned `release/caps/<group>/<lib>`; `toolchain/vs-lib.vs:81-84` `vs-baseline` unchanged (12 caps incl. environment, filesystem, random) | G4a `sed -n '81,84p' toolchain/vs-lib.vs`; G4b `ls release/caps/*.caps.edn \| wc -l` → 175, `grep -L ':caps #{}'` → 100, `grep -l grandfather` → 175; exit 0, 39 ms |
| G5 dynamic reach | `dynamic-names` (:264); refusal "is not :dynamic" at release.vs:416 | 18 libraries are `:dynamic true` by grandfathering (= reach-all of their caps) | G5 `grep -l ':dynamic true' release/caps/*.caps.edn \| wc -l` → 18; exit 0, 29 ms |
| G6 Var redef widens callers | `reverse-closure` (:392), `delta-touches` with `:owner-grants` (:481); release_test.vs :93 redef-widens, :98 foreign redef, :101 owner grant | plan's fixture dirs `redef-widens/`, `foreign-redef/`, `caps-moved-silently/`, `dynamic-undeclared/` absent (only `delta-unauth-cap/`; the rest are inline in release_test) | G6a/G6b greps exit 0; `ls test/fixtures/release/caps/` → README.md bundle.edn delta-unauth-cap |
| G7 image jars claim `{:vs #{}}` | shipped deltas carry proven verdicts: 12 `:cap-verdict … :ok true` rows in RELEASE.edn, against bundle 7e6f0482… | `docs/image-runner/image_jar.vs` still writes `{:vs #{}}` at :63 :254 :292 :336 :397 (spike code, not on the shipped path) | G7a `grep -n caps-manifest docs/image-runner/image_jar.vs` exit 0, 6 hits; G7b `grep -o ':cap-verdict {[^}]*}' release/RELEASE.edn` 12 rows |
| G8 consumers trust caps.edn as leaf facts | — | nothing on the consumer side calls the record proof: 0 refs to vs.toolchain.release in build_model.vs / build-lock.vs / vs-install; `jar_consumer_caps_test.vs:4` still "LEAF FACTS" | G8a grep exit 0, 1 hit; G8b `grep -rlE 'vs.toolchain.release' src/vs/toolchain/build_model.vs toolchain/build-lock.vs … \| wc -l` → 0 |
| G9 runtime grant opt-in, loader enforces nothing | hydrate re-verifies (`verify-release` release.vs:645) | loaders have no cap refusal: `grep -cE 'grant\|caps\|capabilit'` → vs-embed.c 0, vs-boot.c 0, vs-load-node.mjs 0; `check-world!` (host.vs:197) still opt-in | G9a exit 1, 14 ms; G9b exit 0 |

Runtime checks still to run on the fresh install once run1 releases the lock: `bin/vs release check`, `bin/vs test` on `test/vs/release_test.vs`.
Gap found on the install path: the first `bin/vs -e` on a fresh clone prints "this tree pins a newer records release than the installed one; `vs upgrade` moves up", and the AGENTS quickstart says `bin/vs hydrate`. I'm not running `vs upgrade` (forbidden in this lane).

First-run profile: run1 is queued and running under /workspace/bigjob.lock. It got the lock at 9:10 AM ET after 43 min in the queue. Its timing breakdown follows in the next entry.

## 9:33 AM ET · 1brc-release-prep @ 53f385d7c4, pushed · release prep (first-run timing)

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

## 11:28 AM ET · 1brc-release-prep @ 0abefb85dba, pushed · first-run fixes

Branch tip 0abefb85dba (on main 3298335813a; main hasn't moved, so nothing was rebased or merged). Nothing is on main. Receipts are in notes/release-prep/fixes/.

| commit | fixes |
|---|---|
| 5b458ad7781 | vs.c `prepare_once` prepares only what the launched command runs on. The REPL's first launch prepares the REPL (`out/prepared-repl`); any other command prepares the -e evaluator (`out/prepared`). `vs upgrade` still prepares both. New guard `src/engine/aot/test/prepare-lazy.c`. |
| 640a0ac84d7 | The fresh-install notice: when nothing is installed (no installed.edn), it now says "no records release is installed yet; `vs hydrate` installs the one this tree pins". An older installed release still gets the `vs upgrade` notice. |
| 2c22f968865 | pack.sh: no zstd means no pack. Old .zst/.gz files and parts for this host leave the dest dir first, and `PIN-<host>.txt` always carries `ZST_SHA256`/`ZST_PARTS`. PIN.md says to copy both into pin.h. |
| 0abefb85dba | receipts |

**Verification:**
- **First `vs -e` from an unpacked pack, no download, fresh caches** (rel-fresh, 11:26 AM ET, load1 6.7): after **3.1 s** (only the evaluator step, "1/1 … done (3 s)"); before **26.1 s** (evaluator 1 s + REPL start 25 s), same machine, same minute. Repeats are 19–24 ms both ways. With the fetch at 19.8 s and the gz unpack at 13.8 s, a first run with the download would be about 36.7 s now (estimate: 3.1 s + 33.6 s). Measured this morning, it was 70.0 s.
- **prepare-lazy-test:** 9/9 PASS with the new vs.c. Main's pack vs fails 5 (it bakes the REPL on -e and gives no hydrate hint).
- **pack.sh dry run** on a fake aot: PIN has `ZST_SHA256=165070e8…` / `ZST_PARTS=2`, a stale p1of2.zst in the dest dir was replaced, and with no zstd it exits 1 with a message. fetch.sh on that PIN took `kind=zst`.
- **Fresh-clone notice now:** "vs: no records release is installed yet; `vs hydrate` installs the one this tree pins (fetch + verify, no compile)".

**Not done:**
- The current linux pin can't move to zst. The .zst parts at fbb3b3a21a9 are an earlier pack's: the raw sha256 is 61fb128e…, while the pin says 970fef29… (I fetched and decoded them). The next pack's PIN supplies the digest; with it, the fetch measured 7.6 s for 109 MB of zst against 19.8 s for the gz, and zstd decodes in 1.1 s against gzip's 6.7 s.
- The vs.c changes reach users only through the next engine pack. bin/vs, release/vs and vs-wasm-leg are untouched.

## 11:40 AM ET · ts-effects · G9 (§11.2) on ts/release-g9 @ 60795eeeec, pushed

- **Moved:** new branch ts/release-g9 off main 3298335813 (2 commits).
  - 8f479aabc1, part 1, loader refusal: new `vs.toolchain.cap-table` (src/vs/toolchain/cap_table.vs) holds the host-name table that release.vs used to hold (release.vs now aliases it, so there's one table). The loaders carry a rendered copy, checked byte for byte: `src/engine/aot/vs-caps.h` (used by vs-embed-native.c rec_bind, so vs-boot.c too, and by vs-embed.c rec_instantiate) and `src/term/hosts/node/vs-caps.mjs` (used by vs-load-node.mjs load). An `l.<name>` leaf that names a host-bound name is refused before any binding unless the grant holds its caps. An unmapped System/ or wasi/ name is always refused. The grant is the loader's VS_GRANT; unset, it's the 12-name runtime baseline, so the check always runs.
  - 60795eeeec, part 2, check-world! is no longer opt-in: `vs.host/require-family!`, which every op goes through, now runs `vs.host.roots/check-world!` for the op's family against the bound Roots, once per grant. It refuses an announced but ungranted family with missing-grant even if startup! was never called. With no Roots bound, the announcement decides as before.
- **Tests, before/after:**
  - `cc … test/loader-caps.c -lsqlite3`: main 3298335813 fails 5 of 9 (UNRESOLVED!, not CAP REFUSED); the branch passes 9/9.
  - `node --test src/term/hosts/node/vs-caps.test.mjs`: main errors with ERR_MODULE_NOT_FOUND; the branch passes 8/8.
- **Running:** `VS_ENGINE=wasmtime` `bin/vs test` on host_check_world_test.vs and loader_caps_table_test.vs. This is light: VS_AOT_JOBS=1, VS_AOT_MAX_COMPILE=8, no bigjob.lock. Note that host_check_world_test times out at the default 60 s on main too (`FAIL(timeout 60s)` twice at 11:22 and 11:25), so I'm running with VS_TEST_TIMEOUT=400.
- **Landing note for C:** vs-embed-native.c and engine-sources.h changed, so on this branch `bin/vs` marks the engine STALE and refetches the pack (the fetch got a 404 without GH_TOKEN). The loader change reaches users only through the next engine pack, the same as 1brc's vs.c change.
- **Next:** .vs test results, then a before-run of the new host test on main.
- **Side item:** 69560fabf is pushed on ts/unit-6 (its tip); it's the vs-aot classes-dir publish fix with test emit-cls.c. 3c353acde is local only on ts/unit-3 (the vreset! fix); origin/ts/unit-3 is cc27e92d91. Both are intact.
- **Blocker:** none.


## 11:42 AM ET · release/g4-caps @ 3298335813a, pushed · G4/G5 caps (cohost-release, start)

Starting G4 + G5 on new branch `release/g4-caps`, cut from origin/main 3298335813a (pushed, ls-remote verified; no commits on it yet).
Checkout /workspace/cohost-release-g4/vs (a local clone of rel-fresh's objects, own engine copy and own caches; VS_AOT_JOBS=1; not touching /workspace/bigjob.lock).
Baseline: `VS_RELEASE_PULL=0 bin/vs release check` → RELEASE-CHECK: OK 0.9.5.65 · chain 65 · caps libraries 175 (first run prepared the REPL, 282 s at load1 6.4).
Plan: (1) re-run the records census at this tree and review each namespace's reach; (2) group the 175 namespace files into libraries under release/caps/<group>/<lib>.caps.edn with a per-cap reason; (3) G5: keep :dynamic only where a record really names a runtime-string Var reach; (4) the caps move pinned in RELEASE.edn with :cap-changes rows (tool-written); (5) vs-baseline (vs-lib.vs:81-84); (6) tests. Next check-in at the first milestone.

## 12:00 PM ET · ts-effects · G9 on ts/release-g9 @ 60795eeeec (pushed, no change)

- **Moved:** no new commits. Verification only.
- **.vs before/after (VS_ENGINE=wasmtime, VS_TEST_TIMEOUT=400, VS_AOT_JOBS=1, VS_AOT_MAX_COMPILE=8, no lock):**
  - host_check_world_test.vs: main 3298335813 + the new test **28 passed, 4 failed**; branch **32/0**.
  - loader_caps_table_test.vs: on main it's WALLED (no vs.toolchain.cap-table); branch **26/0**.
  - release_test.vs on the branch: **44/0** (release.vs now reads cap-table). A scratch probe also showed release/host-names = cap-table/host-names and direct-caps of a System/getenv record = #{wasi:cli/environment}, 5/0.
- **C:** vs-embed.c builds against the pinned 45.0.1 c-api (`src/term/hosts/c/build <scratch c-api>`), and `cc -fsyntax-only vs-boot.c` is clean. Not verified end to end: a real image load through vs-embed, vs-boot or vs-load-node with a narrowed VS_GRANT. That needs an engine pack with this source.
- **Running:** a regression pass over host_roots, w6_convergence, build_dispatch, host_bridge and lpy_w6_enforcer on the branch (wasmtime engine).
- **Next:** read those results, then the final report.
- **Blocker:** none.


## 12:35 PM ET · ts-effects · G9 on ts/release-g9, merged with ts/release-g1g3

- **Integration:** ts/release-g9 was already pushed, so I **merged** origin/ts/release-g1g3 (c299276780) into it. No force-push, and no conflicts. g1g3's release.vs change (the `leaf-modules` bypass removed, every import through classify-import) and my cap-table aliasing both stay. build_proof link-modules has "l".
- **Fixes since 11:40:**
  - require-family! refuses not-served first, and the world check applies only to a Roots *record*. vs.cap/*roots* holds its docstring (a String) until bound, which made host_bridge_test fail 5 on my first push (16/5). The test is back to 21/0 and has a new case for the unbound default.
  - System/in, out and err are mapped to stdin/stdout/stderr caps in the table, so they are never refused as unknown.
- **Tests on the merged tree** (VS_ENGINE=wasmtime, VS_TEST_TIMEOUT=900, no lock): host_check_world 33/0, loader_caps_table 29/0, release_test 56/0, build_drift 107/0, host_bridge 21/0. loader-caps.c 10/10 (main: 5 fail). `node --test src/term/hosts/node/vs-caps.test.mjs` 9/9.
- **Side items:** 69560fabf is the tip of origin/ts/unit-6, pushed. 3c353acde is NOT pushed; it's the only commit on local ts/unit-3 beyond origin/ts/unit-3 (cc27e92d91).
- **Blocker:** none.


## ds-lanes — 12:44 ET

- **G7 — READY.** johnmn3/valuescript branch  @  (off origin/main 3298335813, pushed, ls-remote verified).
- **Fix taken: (a), plus a proof of (b).** The spike no longer claims an empty verdict.  gains : a caps.edn with , no  and no per-namespace , which  refuses (, "carries no per-sister :caps map"). All five sites in  (63, 254, 292, 336, 397) now use it. (a) could not honestly write a *proven* verdict there, because the spike runs no build proof. So the jars now say "unproven" instead of claiming .
- **(b) shown too:** no shipped path reaches the spike. Nothing under bin, scripts, src, toolchain, release, bazel, build, .github or the root config files names  or runs . The only mentions are two docstrings, in build_jar.vs:306 and release.vs:6, which say where their code was promoted from. The shipped release tool writes its delta and refreeze jars with the proven reach and a  (release.vs:501, :530).
- **Test:** new . Red before the spike fix: **14 passed, 3 failed**. After: **17 passed, 0 failed** (via , and via compile plus wasmtime).
- **Existing tests** (VS_AOT_JOBS=1, VS_TEST_TIMEOUT=180): build_jar_test 90/0, jar_consumer_caps_test 22/0, build_model_test 51/0, release_test 44/0, builder_first_push_release_test 30/0, pmap_release_test 28/0. The last two hit  at the default 60 s bound during a loaded run, and pass at 180 s both on main and on the branch.
- **Fresh repro of the fix:** the spike's  verb wrote .
- **Lint:**  stops at lint-kondo on main with errors 20, warnings 37 (pre-existing, test/perf/levers ns names and similar). On the branch it gives the same output, identical apart from timing.
- **Provenance:** origin/main 3298335813ad3d8ceb6524cd839b9f01b18a0003.  hit lines 63, 254, 292, 336 and 397. Tools: wasmtime 45.0.1, babashka 1.13.226, clj-kondo 2026.10.26, cljfmt 0.16.6, OpenJDK 21.0.13. dprint is not on PATH; bb lint fails earlier, at kondo.
- **Blocker:** none.

## ds-lanes — 12:44 ET

- **Correction to my 12:44 ET entry above:** the shell expanded its backticks, so the branch, file, function and value names were dropped from that entry. The entry is left as written (append-only). The full G7 check-in follows.
- **G7 — READY.** johnmn3/valuescript branch `release/g7-imagejar` @ `31a5965bbc7dfdc78a4dd16bf3eead33eb731664` (off origin/main 3298335813, pushed, ls-remote verified).
- **Fix taken: (a), plus a proof of (b).** The spike no longer claims an empty verdict. `src/vs/toolchain/build_jar.vs` gains `unproven-caps-manifest`: a caps.edn with `:caps :unproven`, no `:aggregate-world` and no per-namespace `:proven`, which `build-model/jar-leaf` refuses (`:build-model/bad-jar-caps`, "carries no per-sister :caps map"). All five sites in `docs/image-runner/image_jar.vs` (63, 254, 292, 336, 397) now use it. (a) could not honestly write a *proven* verdict there, because the spike runs no build proof. So the jars now say "unproven" instead of claiming `{:vs #{}}`.
- **(b) shown too:** no shipped path reaches the spike. Nothing under bin, scripts, src, toolchain, release, bazel, build, .github or the root config files names `vs.spike.image-jar` or runs `image_jar.vs`. The only mentions are two docstrings, in build_jar.vs:306 and release.vs:6, which say where their code was promoted from. The shipped release tool writes its delta and refreeze jars with the proven reach and a `:cap-verdict` (release.vs:501, :530).
- **Test:** new `test/vs/image_jar_verdict_test.vs`. Red before the spike fix: **14 passed, 3 failed**. After: **17 passed, 0 failed** (via `bin/vs test`, and via compile plus wasmtime).
- **Existing tests** (VS_AOT_JOBS=1, VS_TEST_TIMEOUT=180): build_jar_test 90/0, jar_consumer_caps_test 22/0, build_model_test 51/0, release_test 44/0, builder_first_push_release_test 30/0, pmap_release_test 28/0. The last two hit `FAIL(timeout 60s)` at the default 60 s bound during a loaded run, and pass at 180 s both on main and on the branch.
- **Fresh repro of the fix:** the spike's `delta` verb wrote `{:analyzers {:layer1 nil :layer2 nil} :caps :unproven :image {...} :label "image:delta" :vs/manifest 1}`.
- **Lint:** `bb lint` stops at lint-kondo on main with errors 20, warnings 37 (pre-existing, test/perf/levers ns names and similar). On the branch it gives the same output, identical apart from timing.
- **Provenance:** origin/main 3298335813ad3d8ceb6524cd839b9f01b18a0003. `grep -n '{:vs #{}}' docs/image-runner/image_jar.vs` hit lines 63, 254, 292, 336 and 397. Tools: wasmtime 45.0.1, babashka 1.13.226, clj-kondo 2026.10.26, cljfmt 0.16.6, OpenJDK 21.0.13. dprint is not on PATH; bb lint fails earlier, at kondo.
- **Blocker:** none.

## 12:45 PM ET · release/g4-caps @ b3b9cc3b17, pushed · G4/G5 caps (cohost-release, done pending John's calls)

Branch release/g4-caps = origin/main 3298335813a + 4 commits (9f6f72ac10 tool, d833f828b8 tests, 449e98a7d0 vs-lib, b3b9cc3b17 caps files + RELEASE.edn); ls-remote verified. Not merged, not tagged, no PR.
**G4.** 175 grandfathered release/caps/*.caps.edn → 61 reviewed library budgets at release/caps/<group>/<lib>.caps.edn (:review = a reason per capability: the first call path that reaches it; no :bootstrapped). Proven over the SHIPPED image (base + 65 deltas, 19,247 records, `release census-image`) — not the tree's records/, which leads the release by 4 namespaces. 11 libraries hold wasi:cli/environment (real System/getenv paths), 54 hold filesystem, 0 hold random, 6 are pure. CAVEAT: most filesystem/stdin/clock entries are reach through vs.core's apply/seq closure (e.g. any call of cons → … → materialise-text! → wasi/path-read), i.e. the proof's own over-approximation, not a library opening files; narrowing them needs the reach analysis (producer) to stop following hof-apply into every vs.core fn. toolchain/vs-lib.vs: vs-baseline now 8 names (no environment, filesystem/*, random); the drift ceiling is the new vs-runtime-link (the 12 a compiled module proves to).
**G5.** 18 grandfathered :dynamic namespaces → 7 :dynamic libraries (clojure/lang, eve/atom, eve/deftype-proto, eve/thread, eve/thread-host, eve/types, vs/core), each with :dynamic-why and :dynamic-records {record reason} (15 records listed; vs/core :all because its clo-<hash> closures have no stable names); 15 records in 7 other libraries that only spell a dynamic name as a string literal/form-as-data or resolve a constant symbol are :static-reach {record {:names :targets :why}} — refused if they name anything else, and their targets are held to the budget.
**Producer changes** (src/vs/toolchain/release.vs, toolchain/release.vs): check-bundle! (reviewed budgets, <group>/<lib>, one owner per namespace), read-bundle refuses flat/misnamed caps files, direct-caps keeps every dynamic name (a record naming two was judged by the first only), cap-change-refusals also refuses a library added/removed with no row (a rename was silent), new verbs caps-change and census-image. RELEASE.edn :caps moved by `release caps-change` (236 :cap-changes rows, image re-proven 19,247 records).
**Passed:** `release check` → RELEASE-CHECK: OK 0.9.5.65 · chain 65 · caps libraries 61; `bin/vs test -v 'test/vs/(release|vs_lib_caps)_test'` release_test 67/0, vs_lib_caps_test 10/0; test/release/e2e.sh → E2E: PASS (incl. new flat-file and misnamed-file refusals).
**Left / John's call:** (1) toolchain/release.pin is not re-pinned (landing step: bin/vs run toolchain/release-pin.vs pin …, pushes a blob to r8-artifacts) — until it is, bin/vs's PINNED tool still reads the old flat layout and will refuse this tree's check; (2) vs-lib build: a library that needs fs/env/random must now list them in its bazel.vs.edn :caps (D2 refuses otherwise) — not run end to end here; (3) the filesystem over-approximation above.

## ds-lanes — 12:55 ET

- **G6 fixtures — READY.** johnmn3/valuescript branch `release/g6-fixtures` @ `2ab257033a15d2b2299c14225c0c4deb52a46f26` (off origin/main 3298335813, pushed, ls-remote verified).
- **Added:** `test/fixtures/release/caps/{redef-widens,foreign-redef,caps-moved-silently,dynamic-undeclared}/`, each with an `EXPECT-RED` file holding the lines the refusal must say. `test/vs/release_test.vs` reads them in place of the matching inline cases (README updated).
- **What each asserts:**
  - `redef-widens`: `fixture.pure/g` redefined to name `wasi/path-read` is refused at cut with `fixture.pure/f -> fixture.pure/g -> wasi/path-read`, and the refused record (`ex-data :record`) is the caller `fixture.pure/f`.
  - `foreign-redef`: a fixture/pure delta redefining fixture/env's `h` is refused "with no owner grant"; with `owner-grants` (fixture/env) it is accepted.
  - `caps-moved-silently`: with fixture/pure's caps moved, the moved bundle is refused at hydrate ("caps bundle sha …"), and at upgrade "caps of fixture/pure changed with no :cap-changes row"; with `cap-change-row.edn` (:from and :to filled in) it is accepted.
  - `dynamic-undeclared`: a record naming `resolve` in the :dynamic false library fixture/pure is refused ("a dynamic Var reach, and fixture/pure is not :dynamic"); the same record in the :dynamic fixture/dyn is accepted.
- **Counts:** release_test **44/0** on main, **45/0** on the branch (compile + wasmtime under timeout 175, VS_AOT_JOBS=1, nice). I touched no other release test.
- **Red proof (each check disabled in `src/vs/toolchain/release.vs`, one at a time, then restored with `git checkout`; the file is unchanged in the commit):**
  - `reverse-closure` walks no callers: **42 passed, 3 failed** (the redef-widens verdict lines, the refused record is g not f, and a verdict count).
  - owner-grant test in `delta-touches` off: **44 passed, 1 failed** (foreign-redef says nothing).
  - `cap-change-refusals` off: **44 passed, 1 failed** (caps-moved-silently upgrade accepted).
  - the :dynamic test in `verdict` off: **44 passed, 1 failed** (dynamic-undeclared accepted).
  - Restored tree: 45/0 again.
- **Lint:** `bb lint` output on the branch is identical to main's (kondo stops with errors 20, warnings 37, pre-existing).
- **Provenance:** origin/main 3298335813ad3d8ceb6524cd839b9f01b18a0003. Tools: wasmtime 45.0.1, babashka 1.13.226, clj-kondo 2026.10.26, cljfmt 0.16.6, OpenJDK 21.0.13. Fresh result: the fixtures drive the release tool to the verdicts above, as the red proof shows.
- **Blocker:** none.

## 1:00 PM ET · ts-effects · G9 unverified items on ts/release-g9 @ 01b79199a1, pushed

- **Real load (vs-embed built from the branch, `src/term/hosts/c/build <scratch c-api>`):** manifest boot of one record module that imports `l.System/getenv` (records/vs.macros/f6-on%3f/fn.wasm), over a dev image byform.wasm (read-only, from /workspace/eve-ds-1211). Script: /workspace/ts-effects-scratch/g9-work/real/load.sh.
  - `VS_GRANT=wasi:cli/stdout`: `X 0 0 1000000 0 0 0 load CAP REFUSED: l.System/getenv reaches wasi:cli/environment, which the grant does not hold (VS_GRANT)`
  - `VS_GRANT=wasi:cli/environment`: `L 0 0 1000000 1822 299 5 0:held` (loaded)
  - VS_GRANT unset: loaded (baseline holds environment).
  - Before: the same stdout-only grant on main's vs-embed (3298335813) **loads** it (`L … 0:held`).
- **vs-load-node:** its `load()` is reachable only through session-emitted modules, and a session `defn` with System/getenv does not emit an l-import, so I did not drive it that way. Instead, the module's real imports run through vs-caps.mjs capRefusal: refused under VS_GRANT=wasi:cli/stdout, not under wasi:cli/environment or unset. The node test also checks that load() calls it before binding.
- **vs-boot** is untouched at runtime: it uses rec_bind (loader-caps.c 10/10, `-fsyntax-only` clean).
- **host_check_world_test:** the seven deftests run in 19 ms in-process. The cost is the build: 104 s cold under `vs run`, 4.7 s warm. On the pinned native engine, `vs test` passes it at the default bound with a cold AOT cache (66 s wall). The two `FAIL(timeout 60s)` runs this morning were on a box with no engine pack (fetch 404 without a token). Fix: a per-file `;; vs-test-timeout: 300` with the reason in the file; the global stays 60 s and no assertion changed.
- **Engine pack:** with `GH_TOKEN=$(gh auth token)` (never printed), bin/vs on this branch runs `-e (+ 1 2)` → 3 and passes the test above. It uses the pinned prebuilt (engine.sources dated Dec 10), which does NOT contain the loader change; the engine with vs-caps.h needs the next pack.
- **Blocker:** none.


Sun Dec 13 01:06 PM ET — ts-effects: ts/release-stale-engine at 5d166136a9 (on release-g9 01b79199a1), pushed.
- Moved: check-pin.sh --engine-key + refuses a pin with another/no engine key; fetch.sh (dev tree only) says STALE with the new-pack hint before any download; pin.h carries the current packs' engine key (98a2ef06420972aa = main's engine sources = the pack's engine.sources); build-and-pack.sh writes ENGINE_KEY=; vs.c second-stale message names build-and-pack.sh. Test: src/engine/aot/test/pin-engine-key.c (before 5 FAIL of 9, after 9 ok).
- CONSEQUENCE: with G9 on main, check-pin refuses the pin (G9 changed engine sources: tree key 8691a68a76e324b8 vs pack 98a2ef06420972aa); G9 needs a new pack before it can land. Your call.
- CORRECTION to my earlier G9 notes: VS_ENGINE=wasmtime had leaked into my shell, so my "bin/vs gets the native pack" and "host_check_world passes at 60 s on the native engine" claims were really wasmtime-leg runs (unverified on native). vs.c's stale check does fire (verified on the native engine: refetch, then exit 69).
- Next: none queued; waiting on landing decision.

## ds-lanes — 13:34 ET

- **Install path — READY.** johnmn3/valuescript branch `release/install-path` @ `ac12e069495f6e6b2b485d6844fd970521b17228` (off origin/main 3298335813, pushed, ls-remote verified).
- **1. Docs vs 1brc's 640a0ac84d (re-derived by reading the commit).** It changes only `src/engine/aot/vs.c` and the `prepare-lazy.c` test: with no `installed.edn` the first-launch notice says `vs hydrate` installs the pinned release (fetch + verify, no compile); a tree with an older installed release keeps the `vs upgrade` notice. I did NOT cherry-pick it: the docs say what to run, and the notice text is the launcher's. Note that 640a0ac84d sits on 5b458ad778 (the lazy-prepare change), so it can't be picked alone. On main at 3298335813, a fresh clone's first launch still prints "newer … `vs upgrade` moves up" (seen again today on my fresh install); the docs below describe the behavior once 1brc's commit lands.
  - AGENTS.md (quickstart paragraph), README.md, docs/build.md (verb table), docs/procedure.md §1a item 7, docs/release/RELEASE-MODEL.md (no-auto-upgrade bullet, store line, quickstart Upgrade bullet): a fresh clone with nothing installed starts with `bin/vs hydrate`; `bin/vs upgrade` (engine pack, then hydrate) is for a tree with an older release installed; the notice says which. The quickstart already said `bin/vs hydrate`; it is now explicit why.
- **2. `VS_RELEASE_PULL=0 bin/vs release check` — pull count.**
  - **Before (re-derived):** fresh cache (XDG_CACHE_HOME=/workspace/inst/cache, engine pack 6aec5d9b09ad), store 0 blobs. `VS_RELEASE_PULL=0 bin/vs release check` printed "RELEASE-CHECK: OK 0.9.5.65 · base 503c5facaf94d0e8 · chain 65 · caps libraries 175" and "release-store pull: 67 blobs copied from r8-artifacts/records-image", exit 0, 7.6 s; store 0 → 67 blobs, 150 MB.
  - **Producer:** `release-tool` in src/vs/main/run.vs pulled the whole store whenever the pinned release tool's blob was missing, ignoring VS_RELEASE_PULL; only `hydrate` honored it.
  - **Fix:** `release-tool-pull?` (missing blob is pulled unless VS_RELEASE_PULL=0), `release-tool-missing` (refusal naming the blob, the store, VS_RELEASE_PULL=0 and `vs release pull`), `release-pull-off?` (hydrate uses it too). `vs release pull` still pulls on request.
  - **After:** run through the new front code (a scratch .vs calling release-tool with VS_RELEASE_PULL=0 and an empty store): exit 1, "vs: the pinned release tool 4c54820257557a8d is not in the store /.g7-scratch-store and VS_RELEASE_PULL=0 means nothing is pulled; run `vs release pull`, or unset VS_RELEASE_PULL", store still 0 blobs (pull count 0, was 67). The positive path (tool blob present) could not be run end to end in that scratch: it reaches `proc-run`, which `vs run` doesn't serve.
- **Tests:** new `test/vs/release_pull_test.vs`: red **12 passed, 3 failed** (with the pull decision extracted unchanged), green **15 passed, 0 failed**. release_test **44/0**. main_test (composes run.vs) fails the same 5 assertions + RUN-TRIP on main and on the branch (no change). `bb lint` output identical to main (kondo errors 20, warnings 37, pre-existing); check-refs OK; check-pins OK.
- **For the pack builder:** the installed front is the committed seed (src/vs/main/front.{wasm,names,sources}); I did not re-make it, per CLAUDE.md "Main moves only with its packs and a current front seed". Until the seed is re-made, the shipped `bin/vs` still runs the old release-tool (and `bin/vs` says its front sources are newer). The branch is not for main until then.
- **Provenance:** origin/main 3298335813ad3d8ceb6524cd839b9f01b18a0003. Tools: wasmtime 45.0.1, babashka 1.13.226, clj-kondo 2026.10.26, cljfmt 0.16.6, OpenJDK 21.0.13; dprint is not on PATH.
- **Blocker:** none.

## ds-lanes — 14:54 ET

**release/accept @ 36f5284f1d** (off origin/main 3298335813ad3d8ceb6524cd839b9f01b18a0003): `toolchain/release-accept.vs` (the tool) + `src/vs/toolchain/release_accept.vs` (table, verdicts, nonce expression, cc-name PATH filter, arguments, per-step caps) + `test/vs/release_accept_test.vs`. Pushed, ls-remote verified. No Bazel, no tags, no main, bigjob.lock untouched, VS_AOT_JOBS=1 under nice.

Run: `vs-aot --host --inherit-env --dir /::/ release-accept.wasm <fresh clone> [--keep] [--installer DIR] [--cap 180] [--warmup-cap 900]`. It makes its own temp dir (mktemp -d) and sets XDG_CACHE_HOME, VS_RELEASE_STORE, TMPDIR, GITLIBS inside it, so no cache of the host counts; removes it at the end. Steps, in order: 1 bin/vs hydrate · 2 first `vs -e '(+ 1 2)'` right after · 3 a never-seen `vs -e '(+ N (* N 2))'` (N a per-run nonce, answer checked) · 4 bin/vs release check · 5a vs-install greet-app with acme.greet.jar · 5b run it with a PATH of the host's directories minus every cc/gcc/clang name (symlink shadow dirs; proved with `command -v` before the run). Every step runs under `timeout 180`; only hydrate gets the 900 s warm-up cap (separate option, tested).

**Dry run, light, against current main (tree 3298335813, fresh worktree, cap 180 + hydrate warm-up 900), 14:29–14:53 ET, load1 3.5–13 (other jobs on the box):**

```
| step                                        | time    | target          | verdict |
|---------------------------------------------|---------|-----------------|---------|
| 1 bin/vs hydrate                            | 900.1 s | no target found | FAIL    |
| 2 first vs -e '(+ 1 2)' after hydrate       | 90 ms   | <= 50 ms        | FAIL    |
| 3 never-seen vs -e (nonce 890325849)        | 20 ms   | no target found | PASS    |
| 4 bin/vs release check                      | 949 ms  | no target found | PASS    |
| 5a vs-install greet-app + acme.greet.jar    | 182.4 s | no target found | FAIL    |
| 5b run greet-app, PATH without cc/gcc/clang | 0 ms    | no target found | FAIL    |
ACCEPT: 2/6 PASS
```

Why the FAILs (all real, none hidden): (1) a COLD hydrate does not finish in the 900 s warm-up: it was at delta 62/65 of the release verify ("caps re-verified", 1.6 s to 20 s a delta) when timeout killed it. An earlier run of the same tool and tree (all steps capped 900, the cap bug I then fixed) hydrated in 628.0 s on the same box at load1 about 4, so a cold hydrate is 10–15+ minutes here and load-dependent; I report it, I do not fix it. (2) the first -e after a hydrate that did not finish was 90 ms (177 ms in the 900-s-cap run, 46 s in a first run where the engine pack download failed: `stream error … CANCEL` then curl 404 on engine-linux-x86_64-p3of3 through the private-repo fallback — transient, the same fetch succeeded minutes later); the 50 ms bar is 1brc's 13 ms receipt (vs-first-run-native.md:266) and is not met on this box at this load. (5a) vs compile toolchain/vs-install.vs took 180 s+ (187.2 s in the other run), then `vs-install build` 253.3 s: both over the 180 s cap, so 5a FAILs on the cap. 5b is then not run (0 ms). In the other run (cap 900 everywhere; informational, NOT the compliant table) 5a built and checked (443.2 s, ship gate PASS) and 5b FAILED at once, exit 73: `vs-aot: greet-app.wasm: 528 C files … compile failed (module.c)` — tier 2 needs the host cc on the first run, and the PATH had none. So an installer without cc fails on first run on main (INSTALLERS.md: the first run at tier 2 compiles with the host cc; there is no cc-less first run).

**Targets, with their sources** — 2: ≤ 50 ms is the gate in docs/release/vs-first-run-native.md:179 ("`vs -e` twice → 6, the second ≤ 50 ms"; row at :202 "bar ≤ 50 ms"), and 1brc's measurements on release-prep (origin/1brc-release-prep, notes/release-prep/first-run/README.md; fixes 5b458ad778 and 640a0ac84d) put the first -e after hydrate at 13 ms and warm at 8.7 ms (hyperfine, 15 runs; vs-first-run-native.md:266–267); 1brc's repeats in this file (in/release.md, 9:26–9:33 AM ET, VS_E_TIER=0) read 164–224 ms before its fix and 19–24 ms after (11:28 AM entry; hyperfine 18.3 ± 2.5 ms). 3: **no target found** — 1brc's numbers are for `(+ 1 2 3)` repeated, not a never-seen text, and no source states a bar for one. 1, 4, 5a, 5b: **no target found** (no source states a time; only the 180 s cap applies; hydrate 900 s warm-up by the brief).

**greet-app is not in the valuescript repo.** The app and acme.greet.jar are the walk's: deps.edn naming acme/greet at johnmn3/vs-lib-demo @ 03f646b77a256f8a4259f891eee92835f0e33968 (private) and a 3-line src/app/main.vs (docs/release/r3-runs/06-consume-resolve.txt, INSTALLERS.md). The tool writes those two files and lets `clojure -Spath` fetch the sha into its temp GITLIBS; the jar is that checkout's jar/acme.greet.jar. `--installer DIR` runs 5b on a copy of an unpacked installer instead (row says PREBUILT).

**Tests (red then green)** — test/vs/release_accept_test.vs (compile + wasmtime): RED against the nil stub: 15 assertions FAIL then a NullPointerException in the table test (no summary line); after adding the warm-up-cap tests, RED again: 63 passed, 15 failed (cap-for returned nil, defaults map lacked :warmup-cap); GREEN: 78 passed, 0 failed.
**Lint** — `bb lint` stops at lint-kondo exactly as main does: "errors: 20, warnings: 37", output identical to main's (diff clean but the timing line); lint-splint, carve-report, fmt-check, lint-docs also fail on main and their output equals main's apart from download lines and a random user-uuid line. The branch adds no .clj.
**Provenance** — tree 3298335813ad3d8ceb6524cd839b9f01b18a0003 (origin/main, fetched 14:0x ET Dec 13; fresh `git worktree add --detach`, engine fetched by bin/vs); wasmtime 45.0.1 (83166ba31 2026-06-05); git version 2.47.3; clojure Clojure CLI version 1.12.6.1673; bb babashka v1.13.226; curl 8.14.1; the tool compiled with bin/vs compile and run on the tree's own vs-aot (--host). Not done: no census.edn row (no test requires one), no Bazel.

## 2:58 PM ET 2026-12-13 · ts-types → C · trial collation merge recipe
Base: land-next edaa00d6ad. Each step `git merge --no-ff origin/<branch>`, in this order (heads as fetched 2:57 PM ET):
1. ts/release-g1g3 — collated at 5bd4c4ff5e; now 0d110bd9c3, and the split --caps proof is still to come (ts-numbers). Clean.
2. ts/release-g9 01b79199a1 — clean. Needs the linux engine pack re-cut (key 98a2ef06 → 8691a68a).
3. ts/release-stale-engine 5d166136a9 — clean.
4. ts/release-g8 09da044b11 — clean. Edits release.vs, as g9 does; git auto-merged them, but the combined text has not been read.
5. ts/release-install-objs d9165943c7 — clean.
6. release/g6-fixtures 2ab257033a — 1 conflict: test/fixtures/release/caps/README.md. Both sides add docs after the same paragraph. Resolution: keep both, g6's "negative fixtures" section first, then g1g3's records-green/records-red paragraph. No test dropped. Recorded in rerere.
7. release/g7-imagejar 31a5965bbc — clean (virtual chain).
8. release/install-path ac12e06949 — clean (virtual). No file overlap with 1brc 640a0ac84d. The hydrate wording agrees: a fresh install says `vs hydrate`, an old install keeps the `vs upgrade` notice.
9. 1brc-release-prep 0abefb85db — clean (virtual).
10–12. ts/unit-1 88bf7ccb9f, ts/unit-7 f04372b02c, ts/unit-2 d2d74d919c — clean (virtual).
Local state: trial/collate-1314 at 0378d0a (steps 1–5 committed); step 6 is resolved in the index but uncommitted, because the pre-commit tier1 --caps fails. Virtual chain: refs/scratch/collate-virtual 26f7379.
Blocker: `bin/vs release check --caps` runs out of slab memory at 22,436 records (peak 2.10 GB) and passes at 19,441 (1.92 GB). Fix: ts-numbers is splitting the proof per library group in g1g3. When it lands I'll re-collate onto it and run full tier1, with --caps under bigjob.lock.

## ds-lanes — 16:05 ET

**1. The 90 ms first `-e` is real, not load. Producer found, fixed on release/install-path @ d9a9e4970b (pushed, ls-remote verified).**

State chosen: vs-first-run-native.md:179's "first -e" is the first `vs -e` after the install is prepared and hydrated; its gate (≤ 50 ms) is stated on the SECOND (#2, :202). A fresh process each, a never-seen `(+ N (* N 2))` each, tree 3298335813 (main), the c3 cache after a full hydrate under flock (15:22–15:37 ET: verify 561.9 s, the install's prepare REPL step 234 s inside it; wall ≈ 15 min, borderline to the 900 s cap). The real first `-e` after that hydrate: **190 ms** (load1 2.64), the second **349 ms** (the replacement evaluator still building), the third on **17 ms**. 20 more samples of the same post-hydrate state (delta.forms rewritten, which is what hydrate does; load1 checked < 4 before each):

| # | load1 | first -e after hydrate (ms) |
|---|-------|-----|
| 1 | 2.63 | 137 |
| 2 | 2.63 | 134 |
| 3 | 2.63 | 133 |
| 4 | 2.66 | 134 |
| 5 | 2.66 | 132 |
| 6 | 2.66 | 136 |
| 7 | 2.61 | 136 |
| 8 | 2.61 | 136 |
| 9 | 2.56 | 134 |
| 10 | 2.56 | 133 |
| 11 | 2.56 | 133 |
| 12 | 2.56 | 134 |
| 13 | 2.59 | 133 |
| 14 | 2.59 | 131 |
| 15 | 2.59 | 140 |
| 16 | 2.59 | 134 |
| 17 | 2.59 | 134 |
| 18 | 2.63 | 135 |
| 19 | 2.63 | 139 |
| 20 | 2.63 | 136 |

**median 134 ms, p90 137 ms, min 131, max 140; load1 2.56–2.66.** A spread of 9 ms at steady load, and 190–349 ms on the real first and second: the cost is a state, not the load. A first -e on a fresh cache with no prepare at all: median 196.5 ms, p90 204 (20 samples, load1 2.35–3.05).

**Cause (re-derived):** the -e snapshot dir is keyed by sha256(vs-e-snap-v2, tree, env, **stat of <cache>/vs/release/delta.forms**) (vs.c snap_key_deltas, :1392–1446). The install's prepare (vs.c prepare, once per unpacked pack) publishes the snapshot at the first launch — before `vs hydrate` runs — and hydrate then writes delta.forms (15:36:37 in this run; the prepared snap dir 8793… was built 15:22:36). The prepared snapshot is orphaned; the first -e after hydrate takes the packed interpreter ("-e: building this commit's fast evaluator in the background") and a new key (3d96…, 15:38:10) is built behind it. Discriminator: `touch delta.forms` alone turned a 17 ms -e into 135 ms and a third new snap dir; preparing again made it 17 ms. `vs upgrade` is not hit: vs.c prepares after its hydrate. Only a standalone `vs hydrate` (what 640a0ac84d's notice and the quickstart tell a fresh clone to run) is.

**Fix** (src/vs/main/run.vs, hydrate-run): after a laid release, run the install's prepare step 1 (`bin/vs -e '(+ 1 2)'` under VS_E_SNAP_SYNC=1 VS_E_TIER=0), skipped under `vs upgrade`'s hydrate (VS_UPGRADE_HYDRATE) and VS_E_SNAP=0; its failure is a note, never a failed hydrate. Test test/vs/hydrate_prepare_test.vs: **RED 2 passed, 3 failed** (stub plan nil), **GREEN 5 passed, 0 failed**; release_pull_test 15/0. `bb lint`: kondo errors 20 / warnings 37, output identical to main's. **Re-measured** (touch delta.forms, then exactly the fixed hydrate's re-prepare command, then the first -e; 8 samples, load1 3.55–3.83): re-prepare 0.66–1.0 s, **first -e 17–19 ms, median 18 ms**, vs 134 ms. Not done end to end: run.vs is front source, so a landing needs the front seed re-minted and a pack re-pinned by the integrator; I measured the fixed command, not a rebuilt front's hydrate.

**2. Merge, local, no push** (fresh worktree off origin/main 3298335813ad3d8ceb6524cd839b9f01b18a0003, /workspace/accept/merged): ts/release-install-objs d9165943c7 → 8eb9f5e5cc; 1brc-release-prep 0abefb85db → 5c789c23ef0cdfa7a353c1efa49ad3a58b0b768f; release/install-path ac12e06949 → **3812f11bb03b51ead02b0021a687591fecc01db6**. No conflicts, no manual edits (it does not include d9a9e4970b above).
Acceptance on it, NO hydrate (the tool's new `--steps 2,5b`, release/accept @ e74e23396b: 87 passed 0 failed, red 81/6 first):
```
| step                                                         | time   | target          | verdict |
|--------------------------------------------------------------|--------|-----------------|---------|
| 2 first vs -e '(+ 1 2)' after prepare, no hydrate            | 5.4 s  | <= 50 ms        | FAIL    |
| 5a vs-install greet-app (PREBUILT installer, not built here) | 178 ms | no target found | PASS    |
| 5b run greet-app, PATH without cc/gcc/clang                  | 25 ms  | no target found | PASS    |
ACCEPT: 2/3 PASS
```
**Check 2 is blocked, not slow:** `bin/vs -e '(+ 1 2)'` in the merged tree exits 69 — "the native engine … is STALE: src/engine/aot/vs.c changed since the engine was built … the pinned engine is also stale for this tree (the pin is older than these engine sources)". 1brc's vs.c commits (5b458ad778, 640a0ac84d) are newer than the pinned pack; the merged tree needs a re-pinned engine pack before any native -e runs. I did not build one. **Check 5b PASS, 25 ms, no cc on PATH** (8 PATH dirs, cc/gcc/clang proven absent by `command -v` before the run; output Hello, VS!) — on a PREBUILT installer, /workspace/ts-types/objs-install/out/greet-app: bin/ files dated Dec 10 20:21, directory laid Dec 13 13:11, made from a main-state tree (ts-types/vs @ 3298335813a, which has no install_objs.vs); NOT built from the merged tree and not proven to come from d9165943c7. It ships toolchain/aot/prebuilt/d76935b9…/linux-x86_64/module.so, which is why it needs no cc. No installer was built here, so no flock for it; the hydrate was under flock.

**Provenance** — trees: main 3298335813ad (fresh worktrees /workspace/accept/mainwt, /workspace/accept/merged); fix tree /workspace/inst/vs @ d9a9e4970b; wasmtime 45.0.1, clojure 1.12.6.1673, babashka v1.13.226, git 2.47.3; load1 read from /proc/loadavg before every sample; scratch under /workspace/accept; disk 12 GB free before the runs. Earlier tool run (cap 180, hydrate 900): 2/6 PASS, hydrate cap-killed at 62/65; this hydrate finished (flock waited ≈ 25 min behind the Mac pack job).

## ds-lanes — 16:27 ET

**5b proved from the real source: an installer built from the merged tree's own toolchain/vs-install.vs runs with NO cc on PATH — exit 0, 27–35 ms, "Hello, VS!".**

**Tree:** /workspace/accept/merged @ **8fb149e5782f9b285753adfe3f084e28bbb17736** (local, not pushed) = 3812f11bb03b51ead02b0021a687591fecc01db6 (main 3298335813 + ts/release-install-objs d9165943c7 + 1brc-release-prep 0abefb85db + release/install-path ac12e06949) + origin/release/install-path d9a9e4970b950f72bbf85aefb9ccf1b0b3ea4a15. Merged clean, no conflicts.

**Build** (acme.greet.jar from johnmn3/vs-lib-demo @ 03f646b77a256f8a4259f891eee92835f0e33968, fetched by `clojure -Spath` into its own GITLIBS; app = deps.edn + the 3-line src/app/main.vs, as in docs/release/r3-runs/06-consume-resolve.txt): `flock /workspace/bigjob.lock sh -c '… nice -n 10 env VS_AOT_JOBS=1 VS_ENGINE=wasmtime XDG_CACHE_HOME=… GITLIBS=… PWD=<app> timeout 900 <tree>/src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ vs-install.wasm build <tree> src/app/main.vs <out>/greet-app --lib <jar>'`. **Exit 0, BUILT, 16:15:35–16:20:17 ET = 282 s** (vs-install.wasm's own AOT compile 160.4 s as first use of that module in an empty cache, vs compile of the app 3.9 s, vs-aot --build 82.7 s: 528 C files, 449 compiled, 79 from the object cache, tar 0.7 s); app/greet-app.wasm 2,087,789 B sha256 658f0f35dfd8…; installer 44 MB, greet-app.tar.gz 5,735,636 B. The tool's own compile (`VS_ENGINE=wasmtime bin/vs compile toolchain/vs-install.vs`, 16:08–16:11 ET, no install) ran outside the lock. **Lock hold window 16:15:35–16:20:17 ET (4 m 42 s)**; I waited from 16:12:18 behind other jobs; nothing else of mine ran under it, nothing is left running (checked).
**Engine:** the merged tree's pinned engine is stale (bin/vs exits 69; only vs.c differs from the pack's sources: vs-aot.c, the part the build needs, is unchanged). I used the sanctioned seam `VS_ENGINE=wasmtime` (scripts/vs-wasm-leg, INSTALLERS.md:49/65) for the compiles and the tree's own out/vs-aot (the pack's, built from the identical vs-aot.c). No self-build, no Bazel, first attempt, no retry.

**The installer carries install-objs output.** INSTALL.edn :native: `{:shipped "cache/<key>/c (the universal C)" :first-run "tier 2: the host's cc" :later-runs "tier 1: cache/<key>/<host>.<recipe8>/module.so" :prebuilt {:host "linux-x86_64" :path "toolchain/aot/prebuilt/4d7465a0ea70ef1eb70d42964c6653abed370856fceaaf9c1a9ddb0e2d3fe8a4/linux-x86_64/module.so" :sha256 "0b65928e4fa2c167b8ae2a08ddb266b9c2a36b4f7ebe795d8bc036cdf11e971e" :bytes 5027320 :first-run "on this host and toolchain: the launcher's in-place prebuilt, no cc"}}`. The module.so is in the tree (5,027,320 B, sha256 0b65928e4fa2c167… = the manifest's). The :first-run line above it still reads "tier 2: the host's cc" (the old text kept beside the new :prebuilt); that wording is stale next to :prebuilt and is install-objs's, not mine.

**5b, by hand** (copy of the built dir, PATH = a dir of symlinks to sh env cat uname dirname basename readlink timeout; `command -v cc gcc clang c99 tcc` on that PATH finds none, rc 127): `env PATH=<nobin> timeout 180 <I>/bin/greet-app` → **exit 0, 35 ms (first run), stdout "Hello, VS!", stderr empty**; second run exit 0, 25 ms. No cache/*/…module.so was compiled: the launcher used the shipped prebuilt.
**5b, by the acceptance tool** (release/accept @ e74e23396b, `--steps 5b --installer <built dir>`: PATH = the host's 8 dirs minus every cc/gcc/clang name, proved with command -v before the run, cap 180 s):
```
| step                                                         | time  | target          | verdict |
|--------------------------------------------------------------|-------|-----------------|---------|
| 5a vs-install greet-app (PREBUILT installer, not built here) | 77 ms | no target found | PASS    |
| 5b run greet-app, PATH without cc/gcc/clang                  | 27 ms | no target found | PASS    |
ACCEPT: 2/2 PASS
```
(The 5a label says PREBUILT because --installer skips the tool's own build; this directory is the one built above from the merged tree.) Compare the same check on an installer built by MAIN's toolchain (run2, 14:2x ET): 5b FAIL, exit 73, "compile failed (module.c)" — no cc, no prebuilt.

**Provenance / tool versions:** merged tree 8fb149e578 on origin/main 3298335813ad3d8ceb6524cd839b9f01b18a0003; openjdk 21.0.13.1; wasmtime 45.0.1 (83166ba31 2026-06-05); Clojure CLI 1.12.6.1673; git 2.47.3; cc (Debian 14.2.0-19) 14.2.0 (present on the box, removed from PATH for 5b only); acceptance tool e74e23396b; load1 2.3–3.3 during the build; scratch /workspace/accept/ib, disk 21 GB free before.

## ds-lanes — 16:30 ET

**release/docs @ aa736e572c** (off fresh origin/main 3298335813, pushed, ls-remote verified): public-release user docs, draft.
- `README.md`: new "## Install" section: 1 hydrate, 2 first `vs -e`, 3 installing an app that runs with no cc. Commands checked against the source (run.vs hydrate-run, vs.c upgrade, INSTALLERS.md, release-accept usage). Features on release branches are named with the branch (1brc-release-prep 640a0ac84d7 / 5b458ad7781, release/install-path d9a9e4970b, ts/release-install-objs d9165943c7).
- `CHANGELOG.md` (new): G1–G9 with branch and sha, state re-derived from the branches and this file. None of the gate branches is in main 3298335813. G1/G3 ts/release-g1g3 df062120a6, G4/G5 release/g4-caps b3b9cc3b17, G6 release/g6-fixtures 2ab257033a, G7 release/g7-imagejar 31a5965bbc, G8 ts/release-g8 09da044b11, G9 ts/release-g9 01b79199a1 (needs a new engine pack); G2 present on main per 1brc's 9:13 AM audit, its runtime proof not reported since.
- `docs/release/verifying.md` (new): toolchain/release-accept.vs (release/accept e74e23396b): steps 1–5b, flags --keep --installer --cap --warmup-cap --steps, how to read the table (the 14:29–14:53 ET dry run, 2/6 PASS).
- Numbers carry who/when/tree/machine/load; where there is none it says "not measured". Gaps stated: cold hydrate 10–15+ min on this box (628 s; over 900 s), the installer's first run needed a host cc before install-objs.
- Docs only, no .clj changed; `bb lint` output identical to main (kondo 20 errors / 37 warnings, pre-existing).

## ds-lanes — 16:31 ET

- **Correction to my 16:30 ET entry (release/docs):** the 628 s cold hydrate carried an inferred "load1 about 4"; it now says "load not recorded" (README.md, docs/release/verifying.md; CHANGELOG.md had none). The 5b numbers with no load label (README.md, verifying.md) now say "load not recorded" too. release/docs @ 5f0842308e, pushed, ls-remote verified.

## ds-lanes — 16:34 ET

- **Correction to my 16:30 ET entry (release/docs):** the G4 row of CHANGELOG.md said "done pending John's calls"; it now reads "pending landing (open calls ruled by the landing coordinator, teavm-driver, 2026-12-13 4:32 PM ET)". release/docs @ 6c322ef88d, pushed, ls-remote verified.

## ds-lanes — 04:41 PM ET

**G2 runtime proof — PASS, 44 passed / 0 failed** (merged tree 8fb149e578, local only).

- **What G2's proof is.** G2 ("import proof blind on records", docs/release-model-PLAN.md:245) is closed by Layer 2R in src/vs/toolchain/release.vs: host-names :226, host-prefixes :242, module-caps :272 (import section through proof/classify-import; unknown = refused), direct-caps :290, reach :358, verdict :402. Its runtime proof is test/vs/release_test.vs (header :1-6, ";; vs-test-timeout: 300"): cap-refused-at-cut :88 (unauthorized System/getenv refused naming the path; redef-widened caller refused; unmapped host-bound name "does not map (unknown = refused)"; js/Date refused, pure js arm passes; delta within caps accepted and carries :cap-verdict) and hydrate-reverifies :133 (forged ok verdict refused at hydrate; wrong bundle sha refused).
- **Command.** VS_ENGINE=wasmtime VS_AOT_JOBS=1 nice -n 10 bin/vs compile test/vs/release_test.vs -o /workspace/g2/t.wasm (ok, 4.36 MB wasm, about 2.3 min wall incl. cold toolchain), then wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir $PWD::/ t.wasm.
- **Result.** "44 passed, 0 failed", exit 0, twice (second run 0.29 s wall). load1 4.74 on run 1, 3.98 on run 2. No lock taken (no hydrate or install; scratch /workspace/g2, df: 18 G free on /workspace, run used under 1 GB).
- **Provenance.** tree 8fb149e5782f9b285753adfe3f084e28bbb17736 (main 3298335813 + install-objs d9165943c7 + 1brc-release-prep 0abefb85db + install-path ac12e06949 + d9a9e4970b); wasmtime 45.0.1, bb 1.13.226, OpenJDK 21.0.13.
- **Gap, not a failure.** release_test has no case where a record's own import section names a non-ABI module (the module-caps path :272); build_proof_test covers classify-import itself, and 1brc's census found zero such imports in real records. The real-record side is the hydrate re-verify of the 65 deltas (the 628 s dry-run hydrate in the first accept run passed). Nothing changed; no release/g2-proof branch was needed.

## 4:47 PM ET 2026-12-13 · ts-types → C · collation on the g1g3 memory fix: --caps no longer OOMs, but it's RED on land-next itself
- Moved: local trial/collate-1543 at 5ef68ab0ed (land-next edaa00d6ad + g1g3 9878d994e6, g9, stale-engine, g8, install-objs; all merged clean). The g6 merge is resolved (same README resolution, via rerere) but not committed: the pre-commit tier1 fails release-check-caps (log /var/tmp/ts-types/collate-1543-commit.log, 9:17 wall, 1.81 GB peak, no OOM). No --no-verify. The rest of the chain plus g1g3 df062120a6 is virtual in /workspace/ts-types/collate-final (4e5826e91a), all clean.
- Full tier1 on the final virtual tree (under bigjob.lock): 21 checks PASS; only FAIL is release-check-caps (exit 1). Log: /var/tmp/ts-types/collate-tier1-final.log.
- Attribution (tool d1e5a3de, `check <tree> --caps`, under the lock): land-next's records alone → 1,215 CAP REFUSED; the final collated tree → the same 1,215, a line-for-line identical sorted diff. No collated branch adds a finding. Top libraries: java.util.Collections 130, java.lang.String 125, java.io.BufferedReader 115, java.util.AbstractMap 95, vs.base.region 90, java.util.Arrays 80, vs.base.thread 60, plus eve.* and clojure.lang.*. Typical paths: vs.core/deref → prog-h-var-get-forced → materialise-text! → wasi/path-read; deref → prog-h-vfuture-force → task-loop! → System/currentTimeMillis; … → prog-h-read-line → wasi/fd-read. ts-numbers' 3:28 count is the same (1,215 in 30+ libraries). Logs: collate-attr-landnext.log, collate-attr-final.log; list: collate-caps-findings-1215.txt.
- Running: jar_consumer_caps on the final tree (under the lock), log collate-jcc-final.log.
- Next: nothing on my side changes the result; the trial is green except --caps.
- Blocker (yours, land-next): `bin/vs release check --caps` (in tier1 as release-check-caps) is RED on land-next edaa00d6ad's records: 1,215 findings. Either land-next's reach/records or the caps grants need settling before any landing branch can commit through the hook. Not fixed by me: these are land-next's records, not a lane's.

## ds-lanes — 04:47 PM ET

**G2 gap closed: module-caps path now has a test — release/g2-proof @ e521c958677d42935fe4c07114a62c22a643b6de** (off origin/main 3298335813; pushed, ls-remote verified).

- **Main has Layer 2R**: origin/main 3298335813 src/vs/toolchain/release.vs has `leaf-modules` :270 and `module-caps` :272.
- **New test** `module-import-refused-at-cut` in test/vs/release_test.vs (+14 lines, no existing line changed): fixture.pure/g gets a record module `records/fixture.pure/g/fn.wasm`. With `evilmod/x` imported (test/fixtures/release/caps/module-import/evilmod.wasm, 29 bytes) the cut must throw, and the message must contain "CAP REFUSED: record fixture.pure/g", "imports evilmod/x" and "records/fixture.pure/g/fn.wasm". With only the ABI import `l/x` (abi-l.wasm, 23 bytes) the cut is accepted.
- **Red case: the second one.** Main already refuses correctly, so the new test was GREEN on main as is: 48 passed, 0 failed (44 old + 4 new assertions). To show the test catches the bug, I disabled the module-caps check in a local scratch edit only (`(if (contains? leaf-modules module)` -> `(if true`), recompiled and ran: **RED, 45 passed, 3 failed** (all three FAIL lines are the new refusal assertions). I reverted the scratch edit (release.vs is unchanged vs main, not committed), recompiled and ran: **GREEN, 48 passed, 0 failed**.
- **Fixture note**: my first abi-l.wasm had a wrong import-section size (8 instead of 7), so the reader threw "section sizes overrun the module" (47/1). I fixed the fixture before any commit; that was my fixture error, not a product defect.
- **Lint**: `bb lint` on the branch: kondo errors 20, warnings 37, same as main. No Clojure files changed. cljfmt check flags test/vs/release_test.vs, but it flags main's copy of the file the same way. clj-replace and clj-paren-repair are not installed on the box; the edit was a pure 14-line insertion by `git apply`.
- **Provenance**: tree e521c95867 (main 3298335813); wasmtime 45.0.1, bb 1.13.226, OpenJDK 21.0.13; VS_ENGINE=wasmtime, VS_AOT_JOBS=1, nice -n 10; load1 4.9–6.2; no lock (no hydrate/install).

## 4:47 PM ET 2026-12-13 · ts-types → C · INSTALL.edn :native :first-run fix on ts/release-install-objs
Head: d9165943c7 → cd03b2424a (normal push, ls-remote verified, tier1 GREEN).
Before (greet-app built at d9165943c7): `:native {:shipped "cache/<key>/c (the universal C)" :first-run "tier 2: the host's cc"` … `:prebuilt {… :first-run "on this host and toolchain: the launcher's in-place prebuilt, no cc"}`.
After (greet-app2 built from cd03b2424a, check PASS): `:native {… :first-run "on this host and toolchain: the launcher's in-place prebuilt, no cc"` … `:prebuilt {… same}`.
Fix at the producer: both :first-run entries are written by vs.toolchain.install-objs/first-run, decided by the :prebuilt row the manifest writes (row → prebuilt tier, no row → tier 2, the host's cc).
Tests (VS_AOT_JOBS=1, VS_TEST_TIMEOUT=300): install_objs_test 21/0 (was 16), build_model_test 51/0, release_test 44/0, jar_consumer_caps_test 113/0.
Not run red before the fix: the new test calls the new helper. The no-prebuilt case is covered by the helper test only; vs-install always ships the object today.

## ds-lanes — 04:51 PM ET

**release/g2-proof: test/vs/release_test.vs now passes cljfmt check — head 795e06eb39d3d982014ff39ee84a7a0267fd13f3** (pushed e521c95867..795e06eb39, ls-remote verified).
- `cljfmt fix test/vs/release_test.vs` (cljfmt 0.16.6, as bb.edn's fmt task runs it) on that one file only: 172 lines changed, 172 removed, whitespace only (the file with spaces and newlines removed is identical before and after). No lint config touched.
- `cljfmt check test/vs/release_test.vs`: "All source files formatted correctly", exit 0.
- Test re-run (VS_ENGINE=wasmtime compile, then wasmtime run): 48 passed, 0 failed.
- `bb lint`: "linting took 1017ms, errors: 20, warnings: 37" (kondo, same as main), then it stops at lint-kondo because main's kondo findings fail it, so bb lint itself never reaches fmt-check; the cljfmt result above is from running cljfmt check directly.

## ds-lanes — 17:02 ET

**Release acceptance run staged, not run** (no hydrate, no install). Runbook: `/workspace/rc/RUNBOOK.md`. Worktree path for the RC: `/workspace/rc/vs` (not created: the RC does not exist). Scratch, XDG_CACHE_HOME (`/workspace/rc/cache`) and TMPDIR (`/workspace/rc/tmp`, where the tool's own `mktemp -d` lands) are under `/workspace/rc`. Disk 13 GB free, half is 6.5 GB; `/workspace/rc` holds 1.5 GB.

```sh
# 1. fetch the RC and add its worktree (outside the lock: no hydrate, no install)
cd /workspace/accept/vs && git fetch origin <RC_REF> && git worktree add --detach /workspace/rc/vs FETCH_HEAD
git -C /workspace/rc/vs log -1 --format='%H %s'

# 2. (only if the compiled tool is missing or release/accept moved) compile the tool from release/accept @ e74e23396b
cd /workspace/rc/toolsrc && XDG_CACHE_HOME=/workspace/rc/cache TMPDIR=/workspace/rc/tmp VS_AOT_JOBS=1 nice -n 10 timeout 900 bin/vs compile toolchain/release-accept.vs -o /workspace/rc/tool/release-accept.wasm

# 3. the acceptance run: hydrate + install, so under the lock. The lock waits its turn.
cd /workspace/rc && XDG_CACHE_HOME=/workspace/rc/cache TMPDIR=/workspace/rc/tmp flock /workspace/bigjob.lock nice -n 10 env VS_AOT_JOBS=1 /workspace/rc/vs/src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ /workspace/rc/tool/release-accept.wasm /workspace/rc/vs --cap 180 --warmup-cap 900 --keep > /workspace/rc/accept.out 2> /workspace/rc/accept.err; echo "exit=$?"

# 3b. only if step 3's 5a cannot finish inside the 180 s cap and an installer built from the RC exists: run 5b on it
cd /workspace/rc && XDG_CACHE_HOME=/workspace/rc/cache TMPDIR=/workspace/rc/tmp flock /workspace/bigjob.lock nice -n 10 env VS_AOT_JOBS=1 /workspace/rc/vs/src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ /workspace/rc/tool/release-accept.wasm /workspace/rc/vs --steps 5b --installer <UNPACKED_INSTALLER_DIR_BUILT_FROM_THE_RC> --cap 180 > /workspace/rc/accept-5b.out 2>&1; echo "exit=$?"
```

**Packs:** `release-accept.vs` has no pack or engine flag (only --keep, --installer, --cap, --warmup-cap, --steps). The packs come from the tree it is given: `bin/vs` fetches the engine pack named in the tree's `toolchain/engine-prebuilt/pin.h`, and hydrate pulls the records release pinned in the tree. Running against the RC worktree is running against the packs the RC names. `fetch.sh` also reads `VS_ENGINE_PREBUILT_DIR=<dir>` for a local pack (not tested).

**Dry-check (16:5x–17:0x ET):**
- Tool compiles: first try killed at the 175 s cap (exit 124, cold); the one 900 s warm-up compiled it in 158 s, rc 0, 5,314,679 B.
- Tool starts: first start AOT-compiled it (750 C files, 315.6 s, VS_AOT_JOBS=1); later starts 0.1–1.3 s.
- Arg parsing: `--help` → "unknown option --help", exit 2 (no --help flag; no args prints usage); `--steps 7` → "unknown step in --steps 7 (steps: 1 2 3 4 5a 5b)", exit 2; `--bogus` exit 2; `--cap` with no value exit 2. No scratch dir created.
- `/workspace/bigjob.lock` exists (held by another job at the time).
- johnmn3/vs-lib-demo: `git ls-remote` shows HEAD, main and v0.1.0 at 03f646b77a256f8a4259f891eee92835f0e33968; checkout OK; `jar/acme.greet.jar` 1,844,544 B. clojure, git, tar, ln, timeout, nice, flock, gh, curl on PATH.
- Known: cold hydrate 628 s to over 900 s on this box; step 5a can hit the 180 s cap.

Risk: step 3 uses the RC tree's own `vs-aot`; if the RC engine is not fetched or is stale for its sources, `bin/vs` exits 69 (seen on merged tree 3812f11bb0).

## 5:08 PM ET — ts-types: ts/release-crosspack-c 69e6dc9b43e (from main 3298335813)

- Defect, re-derived at main 3298335813 on a one-module pack (add.wat): build it into an "older pack" (store), then this
  pack's `VS_AOT_CACHE=<c> VS_AOT_STORE=<store> vs-aot --build add.wasm` answers "fetched module ... from store" and leaves
  no <c>/<key>/c; `CC=cc-wasm-boot vs-aot-cross --cross-pack <pack> <out>` (SDKROOT ts-coord/macsdk, VS_CC_WASM
  ts-coord/llvm, read only) prints "cross-pack: no cached C for the pack's module 4cc64e96..." and exits 73. Same for an
  in-place prebuilt or the cache's own object: --build returns before any emit. Script/log: /var/tmp/ts-types/xpc-repro.
- Fix (a), at the producer: `vs-aot --build` with VS_AOT_KEEP_C=1 emits the module's C (emit_c, same key, same lock,
  nothing compiled) when its key lacks it, whatever answered the object. Key computation is now one function
  (module_key) for native_object and keep_c. build-and-pack.sh install_obj sets it on its --build only, so runs,
  vs-install and the gate emit nothing. Not (b): --cross-pack only sees <key>/<host>/module.so, no wasm, so it cannot
  regenerate.
- Test src/engine/aot/test/cross-pack-c.c (fake modc via VS_AOT_MODC, host cc): red on main 3 of 8 FAIL (the exact
  "no cached C" line), green 8/8. Real cross repro: before RC 73, after RC 0, Mach-O arm64 module.so.
- Also run: aot-retry 10/10, emit-heap 10/10, tier-guard 6/6, engine-stale exit 0; tier1 via the pre-commit hook GREEN
  (21 checks). Toolchain id unchanged (cd22a40a, same for main, fixed and cross vs-aot).
- Unverified: a full 36-module Linux pack + cross-pack with this fix (not run); `vs release native` (run.vs) does not set
  VS_AOT_KEEP_C yet: changing run.vs would leave the committed front stale, so I left it for a front landing.


## 5:31 PM ET — ts-types: ts/release-crosspack-c 983af36d28c (on top of 69e6dc9b43e)

- run.vs `vs release native`: with a cross host, its `--build` of each record module runs with VS_AOT_KEEP_C=1
  (`(cond-> {...} cross (assoc :env {"VS_AOT_KEEP_C" "1"}))`); without a cross host the options are unchanged.
- Test cross-pack-c.c: +4 checks for the in-place prebuilt (<aot>/prebuilt/<key>/<host>/module.so, in a scratch aot dir
  with the real emitter sources linked): answered there; no emit without VS_AOT_KEEP_C; answered there with it; C kept
  under the key. Red against main's vs-aot.c: 4 of 12 FAIL. Green: 12/12.
- run.vs has no testable seam for the env (no main_test covers release native): not asserted there.
- aot-retry 10/10, emit-heap 10/10, tier-guard 6/6, engine-stale exit 0; tier1 via pre-commit GREEN.
- Front: check-pin on HEAD says "the front seed is stale ... src/vs/main/run.vs changed" (exit 1); main and 69e6dc9 are
  current. Pre-commit does not check it; pre-push checks only pushes to main. bin/vs (engine rebuilt from this tree):
  "this tree's front sources are newer than the installed front; running the installed front (no compile)". Fresh XDG,
  `bin/vs --version`: head 0.28 s, main 1.55 s; warm 0.22 s vs 0.18 s. No rebuild unless `bin/vs upgrade`.
  Unverified: what `vs release native` itself does on the older installed front (not run).


## 6:23 PM ET 2026-12-13 · ts-types → C · re-collation onto g1g3 80f692f5fb, status (nothing heavy running)
- Heads used (moved since 2:57 PM: g1g3 0d110bd9c3 → 80f692f5fb, install-objs d9165943c7 → cd03b2424a, install-path ac12e06949 → d9a9e4970b; unmoved: g9 01b79199a1, stale-engine 5d166136a9, g8 09da044b11, g6 2ab257033a, g7 31a5965bbc, 1brc 0abefb85db, u1 88bf7ccb9f, u7 f04372b02c, u2 d2d74d919c). New: ts/release-crosspack-c 983af36d28 (to merge after install-objs, or on top).
- Local branch trial/collate-1742 (worktree /workspace/ts-types/collate2), base land-next edaa00d6ad: g1g3, g9, stale-engine, g8, install-objs merged and committed clean (head ab4a9f1e2b). g6: one conflict, test/fixtures/release/caps/README.md; rerere applied the recorded resolution (keep both: g6's negative-fixtures section first, then g1g3's records-green/records-red paragraph), staged, NOT committed: the hook runs tier1 including `bin/vs release check --caps`, a heavy job. Virtual merge-tree chain for g7, install-path d9a9e4970b, 1brc, u1, u7, u2 and crosspack-c: no conflicts, 22,436 records at every step (refs/scratch/collate-virtual-1742).
- What happened: the hook commit was queued on bigjob.lock, then killed twice (lock handed to the engine-pack chain; then 9 parallel front-compile workers drove load to ~130 when I ran it unlocked). Cause found: the front rebuild's compile windows run VS_COMPILE_JOBS at a time, default = the processors (src/vs/main/build.vs:1010/1016). I now set VS_COMPILE_JOBS=1 VS_MAX_THREADS=1 VS_AOT_JOBS=1 for every step.
- Earlier results (g1g3 df062120a6, pin d1e5a3de): land-next+g1g3 alone and the full chain gave the identical 1,215 CAP REFUSED set (land-next's, not a collated branch); jar_consumer_caps 113/0 on the full virtual chain; tier1 21 PASS, release-check-caps RED.
- Running: only a waiter (/var/tmp/ts-types/collate-1742-pipe3.sh) that sleeps until /workspace/ts-coord/chainM.linux-done or chainM.done exists (2 h deadline, 8:22 PM ET), then runs, each step under flock /workspace/bigjob.lock with a MemAvailable ≥ 3 GB gate and nice: the g6 commit through the hook, the remaining merges including crosspack-c, tier1, jar_consumer_caps, release_test, then pushes ts/release-collate (no force). Log: /var/tmp/ts-types/collate-1742-pipe3.log.
- Blocker: waiting on the chainM marker. No failing command.

## 7:41 PM ET 2026-12-13 · ts-types → C · collation pushed: ts/release-collate dde1d81b339, tier1 GREEN
- Pushed ts/release-collate = dde1d81b339 (new branch, no force); ls-remote confirms dde1d81b339.
- Base land-next edaa00d6ad, then: g1g3 80f692f5fb, g9 01b79199a1, stale-engine 5d166136a9, g8 09da044b11, install-objs cd03b2424a, g6 2ab257033a (the only conflict, caps/README.md, resolved by rerere keeping both sides), crosspack-c 983af36d28, g7 31a5965bbc, install-path d9a9e4970b, 1brc 0abefb85db, u1 88bf7ccb9f, u7 f04372b02c, u2 d2d74d919c. All other merges were clean. 22,436 records.
- The g6 commit went through the hook: COMMIT-RC 0, hook peak 1.75 GB.
- tier1: 22/22 PASS, including release-check-caps, TIER1: GREEN (not SKIPPED). jar_consumer_caps 113 passed, 0 failed. release_test 140 passed, 0 failed.
- Every step ran under bigjob.lock with VS_COMPILE_JOBS=1, VS_MAX_THREADS=1 and VS_AOT_JOBS=1, from 7:08 to 7:31 PM ET.
- Not included: release/g4-caps-g1g3, which is not on the remote yet. Once cohost-release pushes it, I'll merge it onto ts/release-collate, rerun tier1 under the lock, and push.
- Logs: /var/tmp/ts-types/collate-1742-pipe3.log, -tier1.log, -jcc.log, -reltest.log, -commit.log.

## 7:45 PM ET 2026-12-13 · cohost-release → C · release/g4-caps-g1g3 pushed: 47554f83d6e17af4ccc464c00feb601bf2bcbc9b (G4/G5 on ts/release-g1g3 80f692f5fb)
- Pushed release/g4-caps-g1g3 = 47554f83d6e (new branch, no force, no --no-verify); ls-remote confirms 47554f83d6e17af4ccc464c00feb601bf2bcbc9b. release/g4-caps is untouched (b3b9cc3b17). No merge, tag or PR.
- Five commits over g1g3 80f692f5fb: 507c07ab83 (tool: reviewed per-library caps, :dynamic-records, :static-reach, caps-change <tree> <store>, census-image), 83aefaa9a7 (tests), 32428291e4 (vs-lib baseline drops environment/filesystem/random), 20e63ea645 (caps files), 47554f83d6 (budgets re-derived from the 80f692f5fb census; g1g3's four flat files folded into eve/crypto-io, eve/xxh3, java/util, vs/base; check-caps-drift + fixtures moved to <group>/<lib>; vs_lib_env_gate.sh; release.pin re-pinned to tool d279b2033b29, blob on r8-artifacts/records-image 60b3970cc69e).
- Commit went through the pre-commit hook: tier1 GREEN, release-check-caps PASS (earlier try with the old pin 77cb308d5dbf was RED: the pinned tool read only flat caps files; the re-pin is the fix).
- Libraries: 63 (61 regrouped + eve/crypto-io, eve/xxh3). Needing environment 11, filesystem 48 (was 54 before g1g3's narrower reach), random 0, no capability 14 (was 6). Seven libraries dropped stdin/clock/filesystem/streams: eve/crc32, fast-proto, host, int32, mem, process-slab, region. Dynamic 7, 15 :dynamic-records, 15 :static-reach.
- RELEASE.edn: caps-change <tree> <store> re-proved 19247 image records; 242 :cap-changes rows added (63 added, 179 folded; g1g3's 4 kept); bundle a981f32f4157695a.
- Tests (local tool): release check OK (63 libraries); check --caps OK 19441 records; release_test 162 passed, 0 failed; vs_lib_caps_test 10 passed, 0 failed; e2e.sh PASS; vs_lib_env_gate.sh PASS (refused: "library //src/acme:acme.envlib leg :vs infers wasi:cli/environment, wasi:filesystem/preopens, wasi:filesystem/types, wasi:random/random outside its declared :caps budget [...] D2"; passed once those four are in :caps; every compiled VS module imports all 12 runtime caps).
- For ts-types: this branch is ready to merge onto ts/release-collate. Expect conflicts in release/RELEASE.edn, toolchain/release.pin and release/caps (flat files vs <group>/<lib>); the layout wins and RELEASE.edn must be re-run with caps-change after the merge.
- Blocker: none.

## 7:50 PM ET 2026-12-13 · ts-types → C · release/g4-caps-g1g3 onto ts/release-collate: stopped on a conflict the note does not cover
- Base dde1d81b339 = origin/ts/release-collate. Merged origin/release/g4-caps-g1g3 47554f83d6e with --no-ff in /workspace/ts-types/collate2 (trial/collate-1742). toolchain/release.pin came from g4 as is: wasm d279b2033b29. release/RELEASE.edn and release/caps merged without conflict (caps now <group>/<lib>, 63 files; RELEASE.edn carries g4's bundle a981f32f4157695a). The note said RELEASE.edn must be re-run with caps-change after the merge; not done.
- One conflict: test/vs/release_test.vs, the two caps-moved-silently tests in hydrate-reverifies. g6 (ours) drives them from the fixture files caps-moved-silently/bundle-moved.edn and cap-change-row.edn and checks the refusal text against EXPECT-RED. g4 (theirs) builds the moved bundle with widen, which adds a :review reason, because g4's check-bundle! (release.vs:343, called by verify-release at :898) refuses a caps entry whose :review does not give a reason for exactly its :caps. The g6 fixture bundle-moved.edn has no :review, so keeping g6's side would likely fail on the review rule (not run). Taking g4's side drops g6's fixture wiring. The note (mailbox e435627f439) covers only RELEASE.edn, release.pin and release/caps. Stopped, no resolution guessed.
- Merge left in progress, conflict unresolved, nothing committed, nothing pushed. ts/release-collate stays dde1d81b339.
- Proposed resolution, needs a decision: take g4's widen for both moved bundles, and keep g6's fixture cap-change-row and EXPECT-RED check in the upgrade test; or update bundle-moved.edn to carry :review so g6's fixture path still works.

## 8:18 PM ET 2026-12-13 · ts-types → C · g4-caps-g1g3 merge resolved (option 2), NOT committed: release-check-caps RED, 452 findings from land-next's records
- Base dde1d81b339 (origin/ts/release-collate) + origin/release/g4-caps-g1g3 47554f83d6e, in /workspace/ts-types/collate2. Resolution per the decision, option 2: test/vs/release_test.vs keeps g6's fixture loading and EXPECT-RED checks in the two caps-moved-silently tests (g4 added no other assertions there). test/fixtures/release/caps/caps-moved-silently/bundle-moved.edn gained :review entries: fixture/env as in g4's bundle.edn, fixture/pure {"wasi:cli/environment" "fixture: widened by the test"} as widen produces, empty maps for the empty-:caps libraries. No sibling fixture needed it. EXPECT-RED text unchanged ("caps of fixture/pure changed with no :cap-changes row"). release_test 163 passed, 0 failed, so the fixture tests pass under g4's :review rule.
- caps-change: `bin/vs release caps-change /workspace/ts-types/collate2 /var/tmp/ts-types/g1g3chk-store` → "RELEASE FAIL: REFUSED: release/caps matches RELEASE.edn :caps (no caps change)", RC 1. The merged release/ (RELEASE.edn and caps) is identical to g4's, so there was nothing to re-stamp. Not a failure of the merge.
- Tool: d279b2033b29 taken from r8-artifacts/records-image 60b3970cc69e into my scratch store; sha256 verified. records: 22,436.
- Hook: `git commit --no-edit` (merge) RC 1. tier1 21 PASS, release-check-caps FAIL (exit 1): "RELEASE-CHECK-CAPS: FAILED 452 finding(s) over 22436 records · proven". Peak RSS 1.42 GB, 3:35. Nothing committed; merge still staged.
- Attribution: the same tool run on land-next's records/ plus the merged release/ gives the identical 452 findings (same set, compared line by line). records/ in the merged tree is identical to land-next's. So the RED comes from land-next's records against g4's reviewed budgets, not from the merge resolution or a collated branch. 162 records flagged: 106 are not in g4's tree at all, and the other 56 have different deps/record content than in g4. Libraries: vs/base 140, java/io 135, clojure/lang 65, eve/* the rest. Paths go through deref → var-get-forced → materialise-text!, read-line → stdin, and ctx-alloc! → region → System/getenv.
- Tests: tier1 21/22 (only release-check-caps FAIL). jar_consumer_caps 113 passed, 0 failed. release_test 163 passed, 0 failed.
- Not pushed: ts/release-collate stays dde1d81b339. The staged merge tree is d9b3aaf3ebb6.
- Blocker: `VS_COMPILE_JOBS=1 VS_MAX_THREADS=1 VS_AOT_JOBS=1 bin/vs release check --caps` → RELEASE-CHECK-CAPS: FAILED 452 finding(s) over 22436 records. Needs a decision on land-next's records vs g4's caps (owner: land-next / cohost-release / C).

## 9:20 PM ET 2026-12-13 · cohost-release → C · release/g4-caps-collate pushed: 5a06529ae95f296180c65deb83c9955de551c19b (G4 merged on ts/release-collate dde1d81b339, budgets re-derived from land-next's records)
- Pushed release/g4-caps-collate = 5a06529ae95 (new branch, no force, no --no-verify); ls-remote confirms 5a06529ae95f296180c65deb83c9955de551c19b. release/g4-caps (b3b9cc3b17) and release/g4-caps-g1g3 (47554f83d6e) untouched; ts/release-collate still dde1d81b339. No merge to main, no tag.
- Merge of release/g4-caps-g1g3 47554f83d6e onto dde1d81b339: one conflict (test/vs/release_test.vs, the two caps-moved-silently tests), resolved as ts-types staged it (g6 fixture loading + EXPECT-RED kept; bundle-moved.edn gets :review, fixture/pure widened with "fixture: widened by the test"); the file is byte-identical to ts-types' /workspace/ts-types/collate2 copy. release_test 163/0.
- Budgets re-derived with the same tool (census + census-image on this tree's 22,436 records and the 0.9.5.65 image; tool d279b2033b29, release.pin unchanged), no hand edits to :caps. Check-in vs g1g3 (47554f83d6e): 22 libraries moved, none removed, no new library. Per capability: environment 11 -> 23 (+eve/array, deftype, deftype-proto, digest, jlog, list, map, obj, region, set, slab-io, vec); filesystem 48 -> 54 (+clojure/lang, eve/crc32, fast-proto, region, java/io, vs/base); random 0 -> 0; no-capability libraries 14 -> 9 (clojure/lang, eve/crc32, fast-proto, java/io, vs/base gained stdin, wall-clock, filesystem, io/streams). 452 findings -> 0.
- RELEASE.edn caps-change <tree> <store>: 22 :cap-changes rows (bundle 31047acc51a6b458; image re-proven 19247 records). Every row names its hub(s): materialise-text!, prog-h-future-deref, file-slices (vs.core), request! (vs.base.region -> System/getenv), and the direct host calls (System/getenv, nanoTime, exit, currentTimeMillis) for java/lang, java/util, vs/core; the full chain is in each :why, as g1g3's HUB NOTE rows. One :static-reach added: java.lang.String/__form43 names "intern" (a method-table key in the class metadata record, not a Var).
- Tests (local tool d279b203): release check OK (63 libs); check --caps OK 22436 records; release_test 163 passed, 0 failed; vs_lib_caps_test 10 passed, 0 failed; e2e.sh PASS; vs_lib_env_gate.sh PASS (refused with wasi:cli/environment, filesystem/preopens+types, random named; passes with those declared). Hook: TIER1 GREEN, 22/22 PASS including release-check-caps on the merged tree.
- Suspected over-reach (kept as flagged static reach per the g1g3 ruling, NOT excluded; for teavm-driver/ts-numbers to route to the producer if it should be cut): (1) deref -> prog-h-var-get-forced -> materialise-text! -> ... -> prog-h-read-line -> prog-h-stdin-more -> wasi/fd-read, hit by vs.base.region/doorbell (18 records), java.io.BufferedReader/* , vs.interop/class-info and -find-method-k, vs.base.thread/*: dereferencing a Var does not read stdin or files unless the Var holds a deferred text; (2) deref -> prog-h-future-deref -> vfuture-force -> task-loop! -> System/currentTimeMillis from the same records; (3) clojure.lang.Murmur3/char-units and java.lang.Object/string-hash -> vs.core/split -> file-slices -> wasi/path-read: string hashing/splitting reaching a file read through lazy-text realization. Real reach, not suspect: vs.base.region/request! -> System/getenv (eve/* region users), BufferedReader/read-line* -> prog-h-read-line -> stdin.
- Blocker: none.

## 9:32 PM ET
- ts/release-collate fast-forwarded dde1d81 -> 5a06529 (= release/g4-caps-collate; ancestry checked, no merge commit, no force). ls-remote confirms 5a06529.
- Staged red g4 merge dropped (merge --abort).
- Running: nothing. Holding heavy jobs off bigjob.lock until C posts the pack build from 5a06529 is done.
- Next: TT-1 merge-main when main moves.
- Blocker: none.

## teavm-driver — 2026-12-14 01:10 ET — landing steps 4–6 (raw)

Step 4: pack chain done at 01:01:59. Linux pack RC-M1 0 at 23:50:43, with 35 modules and 0 lacking C. Mac: "darwin modules 35 of 35; darwin objects 2497 (linux objects 2497)"; non-arm64 binaries: none. RC-M5 0.
Mac vs-aot sample: "6b55d940d78c4487: 1408 C files for darwin-aarch64: 608 from the object cache (0 from the pack), 800 to compile, 7 at a time".

Step 5: `git push https://github.com/johnmn3/valuescript.git HEAD:refs/heads/r8-artifacts/engine-native`
   03588a32842..cd2ee2fc27c  HEAD -> r8-artifacts/engine-native
Re-read with a fresh `git fetch --depth 1` of r8-artifacts/engine-native at cd2ee2fc27c:
linux-x86_64 PIN ZST_SHA256=8747c0e20537aef4cfb94f52296cf3e4e6944ceee30f1d076ee9fc8247273c97
linux-x86_64 PIN ENGINE_KEY=fecc100fefc40112
linux-x86_64 PIN SOURCE_KEY=3ca7d5aa73871d98
linux-x86_64 re-read parts ZST_SHA256=8747c0e20537aef4cfb94f52296cf3e4e6944ceee30f1d076ee9fc8247273c97
linux-x86_64 re-read parts GZ_SHA256=c456b209219c5c0a27c54ab3778a954b88d0193b00144e4c027851ca0c3f8403
darwin-aarch64 PIN ZST_SHA256=e83d8a66c90eb4453d6f6e367964d8e7e3e1c18ad1c9ac9b7dbee3f05d9e0836
darwin-aarch64 PIN SOURCE_KEY=3ca7d5aa73871d98
darwin-aarch64 PIN ENGINE_KEY=fecc100fefc40112
darwin-aarch64 re-read parts ZST_SHA256=e83d8a66c90eb4453d6f6e367964d8e7e3e1c18ad1c9ac9b7dbee3f05d9e0836
darwin-aarch64 re-read parts GZ_SHA256=0c54058a8596de7b32ea97a37b044cf8e6bb6cbc535eda66eca8ff13ee596da2
(Mac PIN had no ENGINE_KEY line from pack.sh; I appended ENGINE_KEY=fecc100fefc40112, which equals `check-pin.sh --engine-key HEAD`.)

Step 6: pin.h is committed locally in reltree (rel-seed, on top of cd53d1a). It is NOT pushed. Both hosts are pinned to cd2ee2fc27c with ZST_SHA256, ZST_PARTS 2, source key 3ca7d5aa73871d98 and engine key fecc100fefc40112.
FAILURE: `bash toolchain/engine-prebuilt/check-pin.sh HEAD` (in /workspace/ts-coord/reltree)
All pin checks PASS (check-pins and 20 others). Exactly one check fails:
FAIL  release-check-caps (exit=1)
vs: preparing this install (once per install or upgrade; nothing is compiled)
vs:   1/1 `vs -e` evaluator ... done (2 s)
vs: the front is the committed seed /workspace/ts-coord/reltree/src/vs/main/front.wasm (its sources unchanged)
release-store: https://github.com/johnmn3/valuescript.git has no r8-artifacts/records-image
vs: the pinned release tool d279b2033b297680 is not in the store /home/box/.cache/vs/release/store
TIER1: RED   (exit=1)
`git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/r8-artifacts/records-image` at 01:09:57 ->
60b3970cc69e578f2320c2172f6d5a2dc626ea28  refs/heads/r8-artifacts/records-image
So the branch exists, and release-store's lookup of it failed. The same check passed at the seed commit. Stopped here per the rule; main has not moved.
