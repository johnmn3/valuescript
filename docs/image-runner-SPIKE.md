# Spike: a stable runner and a frozen image — research, scope, measure (brief for a dispatched agent)

*Written 2026-12-05 (ET) at the operator's request. A research / scope / spike unit: it measures and recommends. It
does not land anything, change the shipped pair or retire a step of `docs/procedure.md`. Its output is a report and a
plan the operator decides on.*

## 0. The question, in the operator's words (2026-12-05, verbatim)

> "why can't our local dev process be like that? We get a program.vs, that is a fast loading version of VS, which runs
> in some wasi.c, worker.c, do.c, or whatever harnesses we need to simulate the deployed case locally. And then
> updating VS is as fast as updating program.vs."
>
> "we could make some fast loading vs version, .vsb, or .mvs, or some format stores VS raw records, post-compile,
> directly on disk, as an image, so we don't have to recompile them. But updating that image is super fast. The
> cutting a release is freezing that image, rather than rebuilding it."
>
> "I feel like our native path is creating an unnecessarily long rebuild pipeline, where our wasm runtime engine
> shouldn't need to be updated on every release. It should work like turbo fan and all those, and do that, we'll
> letting us still update release to release. And we should only need to update the endive-based runner when we update
> that runner in code."

The model is Cloudflare's: the platform's engine (V8: Liftoff, then TurboFan) is stable; the app ships a wasm module
and the engine compiles it. The goal is the same split here:
- a **runner**, rebuilt only when its own code changes;
- an **image** of VS's compiled records, updated in seconds, and frozen to cut a release.

## 1. What exists (read these first; cite, don't re-derive)

- **Records.** `records/` (370 MB): one compiled wasm record per form, held by the provenance rule
  (`docs/procedure.md` §1.3).
- **The fast loop.** `docs/procedure.md` §1: an edited form is sent into the running dev image (`t-edit` 0.556 s,
  `toolchain/prices.tsv`), and `vs build` writes its record (`harvest-form` 22.3 s).
- **Loading records at run time.** `docs/dynamic-link-abi.md`: `vs.load.module` instantiates a record against the
  running image's memory and table and binds its imports by name.
  - §8's measurements: cross-instance call 1.27 ns vs direct 0.75 ns (Cranelift), 1.34 vs 0.32 ns (V8).
  - A 200-function module compiles in 11.5 ms and instantiates in 18 µs.
  - T-edit is 121–175 ms end to end; the image's own start is about 650 ms.
  - §10 names its open gaps.
- **The release pipeline today.**
  - `docs/procedure.md` §3, prices in `toolchain/prices.tsv`: `link` 1,500 s, `land` 435 s, `t-ship` 968 s,
    `landing-records` 972 s, `landing-kernel` 2,208 s.
  - The kernel census adds about 33–35 min more for a `program_runtime.vs` change. It has no prices row yet
    (`docs/chicory-selfhost/BUILD-CUTOVER.md:162`, `C7-STATUS.md:552`).
- **The native path.**
  - `src/engine/aot/vs-aot.c`: the header comment is the design. It translates a whole linked module to C (ModC over
    the pinned Endive jar) and compiles it with cc, caching each object file by content.
  - `src/engine/aot/vs-load.c` is the native loader. `bin/vs` runs the front `src/vs/main/front.wasm` on it;
    `VS_ENGINE=wasmtime` runs it under the pinned wasmtime 45.0.1 instead (`toolchain/pins.tsv`).
  - Prices: `native-builder-build` 204 s cold, `-named-cold` 254 s, `-named-records` 81.3 s, `-named-kernel` 25.1 s,
    `native-boot` 0.384 s, `native-module-small` 0.351 s.
  - The rest of the design: `docs/chicory-selfhost/{SCOPE,SPEC,STATUS,BUILD-CUTOVER,PROVIDER-SPEC,MODULES-SCOPE}.md`.
- **The Cloudflare build.** `scripts/build-cf-worker` → `program.wasm` plus `src/hosts/cloudflare/{wasi,worker,do}.mjs`.
  Workers compile no wasm at run time, so the bundle imports the module. The local simulation is real V8 under
  workerd (`test/hosts/workerd/`).

## 2. The questions to answer (each with a measured or cited answer)

1. **Where does release time go?** Break `t-ship` and `landing-kernel` (plus the census) into their legs on a quiet box.
   Say which legs exist only because a release produces one monolithic module, and which would remain under an image.
2. **Can the runner start from records instead of a linked module?** Time how long the C loader takes to start VS from
   the whole record set loaded as separate modules (thousands of `vs.load.module` calls, or one batched load), against
   `native-boot` / the linked pair's start. Measure both under Cranelift (wasmtime C API) and V8 (Node loader).
3. **Native code per record.**
   - Cost: a record compiled to native once, cached by its SHA (the vs-aot cache law, applied per record instead of
     per linked module), against the per-module build.
   - The cost of a release that changed 4 forms.
   - Size of the cache for the full record set.
   - Which engine: wasmtime's own compiled-code cache (`.cwasm` / `wasmtime compile`) vs vs-aot per record vs V8's
     code cache.
4. **Run-time cost of not linking.** On hot benchmarks (`docs/PERF-SCOREBOARD.md` rows, a broker request replay, a
   compile of `core.vs`), compare the image-of-records against the linked pair. Calls between records go through
   imports; inlining that the link does today and an image would not.
5. **The image file.** Specify a format (working name `.vsi`):
   - the record modules (or their SHAs plus a content store), the table layout, the names published, and the
     initialized memory segments;
   - whether a snapshot of a running image's memory can be frozen and restored. Account for the tally's counts,
     epochs, thread-local `ThreadUnsafe…` globals and host handles, per `docs/memory-model.md` and CLAUDE.md
     "Host capabilities": a snapshot is a named import group of the second kind, done by the embedder.
6. **What releasing becomes.** A release = freezing the dev image. What checks does a frozen image need to replace the
   by-form build's checks: the provenance rule, the artifact freshness check, the gate battery's contracts
   (WASI-only imports, the ABI, the import layers)?
7. **Cloudflare and the browser.** These accept wasm only, so what is the fastest path from an image to one module for
   a deploy: a link from the frozen image's records, with no re-harvest? Measure it. Can the browser host load an image
   of records the way the C loader does (V8 instantiates modules cheaply, §8)?
8. **When must the runner change?**
   - List what in the runner is coupled to VS releases today: the kernel ABI, the `u.d0`–`u.d8` call-direct
     convention, the import layers, the names file.
   - What a versioned runner ↔ image contract would hold so that an image release never rebuilds the runner.
   - Where the Endive-based build (ModC, `vs-aot --jar`) sits in that split.

## 3. Spikes (measure; nothing lands)

- **S1. Profile a release.** Re-time the release legs on a quiet box. Add the missing `kernel-census` row to
  `toolchain/prices.tsv` with its receipt, unless the kernel-memory landing (in flight 2026-12-05) has added it; check
  first.
- **S2. Boot from records.** A loader run that instantiates the full record set into one image and runs a smoke
  program (`vs -e '(+ 1 2)'`, `vs test` of one small file). Report:
  - wall time to first answer, under wasmtime C API and Node;
  - memory;
  - what failed to resolve.
- **S3. Native per record.** Compile N records to native objects keyed by SHA. Report:
  - cold cost for the full set;
  - incremental cost for 4 changed records;
  - cache size;
  - load time from the cache.

  Compare with wasmtime's precompiled-module cache on the same records.
- **S4. Run-time cost.** S2's image against the linked pair on 3–5 hot benchmarks, best of 3, quiet box.
- **S5. Image format.** A prototype writer and reader for `.vsi`. Write the dev image after one fast-loop edit, read
  it into a fresh runner, show the edit's effect. Report the image's bytes and load time.
- **S6. Freeze to deploy.** From S5's image, produce the single module a Cloudflare deploy needs. Time it against
  `t-ship`, and run it under workerd's driver (`test/hosts/workerd/`).

## 4. Deliverables

1. `docs/image-runner-REPORT.md`:
   - each question of §2 answered, with measurement, command and log path;
   - a table of today's release legs against the proposed ones;
   - the image format draft;
   - the runner ↔ image contract;
   - risks;
   - a recommendation: go or no-go, and if go, the units in dependency order, each with a done bar that is a check
     and an expected time saving measured in S1–S6.
2. Spike code on a branch, not landed: `claude/amazing-dijkstra-uj6ahi`, under paths that pass
   `scripts/check-tree-hygiene`. Binaries go to an artifacts branch (`r8-artifacts/*` style), named by commit and path
   in the report. No build outputs in the source tree.
3. Every claim tagged VERIFIED (run here, result line quoted) or NOT VERIFIED; estimates only with their basis
   (atom.broker CLAUDE.md rule 19).

## 5. Rules

- Read valuescript `CLAUDE.md`, `docs/architecture.md`, `docs/procedure.md` and `docs/memory-model.md` before
  touching the kernel or the loader.
- **Nothing is landed:**
  - no `byform-link` / `byform-land`;
  - no change to the shipped pair or the committed seeds;
  - no retired step or weakened check;
  - no change to `docs/procedure.md` (the report proposes; the operator decides).
- **Heavy jobs share one box** with other lanes. Every run is serialized under
  `flock /tmp/claude-0/s/229833450552/scratchpad/heavy.lock <cmd>` (the path of the session that wrote this; a fresh
  session uses its own scratchpad and says which). Run them backgrounded with a log, judged by their own result lines.
  - Never sleep-poll.
  - Stop a step at 2× its prices row, then find out why it was slow; don't raise the limit.
- Measurements are on a quiet box: name the load average at the start of each one.
- No new JavaScript beyond host wrappers; solution code is `.vs`; the runner is C (the existing `src/engine/aot/`)
  or the existing Node loader. No Rust host.
- Push only to `claude/amazing-dijkstra-uj6ahi`, never force, never main, no PRs. Commit trailer per the session.
- `scripts/check-tier1` GREEN before each push.
- Times in US Eastern (ET).
- Don't mint a new lane or prompt number. This brief is the unit; a blocker is reported with its exact failing command.
