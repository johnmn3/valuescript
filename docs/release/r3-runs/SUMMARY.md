# R3 fresh-checkout walkthrough: receipts (2026-11-30, ET)

**Checkout:** a clean `git clone --depth 1 --branch bazel-grok/jolt-clj-body-r3-lib` of johnmn3/valuescript at
59ca23beb4, shown as `<fresh clone>`. The run used an empty `XDG_CACHE_HOME`, `VS_HOME` and `GITLIBS`, with
`VS_TEST_TIMEOUT=300`. The scratch directory is shown as `<walk>`.

| step | receipt | result |
| --- | --- | --- |
| 1 `vs-lib new acme/greet acme.greet` | 01-new.txt | exit 0, 6 files plus `out/vs/` (378 s: first compile of the tool, plus a `vs-embed` build into the empty cache) |
| 2 `vs compile src/acme/greet.vs -o out/vs/acme.greet.wasm` | 02-compile.txt | exit 0, 8 s |
| 3 `vs-lib build` | 03-build.txt, 03b-jar.txt | exit 0. The jar is `META-INF/vs/caps.edn` plus `vs/acme.greet.vs.leg`, sha256 bd043680…5a1e, byte-identical to the build in the dev tree |
| budget refused | 04a-budget-refused.txt | removing `wasi:random/random` from the budget gives `REFUSED … compile error … [capability wasi:random/random]`, rc 1, with the lock and jar sha256 unchanged |
| stale source refused | 04b-stale-source-refused.txt | editing the source after the build gives `CHECK FAIL … changed since the build`, rc 1 |
| 4 `vs-lib check` | 04-check.txt | CHECK PASS |
| 5 publish (`git push -u origin main v0.1.0`) | 05-publish.txt | the PRIVATE repo johnmn3/vs-lib-demo: `main` and tag `v0.1.0` at 03f646b77a256f8a4259f891eee92835f0e33968 (ls-remote) |
| 6 `clojure -Spath` with the deps.edn git coordinate | 06-consume-resolve.txt | cloned through the gh credential helper; the fetched jar's caps.edn is read back |
| 7 `VS_CLJ_ROOTS="$(clojure -Spath)" vs run src/app/main.vs` | 07-consume-run.txt | `Hello, VS!`, exit 0. The same `git ls-remote` with no credential helper is refused (exit 128), which shows the repo is private |

**Tree checks** on the dev worktree at 59ca23beb4, using tools compiled from Wave 7 tip 3d31e385d6 (unchanged
code):

- check-build-gen-fresh: PASS on both halves
- check-caps-drift: GREEN, 379 wasm
- check-build-lock: GREEN, 2 lockfiles
- records: 18745 definitions, stale 0, doubled 0

Run with an absolute root, check-build-gen-fresh PASSes. Run as `.`, it misreads the root (FAIL "starlark half not
generated"). That is the tool's argument handling and is noted for the W4-D tools.

## Re-cut on integration after Wave 7 landed (10:49–10:53 AM ET)

Integration moved to 0345be93d3 (Wave 7 plus the removal of the in-VS stand-in). The two R3 commits were
cherry-picked onto it as `bazel-grok/jolt-clj-body-r3-lib-int`. Nothing that vs-lib uses changed: the 0345be93d3
diff from 3d31e385d6 only deletes the invs_* files. Receipts are in [`int/`](int/):

- **Checks:** gen-fresh PASS on both halves · caps-drift GREEN 379 · build-lock GREEN 2 · records 18745 stale 0 ·
  doubled 0.
- **check:** `vs-lib check` on the published library passes.
- **Rebuild:** `vs compile` plus `vs-lib build` of a copy of the published library makes jar sha256 bd043680…5a1e,
  byte-identical to the published jar.
