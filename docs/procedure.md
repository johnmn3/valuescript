# The build procedure — lane, collation, landing

This file is the one copy of the build procedure. Root `CLAUDE.md` and root `AGENTS.md` point here and carry none of it;
`scripts/check-procedure-current` tracks this file, `toolchain/prices.tsv`, both root files and the build tools, so
a branch that has not merged main's latest change to any of them reads STALE and the by-form drivers refuse to build on
it. Where any other text — an older branch, a nested doc, a brief, a landing commit's message — disagrees with this
file, this file governs.

**Landed means on `main`** (John, 2026-12-07 1:30 AM ET: "Get things on main so I'm no longer fucking with branches. That's what we mean by landed"). Work starts from `main`; a finished change is pushed to `main` as a normal fast-forward (fetch and merge `origin/main` first; TIER1 GREEN; never force, never `--no-verify`, no PRs), and engine packs and pins travel with any change to the source key in that same push.

A price in this file is a row of `toolchain/prices.tsv`, written `[price:<leg>]`, and nothing else:
`scripts/check-prices` fails a duration here that is not one. Every row carries its date and the receipt it was read
from. The by-form drivers stop a run at twice their row (`toolchain/price-guard`, THE TWO-TIMES STOP): past that a
leg is a diagnosis to make, not a run to repeat or a bound to raise.

## 1. The lane — the normal way to work: THE FAST LOOP

Edit a form → THE SESSION compiles it → the loader puts it into the RUNNING dev image → the form's own tests → commit its
records. No mint-file, no probe pair, no cut, link or land for a change the dev image serves. One edit, compile + load +
a call of the new body, is [price:t-edit] (`toolchain/fast-loop` is its receipt).

1. **Start from records.** A worktree off current main; an existing branch merges origin/main first.
   `bash scripts/check-procedure-current` must read CURRENT (the session-start hook prints it). Never compile the
   corpus from source to begin work. Once per box: build the C embedder (`src/term/hosts/c/build`: wasmtime 45.0.1's
   prebuilt C API, no Rust build) and the native launcher (`src/engine/aot/out/vs-aot`, which `vs build`
   runs the build's tools under: the `vs.host` proc family). **Every build step is a `vs build` verb**
   (`toolchain/vs-build.vs`, run by `bin/vs build`); no Python or bash records tool is a step of this procedure. Take
   **the dev image** — the `:redef` link of the tree's records, its `.symtab` beside it — from the landing:
   `vs build --land` ships it beside the pair (`valuescript-dev.wasm`, `.symtab`, and `.key` naming the pair and the
   records tree), and `vs build --dev-image <work>` links it for the installed pair over the committed records. Every
   cross-form call goes through the callee's Var, so a redefinition reaches every caller. It is made once per landing and
   shared by every lane on the box, never per change. The shipped pair stays `:direct`.
2. **Start THE SESSION in the dev image, once:** `src/term/hosts/c/vs-embed --exec-load abi --dir <w>::/ <dev-image.wasm>
   session exec lazy session.vs` — `exec`: THE INLINER off and every fn definition's module exports `invoke.d0–d3`;
   `lazy`: the loaded-record registry names each definition's record; `--exec-load abi`: each request's records are loaded
   record by record into the running image (`docs/dynamic-link-abi.md` §3–§4: a row from `vr-row-alloc`, recorded by
   `vr-row-record`, the def published through its Var) — no link. Requests are the session's own seam
   (`<op> <id> <n>\n` + n bytes; `R` / `E` rows answer).
3. **Work per form.** Edit the form in its file with file-scoped `vs src!`, then send it to the session as ONE `eval`:
   `(in-ns '<ns>)` once per namespace; the edited form; a call of it — the `R` row answers the new body. THE SESSION
   resolves only what it compiled: a sibling definition the form names and the session has not compiled is declared first,
   `(declare <sibling> …)`, and the image's own member answers the call by name at run time. Callers are never recompiled:
   their calls reach the new definition through its Var. `toolchain/fast-loop <dev-image.wasm>` is the loop's receipt
   (a compiler form, a leg-needing compiler form, a leg-needing core form; every answer checked, each edit timed); run it
   when the dev image or the embedder changes. **Not on the fast loop** — take the harvest in step 5 and a probe pair if
   the change needs a pair: a macro or anything other code is compiled _from_ (an inlined fn, a constant, an emitter
   rule: [price:t-dep] on top), a kernel port (`boot.vs`, `slab_io.vs`, `vars.vs`, `program_runtime.vs`, `closures.vs`),
   and a form the session refuses (`E` row) or the loader refuses (`X` row).
4. **Run the form's named tests** (`vs test <pattern>`), nothing wider.
5. **Harvest the changed records — through THE SESSION:** `vs build` (no arguments) reads the records check, plans the
   stale set by file and family (`vs build --plan` prints it and stops), harvests every stale corpus file through
   `toolchain/session-start.vs` under the native host beside the kernel ports' re-encode, and checks again; it ends
   `stale 0 · doubled 0` or exits 1. The harvest writes the records a file mint would (model-migration FAST PATH step 4;
   MEASURED 2026-11-18, `core.vs` with one form edited: [price:harvest-form], the edited record and its stamps
   byte-equal to a file mint's [price:mint-file]; every caller built against an edited form recompiles with it — its closure over the `built/` stamps).
   The file mint is not a lane's harvest; it is the landing's re-mint (core / universe / a family) [price:mint-file]:
   `vs build mint <vs-tree> <cwd> <work> <out-root> [--builder <wasm>] [--into-existing] [--serial] core|universe|<path>=<logical>`
   (the default builder is the shipped pair), and the eve family's is `vs build eve-mint <vs-tree>
   toolchain/eve-closure.txt <out-root> [<work>]` on the dev image. The records tree is the shipped pair's own lineage:
   every record in `records/` names its minter (its `minter` line); the tree's builder of record is the one the records
   check prints, and the pair in `src/vs/kernel/wasm/` was linked from those records. A mint into a copy is diffed
   against `records/` and exactly what changed is copied: the edited def's record, the record of any def that inlines
   it, the `built/` stamp renames in dependent defs' directories (add new-named stamps, delete old-named ones, replace
   changed payloads), and the records whose only change is a `minter … cutoff=` line (the evidence that the new pair
   reproduces the tree's output). The records check must then read `stale 0 · doubled 0`. When the session writes the
   records, they are committed as written.
   **The harvested records ship as a delta (§1a):** `bin/vs release cut <library>` cuts them over the pinned release,
   [price:release-cut], and `release/RELEASE.edn` is committed with them. A change the dev image serves needs no pair,
   and it needs no landing either.
   - **The provenance rule** (the records check enforces it: `vs.toolchain.records`, `src/vs/toolchain/records.vs`,
     run by `vs build` and by `toolchain/records.vs check <root>`): a
     record is valid while its source span, its var / macro / template dependencies (its `built/` stamps), its layout
     family (its `layout` line, recomputed from its modules) and its minter's identity are unchanged. A record minted
     by a builder other than the tree's builder of record is valid only when the two are shown equivalent FOR ITS
     FILE — a record of the same source carries both, minted by one and reproduced byte for byte by the other's
     re-mint — and no record anywhere shows them diverging (`minter <Y> diverged=<X>`: `write` marks a re-mint that
     changed a record's output while its span and every stamped dependency stayed the same). Otherwise `check` reads it
     STALE, naming the divergence, or `unverified` for a record copied from a fresh-root mint; a hybrid tree is
     detected, not an honour-system violation. A recompiled record whose output digest
     is unchanged stops the propagation: it keeps its bytes and its minter, gains a `cutoff=` naming the new builder,
     and moves no dependent's stamp (provenance lines are outside the digest a stamp names). After a landing replaces
     the pair, the next harvest uses the new pair; the tree reads clean without a second mint. A landing re-stamps the tree with its pair (THE RE-STAMP, `vs build --land`'s
     `restamp!` after the dev image): the installed pair re-mints the universe and eve's closure into `records/`
     (`--into-existing`), so every record names it (minter or `cutoff=`) and a record it emits differently is
     re-minted as its own; the landing refuses unless the check then reads `stale 0 · doubled 0` with the installed
     pair as builder of record, and those records go in the landing commit. Without it (the landing of pair
     3d8cfced, 2026-12-12) every later harvest by the installed pair read its own output diverged.
   - **The eve mint's memory** (ledger entry, 2026-12-18). The eve mint — a lane's, and THE RE-STAMP's second step,
     `restamp-run!` in `toolchain/vs-build.vs` — is ONE session on the dev image (`session lazy macros library certs`):
     a `load` for every source form of the closure's files, then `emit`, then `dump`, then the write, the stamps and
     the check. The image's memory maximum is 32,768 pages and is not raised (pointers and tags assume 2 GiB).
     MEASURED 2026-12-17/18 at 97c8a4f76d7 (149 files, 4,409 requests): 28,305 pages after the last load (the `P` row
     of request 4407), then the session trapped — `out of memory: no memory left in the slab, building a map` — and
     the dump did not answer (no `D 4409`, no `p.rec`); `eve-mint-par --slices 3` died the same way in each of its
     three sessions, because a slice's session runs every load (its plan prints `cost 1.000 of the serial` a group).
     - **Written 2026-12-18, NOT BUILT, NOT TESTED:** `ses_leaf` and its slot's first write in `session`
       (`src/vs/kernel/wasm/boot.vs`, THE SESSION'S LEAF PAGE, ss+1524). A leaf past 10,216 B took a 1 MB region (16
       pages) of its own and used only its bytes of it — once a module of that size when a request flattens its
       records (`ses_flat`), once an installed module (`ses_install`), once a source or a cached span of that size.
       It now takes its block from the session's current coalescing page and claims a fresh page only when that one
       refuses, as `kb_alloc` and program-runtime's `alloc_sized` do. No record byte changes; `eve-mint`'s arguments
       and `restamp-run!`'s call are unchanged. It is a kernel port's edit: a session has it only on a pair whose boot
       module was assembled from it, so THE RE-STAMP has it only when the landing's own kernel does.
     - **What it is expected to return, and from what:** in the records tree of 2026-12-12 (c5806b807a5) the eve
       family held 253 modules past 10,216 B, 7,116,178 bytes together — 4,048 pages as a region each, 109 pages as
       bytes. The count in the tree of 2026-12-18 was not taken (no session was run for this entry); the next eve
       mint's `P` row at its last load is the measure.
     - **NOT established:** what the dump needs before its arena. `ty-close!` (`src/vs/analyzer.vs`) re-solves every
       definition the session inferred, in the run's scope, and `pair_dump` refuses under 512 free pages; the four
       sessions above had 4,463 pages left after their loads and did not fit `emit` and that. Whether the pages
       `ses_leaf` returns cover it under the one model is read from the next run, not from the code.
     - **NOT written, each with its reason:** (1) dropping a module's builder record once `ses_flat` has copied it,
       or any other release of a form's compile data in the run's scope — `docs/memory-model.md` names that release
       as U2.4's and not built, and a drop of a block a record or a pending root still names is reused under it: it
       cannot be shown safe from the code without a run. (2) A slice that does only its slice's work: under `macros
       library` a top-level defn's Var store loads with its form, so the loads frame nearly every module and `emit`
       frames only the roots nothing reached; the loads are the 28,305 pages, and every slice must run all of them.
       (3) The mint in rounds by closure (`eve-mint-par --max-load`): the closure of `eve/atom.cljc` is 134 of the
       149 files, 0.910 of the list's bytes, so its round is nearly the whole mint. Rounds that install the earlier
       rounds' records (`inst`) instead of loading their sources would divide the memory, but nothing shows their
       records equal a single session's byte for byte (which templates a round sees, an installed type text against
       an inferred one), and the write's cross-check has no run to stand on.
   - A builder's records are sound only if the four witnesses read as expected on a pair linked from them
     (`atom.broker@399c0d854:docs/build-system/09-build-recipes.md`, Recipe B); a clean records check says the tree is one lineage by
     rule, not that the lineage's builder emits sound code — that is the witnesses' question.
6. **Push small.** The commit is the edited source files + the changed record files. Nothing else.
7. **A lane does not build a pair.** No cut, no link, no land, no bake, no battery, no whole suite in a lane: a lane's
   full build proves a tree that will never ship. A lane runs the tests its change names (`vs test <pattern>`). A change
   the dev image serves needs no pair at all. A lane whose job is a proof over a pair (a kernel fix shown to work) runs a
   **probe pair** [price:probe-pair] — `vs build --link <work>`: the harvest and check, the linkstream and one link (it
   builds its own template from the records) — never a full link-land.

### 1a. The records release — deltas, refreezes, explicit upgrade (THE SWARM)

The shipped records are a release: a frozen base jar `a.b.c` plus an ordered chain of delta jars `a.b.c.d`, pinned by
sha256 in `release/RELEASE.edn`. The rules are `docs/release/RELEASE-MODEL.md` and the design is
`docs/release-model-PLAN.md`. The verbs are `bin/vs hydrate | upgrade | release cut|refreeze|check|status|push|pull`,
run by `toolchain/release.vs`. Blobs live in the store mirrored to `r8-artifacts/records-image`. The first base is 0.9.4.

1. **Start in sync.** Fetch and merge, then run `bin/vs hydrate` [price:release-hydrate]. A tree's `records/**` and its
   `RELEASE.edn` always move together in git.
2. **Edit, harvest, test** as in §1 steps 3–5.
3. **Cut:** `bin/vs release cut <library>` [price:release-cut]. Every `records/**` entry that differs from base + chain
   goes into delta d+1. The cut runs THE CAP GATE first:
   - Every touched record, and every record whose callee closure reaches one, is proven against its library's
     `release/caps/<lib>.caps.edn`.
   - A delta may redefine only its own library's Vars, unless it carries an owner grant.
   - An unknown host function is refused.
   - Each row's basis names the delta that last touched its record.
4. **Publish:** run `bin/vs release push` (fast-forward only), then TIER1, then commit `release/RELEASE.edn`, the
   records and the sources together, then push and verify with ls-remote.
5. **Parallel cuts and collisions.** Two agents may cut over the same head. The second push meets a git conflict on
   `RELEASE.edn`. Never hand-merge it: take the remote's manifest, merge the records, rebuild, and cut again.
   - A tree still carrying a record that another delta superseded is refused at cut (*the tree is behind*).
   - A row with a stale basis is refused at the chain check, at cut and at hydrate.
   - No body is overwritten silently.
6. **Refreeze — coordinated, one agent, quiet chain.** `bin/vs release refreeze` folds base + chain into base
   `a.b.(c+1)`. The folded image is re-proven whole and is refused unless two refreezes are byte-identical and equal
   to base + chain. Push it, commit the manifest, and announce it; everyone else merges and hydrates. A minor update
   is a delta; a larger one is a refreeze.
7. **Upgrade is explicit.** A launch only prints a once-per-manifest notice: `bin/vs hydrate` installs the pinned release
   on a tree with nothing installed (a fresh clone), and `bin/vs upgrade` (the engine pack, then the records release)
   moves a tree that has an older release installed. A refused hydrate moves nothing: wrong
   sha, broken chain, caps bundle or lib sha mismatch, a recomputed verdict red, or a caps move without a
   `:cap-changes` row.
8. **Caps changes** are reviewed edits to `release/caps/<group>/<lib>.caps.edn`.
   - Each file carries its review: a reason for each capability (`:review {cap reason}`, naming exactly its `:caps`),
     and `:by` and `:why` for the change. `check-bundle!` refuses a budget without them.
   - `toolchain/release.vs` `caps-change <tree>` re-stamps `RELEASE.edn`'s `:caps` and writes one `:cap-changes` row
     per library moved, at the pinned version.
   - `caps-change <tree> <store>` first re-proves the pinned release's post-chain image, whole, against the new bundle.
   - A cut does the same on its first delta.
   - A hydrate refuses a caps move the rows do not lead to, following the rows through every move from the installed
     manifest's sha.
   - Narrowing is always allowed, and is recorded the same way.
   - The move changes the bundle's sha, so every machine verifies the whole chain again at its next hydrate. Run it at
     a refreeze where there is a choice.
   - History: unit 4's `caps-edit` was the first verb to write the row (2026-12-11,
     `docs/receipts/2026-12-11-type-system-u4-step1/`). It wrote the flat `release/caps/<lib>.caps.edn` layout, and it
     retired at the 2026-12-14 merge of the base, which refuses that layout.

What still needs a landing (§3): a kernel port, the shipped pair, the seeds, a change the loader cannot route through a
Var. After a landing, the next records base is a refreeze.

## 2. Collation — merges and hygiene only

1. **Resolve** by composition: keep both sides' deliverables. Where both sides changed the same behavior, that is a
   semantic conflict — stop and report it; never pick a side silently. Records merge as add/delete pairs by
   construction (one directory per def, digest-named stamps); a records conflict is resolved per def, never by taking a
   whole tree side.
2. **Sweep** the COMMITTED composed tree, unfiltered: `git grep -l -E '<{6}|>{6}' <commit>` — zero hits beyond the
   standing prose-baseline set. A filtered grep does not count.
3. **Push the collation branch.** No gates, no builds. A composed, swept collation is banked state: commit forward,
   never `reset --hard` past it.

Forbidden: an old-school build check (a chain run, a windowed compile, a regen) as evidence about a tree; `vs test` or
any tooling that writes sources concurrently with a git merge in the same tree; `--ours`/`--theirs` over a whole records
tree or generator file.

## 3. The landing — one pair production, and the validation its change names

A corpus or kernel change reaches the shipped pair at a landing: the by-form build run once over the merged tree, as ONE
command — `vs build --land <work> <source-commit> [--kernel] [--tests "<the change's own test files>"]` — which runs
these steps in order, stops at the first red with its log named, and nothing else:

| step `vs build --land` runs                                                                                                  | when                                                                       | price                  |
| ---------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------- | ---------------------- |
| the harvest of the stale set and the records check (§1 step 5); it refuses to link past `stale 0 · doubled 0`                 | always; a stale kernel port re-encodes whole (`vs-build.vs` `kernel-leg`)  | [price:kernel-census]  |
| the kernel leg, `KERNEL_KEYSTREAM=1` set on it, in a fresh rebuild dir; the census (see _The kernel's build mode_)            | `--kernel`: only when a kernel source changed                              | [price:kernel-rebuild] |
| the runtime leg, `KERNEL_KEYSTREAM=1`, and its census                                                                         | with `--kernel`                                                            | —                      |
| the linkstream of the records (`vs.toolchain.records`)                                                                        | always                                                                     | [price:linkstream]     |
| THE LINK (`vs.main.seslink/link-stream!` behind the procedure check and the two-times stop; template from records first)     | always                                                                     | [price:link]           |
| the land (`byform-land`: its checks and THE SPEED GATE)                                                                       | always                                                                     | [price:land]           |
| the nine landed files installed into `src/vs/kernel/wasm/`; `.unresolved-callees` read                                  | always                                                                     | —                      |
| the dev image (§1 step 1) linked over the same stream and shipped beside the pair                                             | always (refused while the records tree has uncommitted changes)            | [price:link-redef]     |
| `vs test <the change's own test files>`                                                                                       | `--tests`                                                                  | —                      |

A landing whose change is records only costs [price:landing-records]; one that changes a kernel input costs
[price:landing-kernel].

Tier 2 (`docs/maintenance.md`) then reads the installed pair before it is pushed: `scripts/gate-battery`
[price:battery], then `scripts/host-smoke` [price:host-smoke]. A red gate stops the push and is fixed at its producer.

**A delta is not a landing.** A records change that the dev image serves ships as a delta (§1a): [price:release-cut] to cut and
[price:release-hydrate] for every consumer to hydrate, against [price:landing-records] for a records landing. A
refreeze folds the chain into the next base `a.b.(c+1)`. Its price is a full re-proof of the image, the same work as
the first base [price:release-base]. Use one when the chain grows long, or after a landing changed the pair the
records are linked against.

**The kernel's build mode — three legs, one flag name, one census each.** `KERNEL_KEYSTREAM` is not one setting.
It is read in three places, by three separate invocations, and each decides a different artifact's mode:

- **The kernel leg** — `scripts/kernel-rebuild` reads it when the kernel is rebuilt. Set (=1) there, the
  transpiler lowers the kernel's plain data-memory accesses to `ks.vs` shim calls and the built kernel carries
  the `ks_lowered` export. Unset or =0 there, the kernel is plaintext. No later step can change a built
  kernel's mode: the link's template consumes `kernel.wasm` as a committed input, exactly as it stands.
- **The template leg** — `toolchain/byform-link` exports it (default 1) when it builds its template, and `bake-cut`
  assembles the port modules from their K1 records. It says nothing about `kernel.wasm`.
- **The runtime leg** (2026-10-30) — `scripts/kernel-module-build runtime` reads it (default 1) when
  `runtime.wasm` is rebuilt; set, the module is lowered and carries `ks_lowered`. `runtime.wasm` is the template's
  third committed input (bake.vs `load-inputs`), its bodies run in the pair, and `bake-cut` refuses a K1 template over a
  `runtime.wasm` without `ks_lowered`. MEASURED before this leg: the plaintext `runtime.wasm` in BUILD 1's K1 pair
  made `ks_enable_flip_test` trap or hang in 10 of 10 runs (`runtime_box_i32`'s raw payload store under the
  keystream).

**The ruling (operator, 2026-10-13; reaffirmed 2026-10-28): a shipped kernel is always the K1 build.**
Encryption capability is not a build-time option: the K1 kernel carries the shims with their runtime switch
(`ks_enable` / `ks_disable` / `ks_enabled`, per-pointer fall-through), which is what makes slab encryption a
per-atom runtime choice — off for local atoms, on for network atoms. A plaintext kernel can never encrypt,
for any atom. So at any landing that rebuilds the kernel, `KERNEL_KEYSTREAM=1` is set explicitly on the
kernel-rebuild invocation itself — never merely inherited from the environment, and never assumed from the
link's banner — in a fresh rebuild dir (the rebuild caches fragments per flag setting; see the kernel-rebuild
header).

**Census before the link.** Before `byform-link` runs over a rebuilt kernel, census the binary: the `ks_lowered`
export present in `kernel.wasm` (`wasm-objdump -x`) reads K1; absent reads plaintext, and a plaintext kernel
does not proceed to a landing link. The census result is recorded with the landing.

**Provenance.** The landing writes `src/vs/kernel/wasm/kernel-provenance.json` with the two flags and the
census as three separate fields — the kernel leg's `KERNEL_KEYSTREAM`, the template leg's `KERNEL_KEYSTREAM`, and
the census result — beside the kernel's sha. A single flag field describing "the build" is the defect that
shipped the mixed pair of 2026-10-28 (the then cut leg 1, kernel leg unset, kernel plaintext under a provenance that
read `KERNEL_KEYSTREAM=1`); it is not a provenance shape this procedure permits.

**Validation is what the landing's change names — nothing appended.** It is (a) the build's own checks, which the
drivers already run and refuse on: the link's preflight (the bytes layer) and its template's sealed sidecar, the link's
dropdel --verify and VALID compile, the
unresolved-callees read, the arm check (every name sent by name to a u.f<n> dispatcher that a member serves has
exactly one arm, `unresolved arms`; D9-32), the core's walk with no coarse fallback, both seals verified; and (b) the test files the change
itself names — its regression test, its pins. The gate battery [price:battery] and the whole suite [price:suite] are not
landing steps, at any landing, by default; each runs when the operator asks for it by name.

**One pair production per landing.** The link and land run once. The template is not a step and not an artifact: every
`byform-link` builds it from the records into its own work dir (`template.wasm`, its sha in `template.built`), never
reuses one across links, never commits or installs one, and `byform-land` reads only the one its link built (U4.4 (i),
D9-20). A red from (a) or (b) is diagnosed and fixed at its producer, then the changed records relink — never a second
link "to be sure".

**Not procedure, and never on a landing's path without the operator's word:** a second link, a universe records mint
[price:mint-universe] other than THE RE-STAMP (§1 step 5), a re-run to "confirm", an experiment from a research doc's open-question list. A full build
from source is never a debugging tool: find and fix in the per-form loop.

## 4. Independent checks of a landing

The records check over the records tree (`toolchain/records.vs check <root>`) reads `stale 0 · doubled 0` under the
provenance rule (§1.3); `toolchain/records.vs verify` binds a sealed artifact to the tree's current records; `toolchain/symtab.vs verify <module> <sidecar> <image> <sha256>` verifies both
sealed sidecars; pair identity is checked against the landed commit's git blobs, never against printed figures. A
rebuild from the same records tree reproduces the pair byte for byte. **The fixed-point check** (`toolchain/fixed-point
run <records-root> <builder> <work> [--link <cut-work>]`) reads both at once: the universe minted by the builder into a
copy of the tree, compared per definition with the tree (`FIXED-POINT: defs … · equal … · disagree …`, each disagreeing
record named with both producers), and optionally the relink over the same cut against the installed pair. These are
reads of an existing landing, run in the background when someone needs the answer — never steps of a lane or a
landing.
