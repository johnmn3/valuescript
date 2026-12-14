# Agent C: release plan §12, held until main moves (2026-12-13 11:55 PM ET)

Not yet committed: the pre-commit tier 1 needs an engine of the collation's engine sources, which exists only once the landing's packs are pinned. Applies with `git apply` on top of main once main contains ts/release-collate. Prose only (docs/release-model-PLAN.md).

```diff
diff --git a/docs/release-model-PLAN.md b/docs/release-model-PLAN.md
index fbafcb435ac..dac119b1312 100644
--- a/docs/release-model-PLAN.md
+++ b/docs/release-model-PLAN.md
@@ -1,6 +1,6 @@
 # Release model PLAN: a frozen records base + delta chains replaces the source-key engine pins
 
-*Status: PLAN; §11 (caps) added 14:05–14:30 ET; §9 decisions answered by John 14:11 ET, phase 2 authorized. Phase 1 written 2026-12-06 14:00–14:25 ET by eve-release on `claude/amazing-dijkstra-uj6ahi`
+*Status: PLAN; §12 (the runtime atom's record set: the release model's direction) added 2026-12-13 11:20 PM ET; §11 (caps) added 14:05–14:30 ET; §9 decisions answered by John 14:11 ET, phase 2 authorized. Phase 1 written 2026-12-06 14:00–14:25 ET by eve-release on `claude/amazing-dijkstra-uj6ahi`
 (worktree `/workspace/image-runner-spike/vs-rel`, cut at `d43c2b0ecd`). Phase 2 (the
 non-protected parts, with tests, §10) is authorized; the protected parts (§8) land as one kernel landing after phase 2 is green (§9 D3).*
 
@@ -9,6 +9,16 @@ that, I can test on my mac here. Remember, very minor updates are delta jars. La
 build system should hydrate both and agents pulling deps and moving up to new dot releases should be able to
 transparently move up to new jars easily."
 
+**DIRECTION, 2026-12-13 (§12): a release is records in the runtime atom's record set.** John, 2026-12-13 ~11:00 PM
+ET: "We should be able to compile all of VS in VS's repl, as a library of itself, making it super fast to release. It's
+just a few ms and the image is updated." · "In VSv1, we stored all records in the 'heap atom of the runtime' … That was
+super fast. And super fast to start. And super fast to update. And the runtime was stateless." · ~11:15 PM ET: "migrate
+the current plan - keep the current requirements, but move things towards fast releases, based on records in the
+runtime atom's record set, that is always there on bootup." Every requirement below stands (§9's decisions, §11's caps,
+explicit upgrades, the Mac built without a Mac). What changes is the unit of release: §12 replaces the whole-tree engine
+pack (P1/P2), the seed re-mint per release (P5) and the landing per records change (P4) with records put by content into
+the store and swapped into the runtime atom's record set, which every boot finds already there.
+
 ## 1. The current system, re-derived from source (VERIFIED by reading the files at `d43c2b0ecd`, 14:02 ET)
 
 There is no single "version". Six independent mechanisms pin six things:
@@ -213,6 +223,9 @@ index `releases.edn` there maps every version to its manifest sha (append-only),
 8. The protected kernel landing (§9 D3): boot.vs `ses_wrec`, the pair, the front and eval-entry seeds — after 1–7 are green.
 Heavy steps (base layout, native packs) run under `image-runner-spike/heavy.lock`, logs in `image-runner-spike/logs/`.
 
+**2026-12-13:** what remains of this order (steps 5–8) is carried by §12's steps R1–R8, in their order; §12.7 maps
+each old step to the R step that carries it. Nothing in 1–4 is undone.
+
 ## 11. Capabilities: the cap system inside the release model
 
 John, 2026-12-06 2:08 PM ET: "Ensure the cap system (caps.edn, etc) is fully integrated into the new build/release
@@ -343,3 +356,130 @@ this plan.
 
 **Protected files:** the caps design touches **none** beyond §8's list (caps files live in `release/caps/`, the proof
 in `src/vs/toolchain/`, the gates in `scripts/` and `toolchain/`). `docs/maintenance.md` (tier list) is not protected.
+
+## 12. The runtime atom's record set: a release is a swap (direction, 2026-12-13)
+
+The ruling is quoted at the top of this file. This section keeps every requirement above and changes the unit of
+release. Everything here is measured or cited; what is not yet measured says so.
+
+### 12.1 What VSv1 did (read in atom.broker at `2f3a123c99a`, 2026-12-13)
+
+- **The runtime store.** `broker.atom/vs-runtime` (atom.broker `atom-broker/build-deploy/docs/phase-4-compile-cache-atom.md`
+  P4.1) held `modules: HAMT CID → {…}`, `releases: HAMT semver → {manifest_cid …}`, `channels: HAMT name → semver`.
+  An insert was idempotent ("same bytes → same cid → no-op", P4.2); a release was a manifest row plus a channel pointer
+  moved by an aegis CAS (P4.3); clients cached modules by CID (`docs/packaging-deploy-strategy.md` §III.4).
+- **The process's runtime atom held the program.** `:ns` held every def and `:fn-source` the function code by CID; a
+  worker hydrated from it once, at creation, and wrote nothing back (this repo's `docs/scaling-solutions-design.md`,
+  citing `1b37d45e:src/vs/runtime.js`). The warm-start root keeps its name today: `runtime-atom` (`docs/semantics.md`,
+  the knobs, beside `cachePath`).
+- So: compiled code addressed by its content, a release as a few inserts and one pointer move, and a runtime with no
+  state of its own beyond its atom.
+
+### 12.2 What this tree already has of it
+
+- **Records** — one per definition, each naming its module by sha256 (`records/**/record`, the `module … sha256:` line):
+  VSv1's `modules`.
+- **The manifest and the store** — `release/RELEASE.edn` (at `5a06529ae95`: base 0.9.5, head 0.9.5.65, 66 cap
+  verdicts, one per jar) and the records-image store by sha (§9 D5): VSv1's `releases` and `channels`.
+- **Native code by content** — the vs-aot key law (§1): toolchain id + module sha256.
+- **The measured per-change release** (`docs/image-runner-REPORT.md` §9/§11, VERIFIED there): produce the changed
+  records, write a delta, compile only those, boot warm — 2.0–3.3 s for 1 definition, 2.8–2.9 s for 4, against
+  landing-records' 637 s.
+
+### 12.3 What makes a release slow today (measured 2026-12-12/13)
+
+- **The engine pack carries the language.** P1's tarball holds the engine and the front, kernel and core/lib native
+  objects, keyed by nearly the whole tree (P2, `check-pin.sh` `src_key`). A commit that changed only the three seed
+  files moved the key from `6e56ec37c5c08544` to `cfadd924e871e41d` (`addd5ec0220` → `553096dc791`). So any front or
+  core edit forces both packs: linux-x86_64 4,436 s and darwin-aarch64 about 1 h 46 min on 2026-12-12, both with empty
+  object caches. With a warm cache, the Mac's last module was 52 C files in 40.7 s.
+- **The seed is pack content** (P5), so it must be re-minted before the packs. At `5a06529ae95` it was stale on six
+  front sources (`compose.vs`, `host.vs`, `session.vs`, `records.vs`, `run.vs`, `main.vs`), and packs built from that
+  commit carried a key the hook refuses.
+- **Every records change is a landing** (P4): landing-records 637 s, landing-kernel 2,472 s (`toolchain/prices.tsv`),
+  and landings batch (`5a06529ae95` is 165 commits over main `3298335813a`).
+- **Nothing measures a release's wall clock**, so every step added to the release path cost nothing to add.
+
+### 12.4 The target
+
+1. **The record set is the runtime atom's state.** The runtime atom (the `runtime-atom` root) holds the image as one
+   map: definition name → its record (its module sha256, the arity and publication columns today's
+   `image.manifest` rows carry, its library for §11), and per host the native object key of each module. Beyond that
+   atom, the runtime holds no state: what it runs is what the atom holds.
+2. **Always there at boot.** The record set persists in the slab under the cache path (VSv1's `cachePath`; the
+   file-backed tier, `vs-eve-host --cache-path`, already refaults pages in place, `docs/semantics.md`). Boot maps it
+   and derefs the root. It does not extract a jar (5.1 s cold, REPORT), dlopen the whole set (1.0–1.2 s, REPORT §3),
+   or build anything. The first boot after an install or upgrade writes the set once from base + chain (§3); every
+   boot after that is a warm start. The runtime atom stays local and never network-backed
+   (`docs/contention-domains.md` §6): a release comes in as verified blobs, by deref, never as a shared remote atom.
+3. **A release is content in, then one swap.**
+   - Publish: put each changed record and its per-host native objects into the store by sha (idempotent, as VSv1's
+     P4.2), and append one `:chain` row (§2).
+   - Apply (`vs upgrade`, still explicit, §9 D1): fetch the missing blobs by sha and verify them. Run §11's cap proof
+     over the record set as it will be after the swap. Then make ONE swap of the runtime atom, from the old set to
+     the new.
+   - Keep the old root: a rollback is a swap back.
+   - No pair landing, no link, no pack.
+4. **Native code per record, per host.** The store holds each record's native objects per host, keyed by the vs-aot
+   key law, so a Mac fetches a release's objects and compiles nothing. A miss compiles locally, only for the changed
+   records, with the pinned clang.wasm for the CPU (83 ms a record, arm64 Mach-O, §6).
+5. **The engine pack is the launcher.** It carries the C launcher, loader and module compiler and nothing else. Its key
+   is the engine key `check-pin.sh` already computes (`engine_key`, `ENGINE_PREBUILT_ENGINE_KEY`), so it rebuilds when
+   `src/engine/` changes and never for a `.vs` edit. The front, the kernel and core objects and the seeds leave the
+   pack. They are records of the set (the front's own forms included), so a front edit ships as a delta, not a repack.
+6. **The first `vs -e` stays at 50 ms or less.** The evaluator snapshot (`vs.c` THE PREPARE) is keyed by the record
+   set's head (the chain head's sha), so by the definitions it holds, never by command text. After a swap it is
+   re-sealed once from the runtime atom, by `vs upgrade`, never by a launch.
+7. **A kernel change is still a runner release** (landing-kernel 2,472 s, REPORT §9). The kernel is not a record. Such
+   a release is rare, is the only one that rebuilds the pair, and ships with the launcher pack.
+
+### 12.5 The release-time gate (new; a plain check)
+
+- **The path:** a one-definition change goes edit → `vs release delta` → publish → `vs upgrade` on a fresh runtime →
+  the new body answers.
+- **The bound: 10 s** on this box for the whole path. Over the bound is red, like any red check.
+  - Basis: 2.0–3.3 s measured for the cut-to-answer leg (REPORT §9).
+  - The publish and fetch legs are not yet measured; the gate's first run measures them.
+  - The bound may be tightened, never loosened.
+- **And:** the first `vs -e` after `vs upgrade` answers in 50 ms or less (CLAUDE.md's fresh-install bar, applied to an
+  upgrade).
+
+### 12.6 Requirements kept, unchanged
+
+- **§9's decisions, D1–D5:**
+  - D1: upgrades stay explicit.
+  - D2: a refreeze bumps `a.b.(c+1)`.
+  - D3: the protected set lands as one kernel landing; boot.vs `ses_wrec` is still needed for session-produced deltas.
+  - D4 stands.
+  - D5: the blob store interface is the store this section puts records and native objects into.
+- **All of §11, and its gates apply at the swap:** the cut-time and upgrade-time cap proof, the `:cap-changes` rows,
+  and the loader refusal (G9). A record set whose proof fails is never swapped in.
+- **The Mac is built without a Mac** (§6, `toolchain/engine-prebuilt/PIN.md`), now per record: a cross-compile with
+  clang.wasm aarch64. Lesson of 2026-12-12: the cross vs-aot must be given `CC` explicitly. Given none, it falls back
+  to the host cc without a word.
+- **The standing rules:** users never rebuild sources after an upgrade; compiled code is keyed by definition; no bash
+  or Python is added (the new verbs are `.vs`, the loader change C).
+
+### 12.7 Steps, in dependency order
+
+Each step has its test and its measured delta. Old §10 steps 5–8 map onto these as shown.
+
+- **R1 — measure where the record boot stands** at the landing head. Check whether the image takes its own records
+  (REPORT §11's condition: 3,128 of 3,212 refused at load on 2026-12-06), and report boot-to-first-answer from
+  records per host. No build. This is the precondition old step 7 assumed.
+- **R2 — the record set in the runtime atom** (carries old step 7, the loader). Hydrate writes the set into the runtime
+  atom of a file-backed slab under the cache path, and boot warm-starts from it. Test: boot to first answer with the
+  full set. Expected: from 1.0–1.2 s (loading the set) down toward the warm-start cost, which R2 measures.
+- **R3 — `vs upgrade` is one swap**, with the cap proof before it and rollback by swapping back. Test: 0.9.x.d → d+1
+  on a `file://` store; a cap-refused delta leaves the root unmoved (§11's negative fixtures, run at the swap).
+- **R4 — per-record native objects in the store, per host** (carries old step 6). Test: a Mac upgrade of a
+  one-definition delta fetches its objects and compiles nothing; the cross-built objects check as Mach-O arm64.
+- **R5 — the engine pack narrows to the launcher** (carries old step 5). The `pin.h` / `check-pin.sh` pack key becomes
+  the engine key; the front, the seeds and the core objects leave the pack. This changes the text of CLAUDE.md's "Main
+  moves only with its packs and a current front seed", which is John's rule, so R5 lands with his yes. The rule's
+  purpose (no user ever rebuilds) is kept, and R6 checks it.
+- **R6 — the release-time gate** (§12.5) runs at every release; tier 2's `scripts/gate-battery` gains it.
+- **R7 — retire the landing for records-only releases**, REPORT §11's own recommendation once R1's condition holds. A
+  records change ships as a delta; linkstream, link and land remain only for kernel releases.
+- **R8 — the protected kernel landing** (old step 8, §9 D3): `ses_wrec` and the pair. After it, the pair is derived
+  from the base (§8), and a refreeze is the landing's output.
```
