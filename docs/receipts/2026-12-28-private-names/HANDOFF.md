# Handoff to infra: private function names, for the release train

**This fix is in this release (John, 2026-12-29, option B).** It was first deferred to the next one, on my statement that `main` is
not affected. That statement was wrong: `main` and the release candidate both answer wrong, see "What it is worth on `main`".
Infra merges it into the candidate and rebuilds. This lane builds and lands nothing.

What it costs: a second kernel rebuild (2472 s, `toolchain/prices.tsv`), new records, a relink, the front, the packs, the tests.

## What to take

**One commit: the head of `claude/dreamy-meitner-3h03ct-backup-private-names-on-main`**, made on `main` 958fa00a9e2:
181be57c94f72151d291d577d447ae0a15585cf5. Tier 1 is green on it.

Do not cherry-pick c32ff85d3 or 493f85b39 from the backup branch. c32ff85d3 changes one kernel file, but it stands on an
earlier piece of the same fix that went into that branch with other work: `$formtext`, `$form_digest`, `$lf_hex`, `$lf_ofform`
in `program_runtime.vs` and the import and two calls in `boot.vs`. On `main` the pick conflicts. The commit above holds both
pieces and nothing else.

With it, from the backup branch: `test/hosts/private-names`, `test/hosts/closure-names`, this folder and
`docs/receipts/2026-12-28-backup/PRIVATE-NAMES.md`.

`git merge-file` puts this commit's changes to `boot.vs` and `program_runtime.vs` on the release candidate's text of both files
without a conflict. That merged text was not compiled.

## Landing surface

| what | changes | why |
| --- | --- | --- |
| `src/vs/kernel/wasm/program_runtime.vs` | yes | 8 new functions, 5 changed |
| `src/vs/kernel/wasm/boot.vs` | yes | 1 import, 2 calls in `$ses_unit` |
| kernel rebuild and census | yes | both files are kernel ports |
| records of `vs.kernel.wasm.program-runtime`, `vs.kernel.wasm.boot` | re-encoded | the ports' own records |
| records of the corpus | no change expected | no committed record holds a private name (0 directories `%01lfn*`, `%01hb*`), and no closure's name changes. The land's records check decides |
| pair, core, dev image | yes | linked over the new kernel |
| engine packs, both hosts (`linux-x86_64`, `darwin-aarch64`), `pin.h` | yes | the packs hold the pair, and the landed pair is in their source key |
| front seed (`src/vs/main/front.*`) | no source of it changes | neither file is in `front.sources`, so the check passes with the seed as it is. A front compiled by the new pair names one function anew: `front.names` has `vs.main.fs/move-file` under two private names made from addresses |
| `docs/import-dag.md` | no | `boot` already imports from `program` |

**Do not push the source commit to `main` by itself: the push check does not stop it.** `check-pin.sh` prints OK on 181be57c9, because the
source of a record is outside its key. It refuses once the landed pair is committed without new packs.

## Cost

Seconds, from `toolchain/prices.tsv`. A train that rebuilds the kernel anyway pays the first two rows once for all its changes.

| step | price |
| --- | --- |
| land with a kernel change (`landing-kernel`: census 1594, rebuild 241, linkstream 4, link 351, land 282) | 2472 |
| dev image (`link-redef`) | 524 |
| battery | 1143 |
| host smoke | 102 |
| whole suite | 17082 |

Not in the price list: the Linux pack, and the census when `boot.vs` changed too (the row was measured over
`program_runtime.vs`). The Mac pack took 91 and 105 minutes on 4 cores (`toolchain/engine-prebuilt/PIN.md`).

## Commands

Build, once, with everything else the train carries (`docs/procedure.md` §3):

```bash
KERNEL_KEYSTREAM=1 KERNEL_CENSUS_CHUNK=50 bin/vs build --land <work> <source-commit> --kernel --tests "test/vs/k6_letfn_multi_arity_test.vs test/vs/letfn_hoisted_capture_test.vs test/vs/letfn_outer_capture_test.vs test/vs/t8_hoist_test.vs"
```

Then on the installed pair. **An earlier version of this file gave `bin/vs run test/hosts/…` here. On `main` that fails**:
these tests start programs, and `main`'s `vs run` serves none (`no host serves op family :proc`; the backup branch's does).
On a tree with `main`'s launcher, compile the test, then run it with the host bridge on, from the root of the tree:

```bash
bin/vs compile test/hosts/private-names/replaced.vs -o build/t.wasm
```

```bash
src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ $PWD/build/t.wasm
```

The same two lines for each of these. Each writes to a full path (`$PWD/build/…`), which this route needs: it takes a relative one
from the root of the disk. The tests are on the backup branch, not in 181be57c9. `replaced.vs` is the one that fails on `main` today.

| test | expected |
| --- | --- |
| `test/hosts/private-names/session.vs` (the quick one, first) | 17 of 17 |
| `test/hosts/private-names/replaced.vs` | 12 of 12 |
| `test/hosts/private-names/driver.vs` | 16 of 16 |
| `test/hosts/private-names/letfn.vs` | 5 of 5 |
| `test/hosts/closure-names/mixing.vs` | 8 of 8 |
| `test/hosts/closure-names/driver.vs` | **known red**, 1 of 6: `the same function in two files is one closure: 2, not 1` |

The numbers are for a front that keeps records per file. **On `main`'s front two of these read differently, see below.**

All of them were run by these two commands on `main` 958fa00a9e2 as it is, without the fix (2026-12-29). Each ran to its `RESULT` line and
wrote nothing outside `build/`:

| test | `main` without the fix | log |
| --- | --- | --- |
| `session.vs` | FAIL (12) of 17, as it should: it checks the names | `main-session.out.txt` |
| `replaced.vs` | FAIL (4) of 12, as it should | `replaced-main-test.out.txt` |
| `driver.vs` | FAIL (1) of 16: `it changes no name below it` | `main-driver.out.txt` |
| `letfn.vs` | PASS, 5 of 5 | `main-letfn.out.txt` |
| `closure-names/mixing.vs` | PASS, 8 of 8 | `main-closure-names-mixing.out.txt` |
| `closure-names/driver.vs` | FAIL (2) of 6 | `main-closure-names-driver.out.txt` |
| `twice.vs` | PASS, 5 of 5 | `main-twice.out.txt` |

Then:

```bash
scripts/gate-battery
```

```bash
scripts/host-smoke
```

```bash
bin/vs test -v
```

Before the push:

```bash
bash toolchain/engine-prebuilt/check-pin.sh HEAD
```

**If the train keeps `main`'s front, expect three reds that say nothing about the fix.** Three checks read the records a run keeps per
file, and `main`'s front keeps none for a program that requires files (`src/vs/main/run.vs`, `run-incremental`), so they count nothing:

- `driver.vs`, `it changes no name below it`: `#{}, then #{}`. The check is left as it is, for infra to look at on the candidate.
- `closure-names/driver.vs`, `the same function in two files is one closure`: `0, not 1`. The known red says `2, not 1`.
- `closure-names/driver.vs`, `two outer functions and two inner ones`: `0, not 4`. So 2 of 6 fail there, not 1 of 6.

An empty answer is what tells them apart: names or a number above 0 in one of these lines is a real result. `session.vs` starts its own
compile session and checks the names without that front.

Measured with the fix on `main`: with this commit's functions put in `main`'s own session image, `session.vs` passes 17 of 17
(`session-on-main.out.txt`; no pair, a splice, the launcher of 3ecb5486b) and `replaced.vs` 12 of 12. The other tests were not run there.

## What it is worth on `main`

**A wrong answer, exit 0, on `main` 958fa00a9e2 and on the release candidate.** One file, three launches, as a user has them:

1. a function `k` with a `letfn`: right.
2. a second one, `a`, added: right.
3. `k` taken out, a third one, `b`, put in: `b` answers `a`'s value.

`a`'s record was kept from launch 2. `b` is compiled in launch 3 at the addresses `a` had, so both hold the same two private
names and the program keeps one body. It takes one file and one session per launch; per-file records are not needed. Two edit
sequences of this shape fail on both trees. Others were right, because their addresses did not meet, so how often a user
meets it is not known. `test/hosts/private-names/replaced.vs`; `replaced-*.out.txt`; README.md, "one file, edited".

With this commit's functions in `main`'s dev image, both sequences are right. That is an image made for the test, not a pair.

## Known limits

- A closure that holds a function with a name of its own can get two names for one text (`closure-names/driver.vs`, one red
  line). README.md, "The closure gap". It gives no wrong answer in any case tested.
- A form replaced and brought back in one compile session gets higher numbers than in a fresh one. A landing's records should
  come from a fresh session if they are to be compared byte for byte.
- **A known gap of the per-file records front, to fix before any release takes that front:** a `.clj` file with one top-level
  line twice, one of the two then deleted, still runs both and exits 0. With a `letfn` in the line the first launch does not
  start. Absent on `main` and on the current release candidate, both run, 12 launches each. README.md, "One text twice in a file"; `test/hosts/private-names/twice.vs`, known red, 4 of 5.

## Not in this handoff

- The sibling-`let` fix (400bbec7805d) is already in the current release (landing #27, 12 of 12). Do not add it again.
- After the train's pair exists, this lane runs the drivers, the battery, the host smoke and the suite on it and adds the
  result to README.md.
