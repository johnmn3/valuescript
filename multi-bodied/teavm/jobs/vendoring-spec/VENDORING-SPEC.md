# VENDORING AUDIT + SPEC — Eve and cohost vendoring in the TeaVM campaign trees

Lane H, 2026-11-13. Research + spec only: no pin was moved, no tree edited.

**Provenance line:** every number below is a blob-SHA content census over
GitHub API recursive tree listings fetched 2026-11-13 ~20:20–21:15 ET
(equal blob SHA = byte-identical content), plus content diffs of the
delta files themselves. Pins: atom.broker `lane-m/teavm-c1` @ 71eba79f99c8;
`lane-m/teavm-c10` @ fcf03ff5c4; `lane-m/teavm-c6b` @ 47924d3b7f;
`lane-m/teavm-c2` @ c8048a05df; `lane-m/teavm-c3` @ af007e0189;
`lane-m/teavm-c4` @ 442973bb34; `lane-m/teavm-c5` @ 9d28803cf1;
`lane-m/teavm-c9` @ ff641f85e0; `lane-m/cohost-on-eve-0931` @ 07112ed89b;
cohost.cljc main @ 9b1ffe06c8f6; SeniorCareMarket/eve main @ 4a9212981680,
release/eve-0.9.3.2 @ 1cd9da7f9b07; atom.broker main @ 163cb656cf03,
atom.broker release/eve-0.9.3.2 @ 99963c78e667. SeniorCareMarket/eve IS
reachable from this seat's API token (read access confirmed by tree
fetches). One scope caveat: atom.broker main's recursive listing
truncates at the API limit (60,445 entries returned); the VS-side census
covered the root manifests, vs/deps.edn, the full vs/src subtree, and a
filename search over the returned entries — absence claims for main are
scoped to that coverage.

**Correction provenance (2026-11-13 ~20:40 ET):** the Eve-side census
was re-run against atom.broker `release/eve-0.9.3.2` at its current
tip **a1d8db72616f** (Mac fix campaign round 18, 2026-11-14T01:29Z —
the branch moved past 99963c78e667 the same evening) and the campaign
branches at their current tips (c1 @ 9bf935882e; c10, c6b, c2, c3, c4,
c5, c9, 0931 unchanged from the pins above). Same method: blob-SHA
content census over recursive tree listings, none truncated. The
re-priced figures are in the CORRECTION section and §1.2.

---

## CORRECTION — the Eve source of truth (John's ruling, 2026-11-13 20:33 ET)

The original spec's Eve premise was **backwards**, and every section
that rested on it is corrected in place below. The wrong premise:
§1.5, §3 and §7 treated SeniorCareMarket/eve as Eve's development
home and vendoring source, and the atom.broker release line as a
divergent side line whose unpublished fixes were "export debt."

John's ruling: **development in the public repos is illegal for VS
currently.** The release branch *for* the public Eve repo is worked
on the **private** atom.broker branch `release/eve-0.9.3.2`;
SeniorCareMarket/eve receives the collated export at release time.
Therefore:

- **Source of truth for campaign Eve vendoring = atom.broker
  `release/eve-0.9.3.2`** (the private working line; current tip
  a1d8db72616f). All Eve re-vendors draw from that branch.
- **SeniorCareMarket/eve = export destination**, not a development
  source. Its main and its release branch are snapshots of the
  working line at export time.
- The ab↔SCM divergence the original §1.5 flagged is **the normal
  development-vs-export relationship**: mid-cycle, the working line
  is ahead of the last export by exactly the work not yet released.
  It is not debt and not the campaign's to reconcile.
- Consequence for the campaign copies: their base content (blob-equal
  to SCM main, §1.2) is an *older export of this same working line* —
  which is why 724 files still match the working line exactly. The
  operative staleness figure is against the working line's current
  tip (re-priced in §1.2), not against SCM.
- **VS-public note:** once VS is public, much of this vendoring
  machinery won't be necessary — development could happen in the
  public repos directly and the private working line / export
  two-step falls away. The driver contract in §3 is built for the
  current, private-development world; do not generalize it past
  that.

The cohost half of this spec stands unchanged: cohost.cljc main IS
developed directly in its repo (the 2026-11-13 landings banked
there first, then mirrored), so the marriage rule and the V1/V2
findings are unaffected.

---

## 1. Current state — measured

### 1.1 The cohost vendor copy (`multi-bodied/route2-teavm/vendor/cohost/`)

Present on all eight campaign branches (c1, c2, c3, c4, c5, c6b, c9, c10);
absent on 0931, which carries no cohost copy at all.

- **Mechanism:** a manual in-branch copy of cohost.cljc's `src/cohost/**`.
  `vendor/COHOST-PIN` is a passive 41-byte record — its content is
  `78ca47fc457870139f3768e78fd4f5cbf3222d25` (cohost.cljc main,
  2026-11-11T07:56Z) on **every** campaign branch. No sync script exists
  anywhere in the trees; nothing in `multi-bodied/teavm/build.sh`
  references the vendor dir. Consumption: `jobs/base-ladder.sh` puts
  `$MB/route2-teavm/vendor` on the body build's classpath as a root.
  Refresh, when it has happened, was by hand (Lane A's surgical mirror
  of 2026-11-13 is the lived example).
- **Staleness vs cohost.cljc main @ 9b1ffe06:** upstream `src/cohost/`
  has 53 files. The vendor copies hold 42 (c1: 43). Against main:
  - c1: 33 identical, 10 differ, 10 upstream files never vendored.
  - all other branches: 32 identical, 10 differ, 11 never vendored
    (the 10 + `hosts/teavm.clj`, which only c1 carries).
  - The 10 differing: adapter.cljc, atom.cljc, boot.cljc, cli.cljc,
    hosts/auto.cljc, rewrite.cljc (3 bytes), run.cljc, scan.cljc,
    shim.cljc, thread.cljc — moved by the Nov 13 landings (the
    16-file squint body set, the E4 clje/cljd seats, the cljd
    require-order fix).
  - The 10 never-vendored upstream files: `atom_eve_file.cljd`,
    `atom_eve_file.clje`, `atom_eve_file.cljs`, `clj_champaca.clj`,
    `cljd_completion.cljd`, `hosts/basilisp_prime.lpy`,
    `hosts/clojerl.clje`, `hosts/clojuredart.cljd`,
    `hosts/squint.cljs`, `squint_main.cljs` — i.e. the entire E4 seat
    set and the squint body have never entered the campaign trees.

### 1.2 The Eve copy (`eve/` subtree)

Present on all eight campaign branches and on 0931. **There is no pin
file for Eve at all** — no EVE-PIN, no manifest; the copy's provenance
is recoverable only by the content census below. Consumption:
`base-ladder.sh` composes `EVE_ROOTS` from `$T/eve/<adapter roots>`
with a fail-loud preflight per root file.

- **The base content is SeniorCareMarket/eve main @ 4a921298,
  exactly** — which, per the CORRECTION, is an older *export* of
  the atom.broker working line, not an independent source. On c1:
  of 831 files, 823 are blob-identical to SCM main; the only
  deltas are the overlay (§2.2). On 0931: 824/824 identical — a
  pristine SCM-main copy, upstream `hosts.edn`, no overlay. All
  other campaign branches share the same 823-file base.
- **Staleness vs the source of truth — atom.broker
  release/eve-0.9.3.2 @ a1d8db72616f (1,100 files) — THE OPERATIVE
  FIGURE** (census 2026-11-13 ~20:40 ET): every campaign branch
  measures the same, because all share the base above — **724
  identical, 100 differ, 276 missing (release-line-only), and
  campaign-only files are the overlay and nothing else** (c1: 7
  adapter files; c10/c6b/c2/c3/c4/c5/c9: 3 each; 0931: 0). The
  100-file differ set is path-identical on all nine branches; it
  includes `src/eve/atom.cljc` (campaign 86,038 B vs working line
  88,247 B) and `hosts.edn`. The 276 missing decompose as: **53
  files the SCM export also carries** — the substantive new
  release content, including `src/eve/numeric.cljc` (71,876 B on
  the working line), `record.cljc`, `edn.cljc`, `type.cljc`,
  `map_entry.cljc`, `hamt_batch.cljc`, `compare.cljc`,
  `clock.cljc`, `math.cljc`, `protocol.cljc`, `uuid.cljc` and 19
  test files — and **223 working-line-only files** (doc 115,
  test 46, adapters 35, src 15, impls 8, scripts 3,
  release-suite 1) that the release-time export filter excludes.
  A re-vendor from the working line takes all 276; whether the
  vendored copy should carry the 223 dev-side files or mirror the
  export filter is a manifest choice the driver (§3) names
  explicitly — it is not decided by the source. The :teavm
  adapters were proven against the campaign copies'
  `src/eve/atom.cljc`; the working line's differs (above).
- **Export-side context (the original SCM comparison, relabeled):**
  vs SCM release/eve-0.9.3.2 @ 1cd9da7f, the campaign copies are
  78 shared files stale and 53 files missing — that is the gap to
  the last *export*, kept here as context for what the public repo
  currently shows. It is not the vendoring source and not the
  operative staleness figure.

### 1.3 VS's Eve consumption (atom.broker main @ 163cb656cf03)

**There is no vendored Eve copy and no Eve pin in atom.broker main.**
The extraction landing removed `eve/`; the root `deps.edn` (122 B) and
`bb.edn` carry no Eve coordinate; `vs/deps.edn` declares `:paths []`
and no deps; `vs/src` (466 entries, fetched in full) contains no Eve
tree — VS's own kernel sources carry only `eve_constants.vs` /
`eve_disk.vs`. What exists on the VS side is build machinery
(`vs/toolchain/eve-kernel`, `eve-kernel.vs`, `vs/hosts/eve-mmap/`) and
Eve's own `:vs` adapter roots, which live in the Eve repo. The
in-repo, pinned, verifiable Eve consumption points in the fleet today
are exactly the in-tree copies of §1.2. Any VS-side Eve pin, if one is
wanted, does not exist yet and would be new work — it is not a
re-vendor.

### 1.4 bodies.cljc

`multi-bodied/src/cohost/bodies.cljc` (+ `atom_eve_file.clj`,
`atom_eve_file.lpy`, `atom_eve_sab.clj` in the same dir) is
**atom.broker-local material**: no `bodies` file exists in
cohost.cljc at the pin or at main. It is not upstream-owned and not
vendored; it is the cross-body mailbox layer owned by this repo.
Fleet state is divergent in three versions:

| blob | branches | content |
|---|---|---|
| 838710931e (10,269 B) | c1, 0931 | the one-thread API (call-async/await/serve-turn; the G5 reconciliation) |
| 8fb955d632 (6,739 B) | c10, c6b, c3, c4, c5, c9 | pre-refactor (sleep-poll `call` only) |
| d950c29ce9 (8,134 B) | c2 only | a third version, c2-local |

### 1.5 The Eve release line: development vs export (corrected)

"Latest Eve release branch" names one pipeline in two places (see
the CORRECTION at the top — the original version of this section
had the relationship backwards):

- **atom.broker release/eve-0.9.3.2** (current tip a1d8db72616f)
  — the **working line**: the release branch *for* the public Eve
  repo, developed privately in atom.broker because development in
  the public repos is illegal for VS currently. Its branch root
  *is* the Eve tree; it is still landing (Mac fix campaign rounds
  17–18, 2026-11-14T01:12Z / 01:29Z). **This is the campaign's
  vendoring source.**
- **SeniorCareMarket/eve** — the **export destination**. Its
  release/eve-0.9.3.2 @ 1cd9da7f is a *filtered export* of the
  working line (atom.broker main carries the filter set:
  `release/eve/exclude` + `release/eve/deny`), produced at release
  time; its main @ 4a921298 is the previous export, from which the
  campaign copies' base content derives (§1.2).

Shared-path compare, working line vs SCM release export: 814
identical, 45 differ, 223 working-line-only, 18 SCM-only; three
distinct `hosts.edn` blobs exist across the lines (SCM main and
SCM release share 7c070be1d2; the working line carries
df82eb2b77 — the campaign copies' overlay-bearing hosts.edn is a
fourth, 5333ba743b). Mid-cycle divergence between the two is the
expected state of a dev-vs-export pipeline — the working line is
ahead by the work not yet exported — not a defect, not debt, and
not the campaign's to reconcile. Rebasing the campaign onto the
working line loses nothing: the campaign copies' content is an
older export of that same line (§1.2).

---

## 2. Classification of every local delta

### 2.1 UPSTREAM-OWNED — marriage violations (fix upstream first)

These are changes to Eve- or cohost-owned files that exist **only**
in local copies today. Under the marriage rule they must be made in
the upstream repo and then re-vendored; a naive re-vendor before
that **silently deletes both**.

- **V1 — `boot.cljc` eduction fix (cohost).** Every vendor copy on
  c1, c10, c2, c3, c9 carries `install-eduction-reduce!` in
  `cohost/boot.cljc` (+1,040 B over the pin; two call sites): a
  CollReduce fix for `clojure.lang.IReduceInit` whose stated cause —
  cohost's AOT classes changing interface-pick order — is generic
  cohost behavior, not TeaVM-specific. Content check: upstream
  main's boot.cljc does **not** contain it. The c4, c5 and c6b
  vendor copies are pin-pristine — the fix never reached them
  either, so the fleet is internally split on a boot-semantics fix.
- **V2 — `atom.cljc` no-factory refusal (cohost, c2 only).** c2's
  vendor `cohost/atom.cljc` is a third version (37,450 B) found in
  neither the pin nor main: the C2 turn-15 fix making `make-atom`'s
  `:mem` path refuse by name (`{:cohost.atom/error :no-factory}`)
  instead of an opaque null-pointer trap. A genuine cohost.atom
  fix, banked into one branch's vendor copy only — absent upstream
  and absent from the other seven vendor copies. (Lane E2's P1
  miniature independently hit this exact trap shape on the JVM
  seat on 2026-11-13.)

Deltas that *look* local but are already upstream — they dissolve
on re-vendor and need no action: the `scan.cljc` `:teavm [:clj
:default]` rankings line (upstream at main; content-checked) and
`hosts/teavm.clj` (vendor copy blob-identical to upstream main —
Lane A's mirror holds at the current pin).

### 2.2 OVERLAY-OWNED — the named overlay set (carry + verify by content)

Canonical source for every overlay item is **lane-m/teavm-c1** (the
proven superset); the other branches' overlay copies are older
(crypto 998 B vs c1's 2,136 B; journal_file 4,361 B vs 6,348 B;
only region.clj agrees).

*Eve side — carried into `eve/` at every re-vendor:*

1. `eve/adapters/crypto/teavm/src/eve/crypto.clj` (c1 blob 61223eaca8)
2. `eve/adapters/http/teavm/src/eve/http.clj` (a11fa2996e)
3. `eve/adapters/http-server/teavm/src/eve/http_server.clj` (3cd95336d1)
4. `eve/adapters/journal-file/teavm/src/eve/journal_file.clj` (bdac9da5b0)
   — the EVJ1 :teavm adapter; per the standing record it and the
   ladder probe are a named overlay on any vendoring of Eve.
5. `eve/adapters/process/teavm/src/eve/process.clj` (82df5f4efe)
6. `eve/adapters/region/teavm/src/eve/region.clj` (67a54c46e8)
7. `eve/adapters/thread/teavm/src/eve/thread_host.clj` (71e40a8984)
8. **The `hosts.edn` `:teavm` vector** (c1: 17 roots) — an edit to
   an upstream-owned file. It must be carried as a *patch step*
   (insert/replace the `:teavm` entry in the freshly vendored
   hosts.edn), **never as a whole-file carry**: the standing
   failure mode is the 2026-11-13 t25 whole-vector hosts.edn edit
   silently reverting t28's http roots. Non-c1 branches carry an
   older 15-root vector (process/java + thread/jvm, no http
   roots, blob 41280da74e); convergence target is c1's 17-root
   vector, and the ladder's missing-root preflight fails loud if
   the vector and the adapter files disagree.

*Cohost side:* **none.** After V1/V2 are upstreamed, the vendor copy
must be a pure copy — any residual vendor-vs-pin delta at verify
time is by definition a new marriage violation and stops the run.

*Local-only — never vendored, never upstreamed (John's caveat set):*
the mini-java-cohost layer and the seat machinery:
`multi-bodied/route2-teavm/**` outside `vendor/` (body.clj, the
ladder, host .mjs files, `src/*.java` import surfaces),
`multi-bodied/src/cohost/**` (bodies.cljc + hosting files, §1.4),
`multi-bodied/teavm/**` (the fork, plugin, stubs, gen, driver, jobs),
and the campaign records. bodies.cljc's fleet divergence (§1.4) is
a local sync item, sequenced in §4 — canonical blob 838710931e.

---

## 3. Target state and the re-vendor driver contract

**Target state.** One source of truth per artifact: Eve content
is developed only on atom.broker's private `release/eve-0.9.3.2`
working line (SeniorCareMarket/eve is its export destination and
carries no development); cohost content only in
johnmn3/cohost.cljc. Every campaign tree's copies are *derived*:
byte-identical to a named source pin plus the §2.2 overlay, and
provably so by content census at any moment. A fix needed by the
campaign is made at the source first (Eve fix → the atom.broker
release working line; cohost fix → cohost.cljc), then re-vendored.
Local edits to a vendored file are forbidden; the verify step
treats any as a stop.

**The driver.** One driver per the standing harness rules —
`multi-bodied/teavm/jobs/revendor.sh` (to be built; this spec is
its contract), manifest-fed, never a per-run script variant:

- **Manifest** (one per target branch, checked in beside the pins):
  source repo + pin SHA per artifact (Eve pin = an atom.broker
  `release/eve-0.9.3.2` tip; cohost pin = a cohost.cljc main tip),
  whether the Eve copy carries the working line's full tree or
  mirrors the export filter (the 223 dev-side files, §1.2 — an
  explicit manifest field, not a driver default), the
  vendored path roots (`eve/`, `multi-bodied/route2-teavm/vendor/`),
  the overlay file list with expected blob SHAs (§2.2), and the
  hosts.edn patch step named as a step, not a file.
- **Steps, each resumable** (output present + hash-correct → skip):
  (0) *preflight, not FATAL* — pins resolve; upstream trees fetch;
  overlay blobs present at the canonical source; the target
  branch's tip equals the manifest's expected tip (a moved tip
  stops the run before anything is written — pins never move under
  a running lane); (1) stage the upstream trees at the pins;
  (2) census the *current* copy against its *recorded* pin — any
  delta not in the overlay list stops the run and is reported as a
  suspected marriage violation (this is the step that would have
  caught V1 and V2); (3) write the new copy + apply the overlay +
  write the pin files (EVE-PIN is created by this step — the Eve
  copy gets the pin record the cohost copy already has; pin files
  are written in the same bank as the content, never separately);
  (4) verify by content: vendored roots == pin + overlay, blob for
  blob, both directions (no missing, no extra, no differ); (5) bank
  with read-back verification.
- **One variable per number:** the pins live only in the manifest;
  the driver prints the same values it enforces.
- **Miniature-first:** the driver runs end-to-end against a toy
  branch (or a scratch prefix) before its first real branch —
  every step executing — per the standing rule; a driver defect
  found on a real branch is a local-proof failure.
- **Dual-bank skew:** where a file lives in two campaign trees
  (the fork `fix/` overlay pattern), the existing skew check runs
  as step (4b) and must report skewed=0 before the bank.

**What "rebase" means here.** The campaign branches are divergent
working branches of the monorepo; a whole-branch git rebase onto
current atom.broker main is *not* the operation (main deleted
`eve/` in the extraction; the collision surface is the whole
12k-file tree and it is not what the directive names). The rebase
in this spec is the **subtree re-vendor**: the vendored bases move
to the latest Eve release branch and the latest cohost main, per
branch, through the driver. If a whole-branch rebase is wanted
later, it is a separate, separately priced operation.

---

## 4. Per-branch plan, conflict surface, re-verification owed

Common conflict surface (every campaign branch, Eve figures
re-priced against the working line @ a1d8db72616f per the
CORRECTION): `eve/` — 100 stale files replaced, 276 added (53
release content + 223 working-line-only, subject to the manifest's
filter choice, §3), hosts.edn patched; `vendor/cohost/` —
all files replaced by main's 53-file set (10–11 new). Per branch:

| branch | extra surface | re-verification owed after its re-vendor |
|---|---|---|
| **c1** (BASE + sister seat) | V1 in its vendor boot.cljc (upstream first); overlay canonical source — its overlay is the reference, not a target of change | skew check (fork fix/ vs c10); ladder rungs A–E incl. JOURNAL-ROUNDTRIP on the working line's atom.cljc; E2's P1 miniature re-run; Lane F's in-body "cohost"-role proof re-run (it is the vendor copy's in-body acceptance); exchange regression (EXCHANGE-8 / EVJ1 ENGAGED / contention / snapshot-join) |
| **c10** (HOST) | V1 present; its `fix/` overlay is one half of the dual-bank pair (the other half is c1's fork) — re-vendor must not touch `fix/`; its Eve overlay is the old 3-adapter set → converges to c1's 7 + 17-root vector | skew check skewed=0 at the post-bank tip; M23 pin-check shape re-run on its route (PinCheck + census lines) |
| **c6b** (PERF) | vendor pin-pristine (no V1) — cleanest cohost re-vendor; bodies.cljc stale (8fb955d6) | step-0/step-1 measurement baselines are tree-sensitive: any number quoted from the old tree is calibration-only after the swap; the twin/varfold images' provenance lines must name the new pins; G4.7-style censuses re-derived if re-run |
| **c5** | vendor pin-pristine; carries the fork source of record for the fiber chain | the fiber-fix dual-bank (c5 fork ↔ c10 fix/) skew check; profile-pipeline arms re-proven if sizing v9 runs |
| **c4** | vendor pin-pristine | QUARTZ-3-class gate re-runs re-pin to the new tree (its contracts name tree pins) |
| **c3** | V1 present; route-B payload (30 MB) embeds the old tree — the payload is *of* the old pin | VMB-7's result, when it returns, judges the OLD pin's gates; a re-vendored c3 needs a re-packaged payload before any new venue run (named, priced as a payload rebuild, not a re-judgment of §19) |
| **c2** | **V2** in its vendor atom.cljc (upstream first, or the re-vendor deletes the turn-15 fix); its bodies.cljc is the third version (d950c29c) — disposition by the C2 record before any sync | phase-2 gate shapes re-run at the new pin if the gate is re-judged; the defn/no-factory behavior must be re-proven wherever V2 lands |
| **c9** | V1 present | G9.x measurements are tree-named; re-measure only if a gate is re-opened |
| **0931** | no vendor copy, pristine Eve — its Eve copy rebases to the atom.broker working release line by the same driver (overlay: none); bodies.cljc already canonical | bodies consumers (the MULTI-BODY plan's harnesses) re-run their miniature; the plan-of-record docs name the new Eve pin |

Fleet sync (independent of upstream, same campaign): bodies.cljc
838710931e → c10, c6b, c3, c4, c5, c9 once their stages re-pin;
c2's version dispositioned by its owner first (diff d950c29c vs
8fb955d6 is c2-stage material until judged).

---

## 5. Sequencing against the running lanes (freeze points)

Pins do not move under a running lane. Current runners and their
pins: **Lane E2** (Phase 2, on c1 — its step-4/5 builds compose
route2 body from c1's vendor + Eve roots; its measurement compares
against pre-change arms), **Lane G** (widening acceptance — census
priced against the current vendor classes; its supplier, when it
lands, dual-banks to c10 + c1 plugin/), **Lane F** (in-body
"cohost"-role proof on c1 — a build of the current vendor copy).

Order:

0. **Upstream first:** V1 → cohost.cljc (one landing, with its
   miniature: the eduction reduce shape on the JVM seat). V2 →
   cohost.cljc on the C2 owner's confirmation (it is their turn-15
   fix; the upstream shape is the same refusal). Each upstream
   landing moves the cohost pin the manifest will name — so this
   step completes *before* any manifest is frozen.
1. **Lane freeze on c1:** E2's closing measurement and F's proof
   land (or are explicitly checkpointed by the coordinator). G's
   acceptance build completes on the current tree copies it priced.
2. **c1 re-vendor** (driver miniature first, on a scratch prefix):
   Eve → atom.broker working release line pin, vendor → cohost
   main pin (post-step-0),
   overlay re-applied, EVE-PIN + COHOST-PIN written in the same
   bank. Then c1's re-verification battery (§4) — this battery is
   the fleet's proof the new pins compose; no other branch moves
   until it is green.
3. **c10** (after G's supplier landing is in both trees, so the
   skew pair is settled), then **c6b → c5 → c4 → c9 → c3 → c2** in
   bucket order, each with its §4 re-verification; c3's payload
   rebuild and c2's V2/bodies dispositions are their gates.
4. **0931** Eve re-pin last (it feeds no running build; its bodies
   consumers re-run their miniature).

If a lane must move before its freeze lifts, the exception is a
coordinator-named checkpoint bank from that lane naming the exact
tree state its results were measured at — results measured across
a pin move are not promotable.

---

## 6. Blast radius — now vs after the lanes land

**If executed now (all three lanes in flight):**

- E2: its step-4 sister image and step-5 one-pump measurement are
  pin-sensitive; a mid-flight re-vendor of c1 invalidates the
  build's provenance and the two-Worker comparison arm — the
  closing measurement would be owed again in full.
- F: its proof *is* a verdict on the current vendor copy; re-vendor
  voids it and the proof is owed again post-swap — doing both now
  pays the proof twice.
- G: the widening was census-priced against the current vendor
  classes (adapter/atom/boot sizes feed the reflection census);
  upstream's changed adapter.cljc/atom.cljc (+1.9 KB / +1.3 KB) and
  the 10 new host files re-price the census — acceptance owed again
  against the new set.
- V1 dies on five branches and V2 on c2 if any full-copy re-vendor
  runs before step 0 — this is the single irreversible item in the
  whole operation, and it is silent (both copies still compile).

**If executed after the lanes land (the §5 order):** every
re-verification in §4 is owed exactly once; nothing is paid twice.
The cost of waiting is upstream drift only, measured: cohost main
moved 10 files + 10 new in the two days Nov 11→13; the Eve working
line leads the campaign copies by 100 differ + 276 missing and
grows with each landing there (two Mac-campaign rounds landed on
it in the single evening of Nov 13).
Each week of delay adds differ-list entries, not new *kinds* of
risk — except one: the longer V1/V2 sit local-only, the more
branches bake behavior on top of them (E2's P1 already leans on
the refusal shape).

**Silent-loss register** (the overlay-death patterns the driver
exists to prevent): hosts.edn whole-file carry (the t25 revert of
t28's roots — the standing example); boot.cljc eduction (V1);
c2 atom.cljc (V2); pin file written in a different bank than the
content (pin says old, tree is new — undetectable without census);
overlay skew between branches (non-c1 branches' 3-adapter overlay
silently "upgraded" by copying c1's hosts.edn without its adapter
files — the ladder preflight catches this one loud, by design);
the c10 `fix/` overlay caught in a vendor-path sweep (it is not
under `vendor/` — the manifest's path roots are the guard).

---

## 7. What this spec does not decide

- The Eve pin cadence: the source branch is decided (atom.broker
  `release/eve-0.9.3.2`, per the CORRECTION — the original
  release-vs-main question dissolved with the wrong premise), but
  whether manifests pin every landing or freeze at named points
  is a coordinator choice; the manifest names the pin SHA either
  way.
- Whether the vendored Eve copy carries the working line's 223
  dev-side files or mirrors the export filter (§1.2, §3): a
  manifest field, priced both ways by the census above, not
  decided here.
- A VS-side in-repo Eve pin (§1.3): does not exist; creating one is
  new work for the VS line, not a re-vendor.
- The post-VS-public world (§CORRECTION): once VS is public, much
  of this vendoring machinery falls away; re-spec then, don't
  generalize this contract past that line.

NEXT (on the coordinator's word): upstream V1 (and V2 on C2's
confirmation) into cohost.cljc; build the revendor driver to this
contract with its toy-tree miniature; freeze manifests at the
post-landing pins.
