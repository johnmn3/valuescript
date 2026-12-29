# Handoff to infra: private function names, for the release train

2026-12-29. John accepted this fix as a release-train item. It is not landed, no pair is built from it, and nothing of it is on
`main`. This lane stands by until the release train has a pair.

## What to take

**One commit: the head of `claude/dreamy-meitner-3h03ct-backup-private-names-on-main`**, made on `main` 958fa00a9e2:
181be57c94f72151d291d577d447ae0a15585cf5. Tier 1 is green on it.

Do not cherry-pick c32ff85d3 or 493f85b39 from the backup branch. c32ff85d3 changes one kernel file, but it stands on an
earlier piece of the same fix that went into that branch with other work: `$formtext`, `$form_digest`, `$lf_hex`, `$lf_ofform`
in `program_runtime.vs` and the import and two calls in `boot.vs`. On `main` the pick conflicts. The commit above holds both
pieces and nothing else.

`lane/release-b` was not on origin when this was written (`git ls-remote origin 'refs/heads/lane/*'`: pair18b, pair19,
pair20, pair21). The base assumed here is `main`; on another base, check that `$cidh`, `$lf_walk`, `$hb_lift` and `$ses_unit` are
`main`'s before the pick.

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

Then on the installed pair. `session.vs` is the quick one, run it first:

```bash
bin/vs run test/hosts/private-names/session.vs
```

```bash
bin/vs run test/hosts/private-names/driver.vs
```

```bash
bin/vs run test/hosts/private-names/letfn.vs
```

```bash
bin/vs run test/hosts/closure-names/mixing.vs
```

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

Expected: `session.vs` 17 of 17, `driver.vs` 16 of 16, `letfn.vs` 5 of 5, `mixing.vs` 8 of 8, and **one known red**:
`bin/vs run test/hosts/closure-names/driver.vs` fails 1 of 6 (`the same function in two files is one closure: 2, not 1`).

If the train keeps `main`'s front, `driver.vs` should also fail `it changes no name below it`. That check reads the records a
run keeps per file, and `main`'s front keeps none for a program that requires files (`src/vs/main/run.vs`, `run-incremental`).
This is read from the source, not run. `session.vs` checks the names there. `closure-names/driver.vs` reads the same records,
so what it says on that front is not known.

Measured so far on `main`: with this commit's functions put in `main`'s own session image, `session.vs` passes 17 of 17
(`session-on-main.out.txt`; no pair, a splice, the launcher of 3ecb5486b). No other test was run on `main`.

## What it is worth on `main`

`main` does not answer wrong today: it compiles all of a program's files in one session. The wrong answer needs records kept
per file (a9cc1fa80bf, not on `main`). On `main` the fix makes private names the same from run to run, and it has to be there
before per-file records land.

## Known limits

- A closure that holds a function with a name of its own can get two names for one text (`closure-names/driver.vs`, one red
  line). README.md, "The closure gap". It gives no wrong answer in any case tested.
- A form replaced and brought back in one compile session gets higher numbers than in a fresh one. A landing's records should
  come from a fresh session if they are to be compared byte for byte.
- If the train takes the per-file front of the backup line: a `.clj` file with one top-level line twice, one of the two then
  deleted, still runs both and exits 0. With a `letfn` in the line the first launch does not start at all. Older than this fix,
  not fixed. README.md, "One text twice in a file"; `test/hosts/private-names/twice.vs`, known red.

## Not in this handoff

- The sibling-`let` fix (400bbec7805d, `-backup-sibling-let-on-main`) corrects a wrong answer that `main` gives today. It
  changes the same file, merges over this one without a conflict (`git merge-tree`; not built), and would share the rebuild. It waits for John's yes.
- After the train's pair exists, this lane runs the drivers, the battery, the host smoke and the suite on it and adds the
  result to README.md.
