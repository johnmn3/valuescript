# Changelog

Release gates are the capability-gap gates G1–G9 of `docs/release-model-PLAN.md` §11.2. States below were
re-derived by ds-lanes on 2026-12-13 (about 16:30–16:45 ET) from the branches and their commits, and from the
check-ins in ts/mailbox `in/release.md`. **origin/main is `3298335813`**: none of the gate branches below is
merged into it (`git merge-base --is-ancestor` says no for each). A branch that is pushed is not a landing;
"pending" means not landed on main, or not proven end to end.

## Unreleased — release gates G1–G9

| gate | what it does | where | state |
| --- | --- | --- | --- |
| G1 | the tree gates stop skipping `records/`: `check-caps-drift` gets a records mode, `check-build-lock` searches `records/`, `release check --caps` adds the record proof, `scripts/check-tier1` runs it | `ts/release-g1g3` @ `df062120a6` (G1/G3 in `c299276780`) | pending: branch only. Later commits fix the record proof's memory (`9878d994e6`: `release check --caps` 22,436 records 1.46 GB, was out of memory at 2.10 GB, measured under wasmtime by ts-numbers) and the lock (`df062120a6`). The collation trial (ts-types, 2:58 PM ET) had the pre-commit tier1 `--caps` failing before that memory fix. |
| G2 | records are proven by the host-bound names they reach (Layer 2R in `src/vs/toolchain/release.vs`), because the import proof saw no host imports on record modules | already on main at `3298335813` per 1brc's audit (9:13 AM ET: `host-names`, `module-caps`, `direct-caps`, `reach`, `verdict` present) | present on main; 1brc's audit says its runtime proof was "not yet run by me". No later check-in reports a G2 run. |
| G3 | `"l"` joins `build_proof` `link-modules`, so `prove-module!` classifies a record's `l` imports; `release.vs` drops the leaf-modules bypass | `ts/release-g1g3` @ `c299276780` (also merged into `ts/release-g9`) | pending: branch only. |
| G4 | per-library capability budgets: 175 census-grandfathered per-namespace `release/caps/*.caps.edn` become 61 reviewed library budgets at `release/caps/<group>/<lib>.caps.edn`; `vs-lib`'s baseline drops environment, filesystem and random | `release/g4-caps` @ `b3b9cc3b17` | pending landing (open calls ruled by the landing coordinator, teavm-driver, 2026-12-13 4:32 PM ET): `toolchain/release.pin` is not re-pinned, so the pinned release tool still reads the old flat layout; vs-lib build not run end to end; the filesystem reach is an over-approximation (cohost-release, 12:45 PM ET). |
| G5 | dynamic reach: 18 grandfathered `:dynamic` namespaces become 7 `:dynamic` libraries with `:dynamic-why` and `:dynamic-records`; records that only spell a dynamic name are `:static-reach` | `release/g4-caps` @ `b3b9cc3b17` | pending, same branch and caveats as G4. Reported tests: release_test 67/0, vs_lib_caps_test 10/0, e2e PASS. |
| G6 | a Var redefinition in a delta that widens its callers is refused, a foreign redefinition needs the owner's grant, caps moved without a row are refused, an undeclared dynamic reach is refused; four negative fixture directories drive these | `release/g6-fixtures` @ `2ab257033a` | pending: branch only. release_test 45/0; each check disabled one at a time turned the test red (ds-lanes, 12:55 ET). The trial collation had one conflict in `test/fixtures/release/caps/README.md`. |
| G7 | the image-jar spike no longer writes `{:vs #{}}`: its caps.edn says `:caps :unproven`, which `build-model/jar-leaf` refuses; no shipped path reaches the spike | `release/g7-imagejar` @ `31a5965bbc` | pending: branch only. image_jar_verdict_test 17/0 (red first 14/3) (ds-lanes, 12:44 ET). |
| G8 | consumers re-prove a dependency jar (`vs.toolchain.release/prove-jar`) instead of trusting its caps.edn; build-lock and vs-install re-prove `--lib` jars | `ts/release-g8` @ `09da044b11` | pending: branch only. The collation trial noted it auto-merged with g9's release.vs "but the combined text has not been read". |
| G9 | the record loaders refuse a host-bound name whose capability the grant (`VS_GRANT`) does not hold; `check-world!` is no longer opt-in | `ts/release-g9` @ `01b79199a1` | pending: needs a new linux engine pack (tree key 8691a68a76e324b8 vs pack 98a2ef06420972aa, ts-effects 1:06 PM ET). Loader tests: loader-caps.c 10/10, node 9/9, host_check_world 33/0 (ts-effects). |

## Unreleased — first run, install and acceptance

| item | where | state |
| --- | --- | --- |
| lazy prepare on a fresh install's first launch; fresh-install notice names `vs hydrate`; pack.sh writes zstd pins | `1brc-release-prep` @ `0abefb85db` (`5b458ad7781`, `640a0ac84d7`, `2c22f968865`) | pending; vs.c changes reach users only through the next engine pack. |
| install path: docs say a fresh clone starts with `bin/vs hydrate`; `VS_RELEASE_PULL=0` no longer pulls 67 blobs for `release check`; `vs hydrate` prepares the `-e` evaluator again after it lays the release | `release/install-path` @ `d9a9e4970b` (`ac12e06949` before it) | pending; front source, needs the front seed re-made. First `-e` after hydrate: median 134 ms before, 18 ms after (ds-lanes, 2026-12-13). |
| installers ship the build host's native object, so the first run needs no `cc` on the same host | `ts/release-install-objs` @ `d9165943c7` | pending. Measured on an installer built from merged tree `8fb149e578` (local): first run with no cc on PATH exit 0, 35 ms (ds-lanes, 16:15–16:25 ET). Its INSTALL.edn `:first-run` text still says "tier 2: the host's cc". |
| release acceptance check `toolchain/release-accept.vs` | `release/accept` @ `e74e23396b` | pending. See `docs/release/verifying.md`. |
| engine pin refuses a pack built from other engine sources | `ts/release-stale-engine` @ `5d166136a9` | pending. |
