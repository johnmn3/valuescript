# Image & runner — the spike report

*Branch `claude/amazing-dijkstra-uj6ahi` @ 4349d6220f0b13a2856a69415e42c2ea74ee1b19 (begun at a9e516f2f8e). Brief:
`docs/image-runner-SPIKE.md`. Method: every heavy job serialized under
`flock ~/workspace/image-runner-spike/heavy.lock` (this session's scratchpad lock; the brief's named
path was the writing session's), backgrounded with a log under `~/workspace/image-runner-spike/logs/`,
judged by its own result lines. Every measurement names the load average at its start. Every claim is
tagged VERIFIED (run here, result line quoted) or NOT VERIFIED; estimates carry their basis. Times ET.*

*Status: COMPLETE, updated 2026-12-06 15:50 ET — cloud-fill design (§7c); 15:15 ET — static whole-program merge of core's records (§2n): with every call direct, a record-built char-count runs at the linked speed (78–82 vs 83–142 ns/call); with only record-to-record calls direct it stays at 5.5 µs/call, the var-routed `u.d<N>` calls into the image are the cost; 13:55 ET — AArch64 clang.wasm compiles the 60 records to Mach-O arm64 at 83 ms/record (§2l-aa64); 13:50 ET — **blocker 4 SOLVED in scratch: a fresh boot calls the new bodies `1` and `[1 true true false]` (§2m)**, §2k corrected; 13:06 ET — JIT bake-off and cross-compile leg (§2l); 11:50 ET — quiet-box matrix, browser, wasmer/wazero, M2 (§2j); 11:40 ET — native u1 build + its bind-before-_start finding (§2e), lazy boot index/walk/Node numbers (§2f), workerd M0 + M1 (§7), JVM and wasmtime first answers (§2g, §2h), native u1 boot with a correction of my 11:18 entry (§2e); 10:50 ET — unit-1 prototype, boot breakdown and the endive name finding in §2a–§2c; earlier the same day (10:40 ET): this pass measured S4 (§4), the REPL / `-e` baseline and the record boot on three of six backends (§5 "Six backends"), and re-ran the delta per-change release on a quiet box (§9). Earlier: COMPLETE 2026-12-05 23:38 ET (final pass: §3, §9, §10, §11 and the answers index below written from the legs' banked numbers; nothing new measured in the final pass). The 16:24 ET heavy hold is over; the lane was re-seated on a
rebuilt box 2026-12-05 22:16 ET (operator, 22:15 ET: "Rebuild the spike clone on your computer once load is under
16"): logs cited for legs before that time were written on the prior seat's box and are not on this one (their
result lines are quoted here as that seat banked them); legs from 22:16 ET on cite logs under this box's
`~/workspace/image-runner-spike/logs/`. Leg 1 (vs-boot) landed 22:27 ET (§2); leg 2 (the image jar) 22:47 ET (§5, §8); leg 3 (S6: deploy module + workerd) 22:56 ET (§7); leg 4 (S4) 23:00 ET — harness absent, stopped with provenance (§4); the records link run 23:20–23:34 ET under the operator's 22:58 ET scratch-only permission (§7).*

*Operator change, 2026-12-05 21:55 + 21:56 ET (John): the image is a **jar**, not a `.vsi` — "instead of it being in a
.vsi, lets just put it in a jar. Jars are our packaging format anyway. The c launcher will still launch into the
records in that jar, that the plan used to use the vsi for." and "the thing about our jar packaging format, we ride
along the metadata file in there. And we allow you to launch applications from `vs` or `java -jar`. The java path
launches it through endive from the jvm." Wherever this report or the brief says `.vsi`, read: an image jar carrying
the existing jar metadata file plus the records and the launcher's manifest, launchable by `vs` / the C launcher and
by `java -jar` through Endive. §5 (layout + measurements) and §8 (the two-launcher contract) carry it since leg 2.*

## Answers at a glance (each with its measurement, command and log; detail in the numbered sections)

| Q | answer | measurement · command · log | tag |
| --- | --- | --- | --- |
| 1 release time (§1, §9) | the monolithic legs are link 351 s + land 282 s (t-ship 633 s; landing-records 637 s; landing-kernel 2,472 s, prices.tsv at 5143e6f5847); on this box byform-link from records ran **596 s**, vs-build end to end **843 s** | `vs-aot --host … work/vs-build.wasm build work/linktree --link work/link` · logs/lr-link2.log, work/link/link/byform-link.log | prices: VERIFIED by reading; walls: VERIFIED (load1 5.44 at start) |
| 2 boot from records (§2, §5 six backends) | mechanics cheap: warm boot + core's 3,212 record modules **0.94–1.06 s to first answer native** (tree, extracted jar, extracted jar + delta overlay; RSS 127 MB), **0.61–0.72 s to bound on Node** (jar read in place or tree; RSS 163–189 MB), **7.0–8.7 s on JVM endive** (RSS 1.8–2.5 GB) — against `vs -e '(+ 1 2)'` 33–65 ms and REPL-to-answer 327–622 ms today; the refusal census matches across all three (3,128 modules refuse; endive also refuses to parse 9 — endive's name check, §2c); **unit-1 prototype (§2a): with the two exports added post-link, Node binds all 3,212 with 0 refusals (24,867 leaves interned) in 670–744 ms; native not run (image compile stopped twice at the RAM guard)** **Node first answer VERIFIED: 826–971 ms to `R … 3` from records (§2d); a bind-table cache cuts the plan step from 81–108 to 4 ms; there is no compiled-module cache on Node 24; new core bodies are still not answered even within one session (blocker 4, §2d)**; semantics **blocked**: 3,128/3,212 refuse at load (image exports no `ThreadUnsafeLoadScratch` / `vs.load.intern`) | `vs-boot --so … --manifest core.manifest … session exec lazy session.vs` · logs/l1-boot-core-r{1,2,3}.log, l1-measure-*.log, nb-*.log, node-*.log, ej-*.log, base-*.log | timings VERIFIED; boot *into* records NOT VERIFIED (blocked); wasmtime-C-API, browser and other-runner backends and the full 19,040 manifest NOT RUN (reasons §5) |
| 3 native per record (§3) | 3,040 records cold in 51.6 s on 4 jobs (cc ~66 ms a record), 3,017 `.so` = 54,663,976 B; warm load 1.1–1.2 s; full set ≈ 5.4 min / ≈ 345 MB by that basis | `vs-boot --jobs 4 --measure --manifest core.manifest` · logs/l1-measure-cold.log, l1-measure-warm{1,2,3}.log | core set and the 4-definition compile (439–611 ms, §9) VERIFIED; full-set figures NOT VERIFIED (estimates, basis given); `.cwasm` / V8 code-cache comparison NOT RUN |
| 4 run-time cost (§4) | harness restored into scratch (`git show ebbdac9e7:bench/perfc/fuse_rows.vs`): linked arm 0.57–434 ns/el; the record-loaded *session* arm runs rows that call a session-defined fn 10³–10⁴× slower (5.5–12.1 µs/el, 6.7 allocs/el) and inline-only rows at 1.6–51 ns/el — but that arm is dev-session exec-mode code over a core that refuses its records, so it is **not** the image's steady-state cost | `bin/vs run` and `vs-boot … session exec lazy` over `work/s4/` · logs/s4-linked-r{1,2,3}.log, s4-session-r{1,2,3}.log | rows VERIFIED; the image-vs-linked steady-state ratio NOT VERIFIED (needs unit 1) |
| 5 image file (§5) | an image **jar** (STORE, sorted, `META-INF/vs/caps.edn` + `:image` key); core jar 28,996,420 B write 26.3–26.8 s, read 0.80–0.85 s, append-update 0.47–0.51 s (ZIP64 full-set jar 5.2–6.8 s, +11.8 MB central directory each, `unzip -tq` clean; a delta jar beside the untouched frozen base: 974 B / 4,069 B for 1 / 4 records, written in 3–7 ms, resolved delta-wins in 1–2 ms, wrong-base refused); full-set jar 110,905 entries (ZIP64) 85,466,845 B, pack **77.3 s**, extract **5.1 s**, byte-identical; snapshot of live memory: no (embedder act) | `ij.sh write/read/append/pack-tree/extract-tree` (docs/image-runner/image_jar.vs) · logs/l2-*.log, lr-pack-tree.log, lr-extract-tree.log | VERIFIED; C in-jar reader NOT BUILT; java -jar refuses at THE GRANT (VERIFIED) |
| 6 what releasing becomes (§6, §9) | a release is a **per-change update to the image**: produce the changed records (session), append them to the jar, native-compile only those, warm boot — measured as one run: **2.5–3.3 s for 1 definition, 3.2–3.5 s for 4** (core jar), against today's landing-records 637 s; no whole-tree records check (the edit names its definitions); on the ZIP64 full-set jar the append step alone is 5.2–6.8 s, and a **delta jar beside the frozen base** replaces it: write 0.1 s + overlay 0.1–0.3 s, full-set per-change run **2.0–3.3 s for 1 definition, 2.8–2.9 s for 4 on a quiet box** (load1 3.2–3.3; the earlier loaded-box runs read 3.4–9.7 s) | `work/pc/pc-release.sh`, `work/z64/z64-append.sh` · logs/pc-n{1,4}-r{1,2,3}.log, z64-append-n{1,4}-r{1,2,3}.log, z64-verify-n{1,4}.log, dl-*.log, pcdl-n{1,4}-r{1,2,3}.log, pcdl-quiet-n{1,4}-q{1,2}.log; table §6, §9 | VERIFIED (one run, 3× each); the released boot still answers from the linked core (old bodies) until unit 1 |
| 7 Cloudflare / browser (§7) | fastest deploy: link the program over the frozen core artifact, **5.0 s warm / 102.4 s cold**, HOST-TEST 16/16, workerd first answer 264–288 ms; a link from the image's records works (`byform VALID … 5523634846c42afb`) but costs 596 s; browser record loading NOT RUN (no page harness on the box; §5 six backends) | `scripts/build-cf-worker`, `test/hosts/worker_test.py`, `work/wd-e2e.sh`, the records link above · logs/l3-*.log, lr-link2.log | VERIFIED; browser arm NOT VERIFIED |
| 8 when the runner changes (§8) | kernel ABI/ports, `u.d0`–`u.d8`, leg set/signatures, symtab + record formats, base module, engine pins; contract fields `runner-abi`, records digest, base sha; Endive/ModC is a runner-build input | read in the tree (cited per item in §8) | VERIFIED by reading; the contract's refusal is a draft, NOT BUILT |

## 0. What the docs already establish (cited, not re-derived)

- The dynamic-link ABI exists and is measured (`docs/dynamic-link-abi.md` §8, 2026-10-30, Cranelift via
  the C embedder): a cross-instance call costs 1.27 ns against a direct call's 0.75 ns; on V8,
  1.34 ns against 0.32 ns. A 200-function module compiles in 11.5 ms and instantiates in 18 µs. The
  image's own start is ~650 ms; T-edit is 121–175 ms end to end, of which the load is 3.0–3.5 ms for
  two modules. The loader is per load, never on the call path (ABI §8's last word on it).
- A record load is already the dev flow: THE SESSION in the `:redef` dev image loads each edited
  form's record through the ABI and publishes it through its Var (`docs/procedure.md` §1); the dev
  image ships beside the pair at every landing (`valuescript-dev.wasm`, `.symtab`, `.key`).
- The native side already has the boot-from-records runner: `vs-boot` (BUILD-CUTOVER §5 C2) starts a
  native session from an image plus a manifest of record modules, each compiled to native code once
  and cached by vs-aot's cache law; its phases print `M build` / `M dlopen` / `M bind` rows, and
  `--measure` tallies every import's resolution class without running guest code.
- The native compile of a *new* record is the slow path (cc 44–205 ms, BUILD-CUTOVER C4) and the
  interpreter tier is its answer (a new record runs in 0.34–7.32 ms, median 0.87 ms, before its first
  execution, against wasmtime's 0.55–5.24 ms to compile it). Cranelift compiles a record in 1.0–1.6 ms.
- vs-aot's cache law (its header): a module's native artifacts live under a key =
  sha256(toolchain id, module sha256, names sha256 when named); for named builds every emitted file
  is self-contained and its object is cached by the file's own text — a changed module recompiles
  only the files that changed (receipts: named build cold 254 s, after a records-only landing 81.3 s,
  after a kernel landing 25.1 s, `toolchain/prices.tsv`).
- The shipped artifacts import `wasi_snapshot_preview1` only (CLAUDE.md; ABI §9): no embedder serves
  a load to them. The `vs.load` group is a named import group of the second kind (CLAUDE.md "Host
  capabilities"); a snapshot of a running image is likewise an embedder act, not a wasm one.
- ABI §10's named gaps, still open on this tree: the loaded-record registry (an atom of the runtime
  domain) is unbuilt — embedders cache compiled modules instead; per-thread image instances wait on
  the image's 7 active data segments (two of them mutated at run time — a second instance would
  reset two live words); the browser embedder is not built (the Node one is); a zero-arity defn's fn
  record would be run at load by the read-point kind rule (`vs.load.module`'s `kind` argument closes
  it where the group is wired).

## 1. Q1 — Where does release time go? (S1)

The release legs, from `toolchain/prices.tsv` (each row carries its own receipt; cited):

| leg | prices row | what it is |
| --- | --- | --- |
| linkstream | 4 s (a records.py-era receipt) | lay the records out for a link: 7,463 definitions · 8,019 modules · all.rec 2,272,200 B on this tree |
| link | 1,500 s (receipt wall 532.758 s) | the by-form link over the records, template built per link |
| land | 435 s | install the pair + the dev image + sidecars, run the speed gate |
| **t-ship** | **968 s** | link 533 + land 435, re-summed |
| **landing-records** | **972 s** | linkstream + link + land: a records-only release |
| kernel-rebuild | 1,236 s | re-encode the kernel after a port change |
| **landing-kernel** | **2,208 s** | kernel-rebuild + linkstream + link + land: a kernel-change release |
| kernel census | *no row* (BUILD-CUTOVER:162 receipts: 33 and 35 min) | one defn a process over the kernel port's records; S1 adds the row |
| probe-pair | 360 s | linkstream + drophc + dropdel + pairlink over an existing cut — a proof, not a landing |

*Correction, re-read 2026-12-05 22:57 ET at 5143e6f5847 (`toolchain/prices.tsv`, VERIFIED by reading): the rows moved with the
2026-12-05 kernel-memory landing (docs/receipts/2026-12-05-kmem-landing/land.txt) — `link` 351 s, `land` 282 s,
`t-ship` 633 s, `landing-records` 637 s, `kernel-rebuild` 241 s, `landing-kernel` 2,472 s; `linkstream` 4 s and
`probe-pair` 360 s unchanged. The table above is the earlier read; §9's comparison is re-summed on the new rows.*

Re-timed on this branch's tree (VERIFIED; loads named — this box was shared throughout S1, so
these walls are upper readings, and each is re-read against its prices row with that caveat):

- The records tool itself compiles once, content-keyed: wall 577 s at load 3.4–4.9
  (logs/s1-tool-records.log) — a one-time cost per toolchain change, not a per-release leg.
- The records check: wall 442 s at load 3.6–6.0 (logs/s1-records-check.log) — against the
  binary-native seat's ~109 s quiet-box reading of the same check at the main tip on J; the check
  is a real release leg under any model, and its price here is load-inflated.
- linkstream as the .vs tool runs it: wall 315 s at load ~4–6 (logs/s1-linkstream.log) — against
  its 4 s row, a records.py-era receipt; the .vs leg is a different cost shape and the row must
  not be cited against it until a quiet-box re-run (owed).
- The kernel-encode (ke.wasm) compile on the wasmtime leg: wall 182 s (logs/s1-ke-compile2.log) —
  the census's own front door.
- The program_runtime census, first invocation: FAILED at wall 3,259 s — an absolute work dir
  outside the tree starves the census script's plan step (`RUN-TRIP form 376 throw …
  work/census-pr/context (No such file or directory)`, logs/s1-census-program-runtime.log). The
  fixed invocation (work dir in-tree, jobs=2) is the run the prices row will be cut from; its wall
  lands with the run.
- The fixed census run was itself killed by a runtime SIGTERM at ~17:18 ET, with no exit line in
  its log: **1,291 of the plan's 3,175 chunks encoded** (`enc0`–`enc1290` on disk in
  `.work-census/pr`, VERIFIED by count; chunks 1291–1292 were in flight; the boot census never
  started). Its resume semantics, read from `toolchain/kernel-census` itself (VERIFIED by
  reading): the script caches `wat-port.wasm` (its compile is skipped when the file is present)
  and keeps `plan`/`context`/`defns` while `plan.src`'s sha256 matches the port's bytes — it
  still matches (`556d9272…`, VERIFIED) — but the encode loop has **no per-chunk skip**: every
  chunk is re-encoded and the final join consumes the `enc` files. The relaunch is therefore a
  RESTART of the encode phase over a cached plan; the 1,291 partial `enc` files are progress
  evidence, not resumable state, and no `kernel-census` prices row is cut until a run completes
  end to end.

**Which legs exist only because a release produces one monolithic module:** the link itself
(532.758 s receipt), the land (435 s — installing a pair, its dev image and sidecars, and gating
on the pair's speed), the per-link template build inside the link, and linkstream-as-link-input.
Together they are the whole of t-ship (968 s) and the tail of every landing row. **Which legs
remain under an image:** the provenance check of the changed definitions only (the edit names them,
§6 — no whole-tree records check in the per-change path), the harvest that writes changed records (the fast loop's own step, §0), and —
on a kernel change — the census and the kernel re-encode, which price the kernel port's records
themselves, not their packaging; under the split those records belong to the runner (§8), so a
kernel change becomes a runner release and leaves the image path entirely. What an image release
is instead the per-change update — produce the changed records, append them, compile only those, boot warm — measured
end to end at 2.5–3.3 s for 1 definition and 3.2–3.5 s for 4 on the core jar (§9, VERIFIED); what it removes is every
leg in the first list.

Already in hand, VERIFIED on this branch's tree:

- The records check over the committed tree reads **stale 4**, all in
  `vs.kernel.wasm.program-runtime` — `program_runtime.vs` changed after its kernel records were
  written (the 2026-12-05 `rt-kstat-free` fix `docs/memory-model.md` names), so this branch is itself
  a kernel-change release waiting on exactly the legs this section prices: the port's census and
  re-encode before any link may run. `RECORDS-CHECK: definitions 19040 · stale 4 · doubled 0`
  (logs/s1-records-check.log; wall 442 s at load 3.6–6.0 — the check's own price is part of Q1's
  answer and is re-read against the binary-native seat's ~109 s reading at the main tip on J).

## 2. Q2 — Can the runner start from records instead of a linked module? (S2)

*2026-12-06 update: the same core-manifest boot measured on three backends with one census — native vs-boot 0.94–1.06 s to answer (tree, extracted jar, extracted jar + delta), Node 0.61–0.72 s and JVM endive 7.0–8.7 s to bound — against `vs -e` 33–65 ms and REPL 327–622 ms; table and the six-backend contract in §5 "Six backends".*

MEASURED — leg 1 below (2026-12-05 22:27 ET); the V8 (Node loader) arm was not run (NOT VERIFIED).

In hand, VERIFIED: the fast-loop receipt runs green on this tree's dev image
(`FAST-LOOP: 30/30 right · 0 traps/X rows`, logs/s2-baseline.log, load 3.0–5.3): thirty record loads
into the running image, load column 2–52 ms an edit, every answer the new body. Two edits exceeded
the 1 s T-edit bar on total time under that load (1,094 ms and 2,251 ms; their compile rows,
497 ms and 696 ms, are the session's own compile under load, against 110–164 ms in ABI §8's
quiet-box receipts) — the load step was never the excess.

**The native arm, leg 1 (VERIFIED, 2026-12-05 22:20–22:27 ET, this box re-seated; tree f030326ee71 — the shipped
pair, its symtab, `src/engine/aot/` and core.vs's records are unchanged at 4349d6220f0).** Provenance: gcc 14.2.0
(Debian 14.2.0-19), OpenJDK 21.0.13.1, Endive 1.2.0 (vs-aot's pinned jar), a private vs-aot cache
(`VS_AOT_CACHE=~/workspace/image-runner-spike/aot-cache`, empty at the start), the toolchain from `aot/build.c` (wall
15.0 s, logs/l1-toolchain-build.log). Image: the shipped dev image `valuescript-dev.wasm` (20,685,775 B) with
`valuescript-dev.symtab`. Load named at each start; the box was quiet after 22:18 ET (load1 1.0–5.7).

| step | command (abridged) | result line (quoted) | load1 at start | log |
| --- | --- | --- | --- | --- |
| manifest | `vs-boot --write-manifest records src/vs/core.vs` | `vs-boot: manifest: 2830 definitions, 3212 modules from 1 sources` (3,205 fn + 7 form), 109 ms | 7.19 | logs/l1-write-manifest.log |
| the image's native object, cold (unnamed build: no `valuescript-dev.names`) | `vs-aot --build valuescript-dev.wasm`, 4 cc jobs | `emitted the universal C in 11849 ms` · `compiled in 208709 ms, linked in 346 ms` · wall 253.3 s; module.so 39,008,024 B; key dir 252 MB | 5.68 | logs/l1-image-build.log |
| records' native objects, cold + bind census | `vs-boot --so <image.so> --symtab valuescript-dev.symtab --jobs 4 --measure --manifest core.manifest …` | `M build 3212 modules 3588795 B · cached 172 · built 3040 · failed 0 · emit 2529 ms · cc 202075 ms (summed) · wall 51622 ms · jobs 4`; total wall 52.7 s | 2.47 | logs/l1-measure-cold.log |
| the same, warm (3 runs) | same | build (key checks) 44–49 ms · `M dlopen 3212 modules … wall 379–440 ms` (dlopen + describe 318–375 ms) · `M instantiate 3212 modules … wall 622–650 ms` · image dlopen + instantiate 1.7–2.3 ms · **total 1.1–1.2 s** | 2.43–2.47 | logs/l1-measure-warm{1,2,3}.log |
| boot, empty manifest (3 runs) | `vs-boot … --exec-load abi --manifest empty … valuescript-dev.wasm session exec lazy session.vs`, stdin `eval 1 13 (str (+ 1 2))` | `B 0 0 0 0 0 0 manifest-loaded` · `R 1 0 44650560 26108 1 0 3` · **wall 0.3 s** to the answer; vs-boot VmHWM 51,076 kB | 1.27 | logs/l1-boot-empty-r{1,2,3}.log, l1-boot-empty-mem.log |
| boot, core manifest (3 runs) | same, `--manifest core.manifest` | `B 0 3212 84 251869…264390 0 0 manifest-loaded` (84 loaded, 252–264 ms load phase) · 3,128 `X … load UNRESOLVED!l.<name>` rows · `R 1 0 44650560 26108 1 0 3` · **wall 1.0 s**; VmHWM 131,568 kB | 1.27–1.33 | logs/l1-boot-core-r{1,2,3}.log, l1-boot-core-mem.log |

The bind census, every import of the 3,212 modules against the dev image (logs/l1-measure-cold.log, identical warm):
`M bind memory 3212` · `M bind leg-row 75659` · `M bind stub:no-leg-row 16058` · `M bind export 0` ·
`M bind leaf-interned 0` · **`M bind refused 24867`** (all `l.` leaf globals; `M first-refusal
UNRESOLVED!l.java.lang.IllegalArgumentException`) · modules: every import bound **0**, stubs only 84, a refused import
**3,128**. At boot the same 3,128 are X rows: 845 distinct first-refused names, 2,446 of them `vs.core/…` (top:
`rt-nil` 120, `rt-map?` 118, `values-equal` 87).

What it settles:
- **The mechanics are cheap — VERIFIED.** A warm native boot of the shipped dev image is 0.3 s to a first answer; adding
  core.vs's whole record set (3,212 modules) as separate native objects costs ~0.4 s of dlopen and ~0.25–0.65 s of
  instantiate/bind, 1.0–1.2 s total, ~80 MB more RSS. Against the cited C2 corpus receipt (7,276 modules, warm 4.62–4.94
  s, docs/chicory-selfhost/STATUS.md "C2") this is the same per-object shape (~0.12 ms a dlopen here); per-record objects
  remain the unit of compile, and a frozen image would pack stable records (STATUS's own conclusion, cited).
- **The cold cost is the native compile — VERIFIED.** 3,040 records compiled in 51.6 s wall on 4 jobs (202 s of cc
  summed: ~66 ms a record, inside BUILD-CUTOVER C4's 44–205 ms); record objects 3,017 `.so`, 54,663,976 B apparent.
  Estimate, with that basis: the full 19,040-definition set ≈ 19,040 / 3,040 × 51.6 s ≈ 5.4 min on 4 jobs, once per
  machine per toolchain — NOT VERIFIED at the full set.
- **The image cannot yet take its records — VERIFIED, a re-derived blocker, not new.** 97.4 % of core's modules
  (3,128/3,212) refuse a leaf global: ABI §3's leaf relocation needs the image to export `ThreadUnsafeLoadScratch` and
  `vs.load.intern`. Re-derived at this pin: `grep -c` of each in `valuescript-dev.symtab` and `valuescript.names` → 0;
  `rg -l` over `src/` → only `src/engine/aot/vs-embed-native.c` (the loader's reader of them); no VS source defines
  either — exactly STATUS "C2" blocker 2 (2026-11-23), still open. The answer `3` in the core boot comes from the
  image's own linked core, not from the loaded records. So "boot from records instead of a linked module" is
  **NOT VERIFIED**: the boot cost is measured, the semantics are blocked at the image's export side (a kernel/link
  change — the runner already reads both names when present).
- Not run in this leg: the V8 (Node loader) arm of Q2 and the full 19,040-definition manifest; the boot from
  `valuescript.wasm` (the `:direct` pair, which STATUS blocker 4 shows has no by-name route for loaded defs).

### 2a. Unit 1 prototype — the two exports, post-link, in scratch (2026-12-06 10:33–10:45 ET)

**Provenance (re-derived 10:34 ET, tree c0bd05a6c8):** `docs/chicory-selfhost/STATUS.md:1567–1569` (blocker 2, THE LEAF
RELOCATION): "§3's rule needs the image to export `ThreadUnsafeLoadScratch` and `vs.load.intern` — no source under `src/`
defines either". Still true: `rg -l 'ThreadUnsafeLoadScratch|load\.intern' src test toolchain scripts` → only
`src/engine/aot/vs-embed-native.c` (the consumer, :1207–1222: write the leaf text at the scratch global's address, call
`vs.load.intern(len)`, bind an immutable i32 global to its answer); `dynamic-link-abi.md:66` gives the same rule. The image
already has the interning: the symtab's slots name `leaf.buf` = func 3792 (`program_runtime.vs:29377 leg!buf`, the
allocator) and `leaf.intern` = func 3793 (`:29381 leg!intern [p n]`, the linked `_start`'s own leaf relocation).

**What was built (scratch only; nothing in `src/`, the shipped pair, seeds or `procedure.md` touched):** the exports added
to the dev image **after** the link, by text surgery — `wasm2wat` → `docs/image-runner/u1_exports.py` → `wat2wasm`
(4.4 s), patch as text in `docs/image-runner/u1-exports.wat.patch` (182 lines): a mutable i32 global exported as
`ThreadUnsafeLoadScratch`, a function exported as `vs.load.intern(len)` = `leaf.intern(scratch, len)`, and the image's 17
`fd_read` call sites routed through a wrapper that takes a 64 KB scratch block from `leaf.buf` the first time the image
reaches its read point (where the embedder loads the manifest). `work/u1/u1.wasm` 20,673,080 B (sha256 f45b5f57dd240d58…;
base 4fef48dd23caf655…); sections identical but Function/Global/Export counts +2/+1/+2.
**Not a byform-link:** a relink was not needed to test the contract, and the source route is a kernel-port edit
(`program_runtime.vs` is one of vs-build's five kernel ports, `toolchain/vs-build.vs:147`), i.e. the census + emit + parity
+ kernel-records leg and then a `:redef` link that `toolchain/byform-link` refuses as a decommissioned per-change relink
without `VS_DECOMMISSIONED_FLOW=1` — a landing-kernel-priced run, not the link price John allowed. The post-link patch
proves the same two exports; the source unit stays §11 unit 1.

**Node, bind at the read point** (`node_records.mjs --read-point 1`: start the image, bind every core record inside its
first `fd_read(0)`, leaves through the two exports; load1 4.5, logs/node-u1-*-r{1,2,3}.log, node-rp-base-r1.log):

| image | layout | modules with a refused import | leaf globals interned | refused | instantiate failed | total ms (3 runs) | RSS |
| --- | --- | --- | --- | --- | --- | --- | --- |
| dev image (base) | tree | 3,128 | 0 | 24,867 | 0 | 954 (1 run) | 207 MB |
| **u1 image** | tree (`work/ex-core-u1`) | **0** | **24,867** | **0** | **0** | **676–744** | 207–226 MB |
| **u1 image** | core jar + a delta jar carrying only the new `vs` leg | **0** | **24,867** | **0** | **0** | **670–742** | 233–254 MB |

**Refusals 24,867 → 0 (VERIFIED)**: every one of the core's 24,867 leaf globals interned through the image, and all
3,212 records (form records included, which run at load) instantiated without a trap. A runner-side image swap rides
as a delta jar too (the leg alone, 20.7 MB).

**Native vs-boot: STOPPED — two failures the same way.** vs-boot needs the new image's native object (`vs-aot --build
u1.wasm`: 8 partitions `module.p0–p7.c` through clang.wasm). Both attempts were stopped by this spike's guard at available
RAM < 4 GB (the brief's stop rule): 6 parallel compiles (10:37 ET, ~890 MB each, guard 3,836 MB at 50 s) and
`VS_AOT_JOBS=3` (10:39 ET, guard 3,909 MB at 64 s, 0/8 partitions done; logs/u1-native-r1.log, u1-aot-build.log). The box
holds ~4.3 GB in another resident process (the sand host), so ~5.9–7.2 GB were free at start. Not retried. What it needs:
`VS_AOT_JOBS=1` (one ~0.9–1.2 GB compile; est. 8 partitions × 2–4 min ≈ 16–32 min) — John's call, or the image object
built on a bigger box. Therefore **NOT VERIFIED: the native census on the u1 image, the 1-def/4-def edits answering NEW
bodies (`1`, `[1 true true false]`), and the re-timed per-change release** — the per-change script's produce/boot steps
are vs-boot. On Node the NEW-body answer additionally needs the ABI §4 row fill (a fn record published through its Var:
`vr-row-alloc`, `tbl`, `vr-row-record`) and the session's `_vshost` load protocol, which the spike does not implement.

### 2b. Where the boot goes, against the `-e` mark (34–65 ms)

Measured (VERIFIED, load1 3.8–5.0, logs/nb-measure-r{1,2}.log, nb-empty-r{1,2}.log, node-u1-*.log):

| phase | native vs-boot (dev image `.so`, warm) | Node 24 (u1 image, read-point bind) |
| --- | --- | --- |
| image ready (dlopen of the image object / V8 lazy compile + instantiate) | inside the empty-manifest boot below | 63–74 ms |
| image `_start` to its read point (kernel + session init) | inside the empty-manifest boot below | 255–302 ms |
| read the records (jar in place or tree) + manifest walk | read + key 71–72 ms | 11–76 ms + 2–26 ms |
| records: cache lookup / compile | `M build … cached 3212` wall 70 ms warm (685 ms first) | (in the next row) |
| records: dlopen (native) / `new WebAssembly.Module` | 381–1,513 ms (warm–first; slowest single 6.5–6.9 ms) | — |
| records: instantiate + bind | 680–766 ms summed (`--measure` mode) | 294–342 ms (compile + bind + instantiate) |
| **empty manifest, to the answer `3`** | **757–788 ms** | — |
| **core manifest, to the answer / to bound** | **1,059–1,060 ms** (non-measure) | **670–744 ms** |

So natively ~0.75 s of the ~1.06 s is the image and its session answering `(+ 1 2)` with **no** records at all; the 3,212
records add ~0.3 s. `vs -e` reaches 34–65 ms with a different path: its fast evaluator, built once per toolchain (123 s on
the first run here, §5 baseline), not the session-exec path. On Node the records are ~45 % (0.3 s) and image init ~40 %.

Options to reach the REPL (327–622 ms) and `-e` (34–65 ms) marks (estimates NOT VERIFIED unless marked; basis given):
- **mmap of STORE entries** — saves ≤ 76 ms (Node's whole jar read, VERIFIED; tree read 11–12 ms). Not the lever.
- **Lazy instantiate on first call** — removes the up-front ~0.3 s of records on both backends (VERIFIED size of the
  saving); boot becomes the empty-manifest time: native 0.76 s, Node ≈ 0.33–0.38 s (image + init), i.e. at the REPL mark
  on Node, not on native. Cost moves to first use (~0.1 ms a record on Node, measured average).
- **Merge records into fewer modules at freeze** (one object per namespace or per jar) — natively cuts 3,212 dlopens
  (381–454 ms warm) to a handful; estimate ≤ 50 ms for one ~55 MB object (basis: slowest single dlopen 6.5–6.9 ms, and
  dlopen cost tracks object count, not bytes). Loses per-record replacement inside a merged unit — the delta then replaces
  a merged object.
- **One pre-bound snapshot per frozen jar** — skips image init, the read point and the whole bind: restore memory +
  globals of the bound state. The only option that reaches the `-e` mark; estimate tens of ms (basis: a snapshot restore is
  a memory map of the image's ~17 MB initial memory plus the bound globals, the same order as `-e`'s 34–65 ms). It is the
  embedder unit §5 already names (live-memory snapshot), with the data-segment hazard found there.
- Session init itself (native 0.76 s with no records) is the biggest single piece natively and is not a records cost; it
  is what `-e`'s fast evaluator avoids.

### 2c. The JVM endive "malformed UTF-8" rejection of 9 records — endive's parser, not the records

**Provenance (re-derived 10:43 ET):** the 9 core modules endive refuses (§5) are exactly the 9 of 3,212 whose import names
hold a non-ASCII character, and every one is U+2014 EM DASH inside a leaf-global name (`l` `": hostless wall — "` in
`records/vs.core/-hostless-wall/fn.wasm`; also `coll-count-rest`, `coll-equal-rest`, `coll-first-rest`, `coll-get-rest`,
`coll-keys-vals-heap`, `coll-pop-rest`, `coll-print-str-rest`, `prog--clojure-edn--read--%26`) — a scan of every
import/export name in the core manifest's modules, each name valid UTF-8. V8 accepts all 9 (`instantiate failed 0` above)
and vs-boot binds them. Endive 1.2.0's `run.endive.wasm.Encoding.readName(ByteBuffer)` calls `readName(buf, true)`, which
calls `Character.isUnicodeIdentifierPart` and throws "malformed UTF-8 encoding" (javap of `wasm-1.2.0.jar`); U+2014 is not an
identifier part. The Wasm spec requires names to be valid UTF-8 only. **Producer: endive's parser** (the records are valid);
the same finding as `docs/chicory-selfhost/STATUS.md:1584–1588` (blocker 6, 29 corpus modules, U+2014/U+2026). No fix here.

### 2d. Boot cache and first answer — backend 4, Node 24 (2026-12-06 10:44–10:48 ET)

**First answer on Node: VERIFIED.** `node_records.mjs --serve 1` mirrors vs-embed-native.c's read point:
- every core record is loaded at the first `fd_read(0)` (leaves through the u1 exports, §2a);
- a fn record exporting `invoke.d0` gets its ABI §4 row (`vr-row-alloc(base)` → `tbl` 4R…4R+3, `vr-row-record(k, R)`), and form records run at load;
- the session's `ESC _vshost [rid,"session","delta",<stream>,…] ESC \` frame is served at the next read like `serve_frame`: the stream's `m<k>.wasm` in two passes, with the answer JSON placed ahead of stdin.

`(str (+ 1 2))` answers `R 1 0 … 3` (logs/node-serve-u1-r1.log, node-cache-r*.log, node-nocache-r*.log; load1 0.4–0.5).

**Boot cache, keyed `~/.cache/vs-boot/<image sha16>-core-node24/`** (outside the tree):
- **Compiled-module cache: not available on Node 24 (re-derived).** `v8.serialize(new WebAssembly.Module(…))` serializes 2 bytes and `v8.deserialize` fails with "Unable to deserialize cloned data". Node exposes no wasm code cache; `module.enableCompileCache` is for JS only. So V8 recompiles each record every boot, lazily: 102–123 ms for 3,212 modules plus the session's.
- **Bind table cache: built.** `--bind-cache <file>` writes each module's import plan (class and target per import; 3,476,938 B of JSON) on a miss and reads it on a hit. Leaf values are interned per process and never cached.

| run | plan (import classification) | compile | bind + instantiate | first answer since launch |
| --- | --- | --- | --- | --- |
| no cache (3 runs) | 81–108 ms | 104–123 ms | 183–203 ms | 860–947 ms |
| cache cold, writes it (1 run) | 94 ms | 110 ms | 174 ms | 971 ms |
| cache warm (3 runs) | **4 ms** | 102–114 ms | 168–183 ms | 826–966 ms |

Peak RSS is 274–282 MB. The bind cache removes the plan step (about 90 ms), but the first answer stays at about 0.83–0.97 s, inside the run-to-run spread. On Node the boot is image start (about 255–300 ms to the read point, §2a), records (about 300 ms) and the session's own compile of the request.

**New bodies: NOT VERIFIED, and re-derived further.** Two fixes went in first:
- **Producer fix (scratch tool):** `work/pc/pc-release{,-dl}.sh` labelled every changed module `fn`. So the def's form record (`0:ran` in `produce.out`, e.g. n1r1's m2) never ran at boot, and the Var kept its old value. The manifest is now written from the session's own `L` rows, in their load order, with `0:ran` loads marked `form`.
- With the fixed manifest the u1 image loads cleanly on Node: 0 refusals, rows filled 5 (1 def) and 17 (4 defs).

It still answers `4` and `[4 false false true]`. The decisive check: **inside one session on Node** (logs/node-sameses-*.log), `(in-ns 'vs.analyzer)`, then the `defn`, then `(str (vs.analyzer/vs-prim-size "x"))` answers `4`, on the u1 image and on the unpatched dev image alike. The def is accepted (`V 3 … #'vs.analyzer/vs-prim-size`). The blocker for new core bodies is therefore not leaf relocation or the boot. A session-compiled call to a core definition does not go through the redefined Var. That matches STATUS.md blocker 4 (core records export no `invoke.d0–d3`, so their calls are resolved by THE LINK into direct calls, and a `:direct`-shaped call has no by-name route). The next unit is at that producer (the link / record emitter), not the runner.

### 2k. Blocker 4 prototype — a `:redef` base image (2026-12-06 11:55–12:20 ET): built and booted; NOT solved

*CORRECTED 2026-12-06 13:50 ET (see §2m): the "old body" below was a **Node-host artifact** — `node_records.mjs` traps the session's form records (message `undefined`), so its answers read `4` / `-`. On the wasmtime C embedder a same-session redefinition answers the new body on both the `:direct` u1 and the `:redef` u1r image (`(vs.analyzer/vs-prim-size "x")` `4` → `1`, `"f64"` → `8`; VERIFIED). The `:redef` relink is not needed for the session path. The host-naming gap named in the last bullets is real and is fixed in scratch in §2m.*

**What was built (scratch only, nothing under `src/` touched).** `BYFORM_LINK_POLICY=redef VS_DECOMMISSIONED_FLOW=1 VS_PROCEDURE_STALE_OK=1 toolchain/byform-link work/rlink work/rstream` over the same 8,019-module stream the `:direct` link used (`work/redef-link.sh`; override reason: image-runner spike prototype in a scratch work dir, not a landing; John 11:34 ET item 5). **Wall 489.5 s** under heavy.lock (ledger price `link-redef` 524 s, 2× limit 1,048 s; logs/redef-link.log), load1 4.1 at start. Result: `byform VALID 20,686,088 B` (the `:direct` one is 20,181,436 B, +2.5 %), **24,009 functions against 20,554**; unresolved-callees CLEAN, arm check CLEAN. Then the u1 leaf exports by the same post-link patch (`BUF=3794 INTERN=3795 FDREAD=4`, 17 call sites, 13.4 s): `work/u1r/u1r.wasm` 20,673,393 B. On Node it boots like u1: **3,212 records, 24,867 leaves, 0 refused, first answer 865 ms** (empty manifest 485 ms), the same `R 1 0 … 3`. Base jar `work/base-redef.jar` 28,984,086 B (image_jar write 29.1 s).

**The result: a same-session redefinition of a core function still answers the old body.** `(in-ns 'vs.analyzer)`, `(defn vs-prim-size [p] (if (= p "f64") 8 1))`, `(str (vs.analyzer/vs-prim-size "x"))` answers **`4`** on the `:redef` image, as on the `:direct` one (logs: `work/same1.in`, Node `--answer-id 5`). So relinking the base `:redef` is NOT sufficient. What I checked, so the next unit starts from facts:
- **The call goes through the right member.** A session-compiled call imports `u.d1`; in both symtabs `u.d1` is the leg row `DIRECT/redef-1` (names file: 23452 in the `:redef` link, 19997 in the `:direct` one), i.e. the var-routed member on both. The `:redef` link changes only what is behind the *stream's own* cross-form calls (`$lk_viaslot`, the +3,455 functions).
- **The row publication runs.** For the defn the Node host did `vr-row-alloc` and `vr-row-record(k=2, R=6528)`, which returned R (the session named record 2 `vs.analyzer/vs-prim-size`, `K 2 …`). Fn-value uses of the redefined name (`apply`, `map`, `let [f …]`) trap (`ran-trapped`, rows `-`), so the Var's root is a row whose entry traps in this host; the plain call answers the old body. A direct probe of `redef-var` on the interned name returned 0 (probe argument shape not certain: NOT VERIFIED).
- **The cells region is absent:** memory words 132/136 (`PR_REDEF_CELLS_OFF`: base, FI0) read 0 on both images, i.e. no THE CELL region in either link.
- **For manifest-loaded records nothing names the row:** `program/rowname(k, def-leaf)` is called by THE SESSION (`boot.vs $rec_add`, under `session exec`) for records it compiles. A manifest record (`vs-boot` and `node_records.mjs`, which ignores the manifest's name column) is loaded with `vr-row-record(KBASE+line, R)` but with no name registered for that k, so a delta loaded from a manifest cannot publish through a Var at all. That is a host-side gap (`vs-boot.c`, `node_records.mjs`, `vs-embed.c`), independent of the link policy. NOT FIXED here.
- **Where I stopped (time-box, not a second identical failure):** the next experiment is the host calling `rowname` for each manifest fn record, then the `redef-var` read of the published root, with a probe that passes `redef-var` the argument shape `$redef_var_ld` passes. I did not run it.
Consequence for the VS-dev-loop proof: **a new core body being *called* is NOT VERIFIED.** What the delta path does prove (§2l): the edited record is compiled by the session, shipped as a delta, loaded at boot with 0 refusals and its row filled.

### 2m. Blocker 4 solved in scratch — a delta's new bodies are called after a fresh boot (2026-12-06 13:17–13:47 ET)

**Result (VERIFIED, logs/b4-all6.log, HEAVY-START 13:44:22 ET load1 6.03; copy in `docs/image-runner/b4/b4-all6.log.txt`).** One producer session compiles the four definitions of `work/pc/pc-release.sh` (`vs-prim-size`, `prog-h-coll-pathlast?`, `vs-octal-digit?`, `lu-mentions?` with its `declare`); a **fresh process** then boots from a manifest (core's 3,212 records + the delta's 16, or the delta alone) and runs `(str [(vs-prim-size "x") (prog-h-coll-pathlast? 5 3) (vs-octal-digit? 56) (lu-mentions? (+ b x) "b")])`:

| image · manifest | defs | answer | boot+call (busy box) |
| --- | --- | --- | --- |
| u1r (`:redef`) · delta only | 4 | `[1 true true false]` | — |
| u1r · core + delta | 1 | `1` | 14.8 s |
| u1r · core + delta | 4 | `[1 true true false]` | 13.3 s |
| u1 (`:direct`) · core + delta | 1 | `1` | 12.6 s |
| u1 · core + delta | 4 | `[1 true true false]` | 12.8 s |
| control: u1 · core + delta, host naming OFF | 4 | `[4 false false true]` (old bodies) | 13.5 s |

3,228 records loaded, 0 failed, 0 refused, 0 X rows, 0 form records trapped. Boot+call is the whole wasmtime embedder run with `.cwasm` cache hits, at load1 6–11; it is not a first-answer figure (the native per-record path, §2l and §3, is).

**Three host-side gaps, each found by its failure, each fixed at the load in scratch (no `src/` change; the patch is text in `docs/image-runner/b4/vs-embed-b4.patch`, the relink is `docs/image-runner/b4/reloc.py`):**
1. **Naming (the 1-def failure, `4`).** Nothing named a manifest fn record, so the loader's `vr-row-record(k, R)` published nothing. Fix: for a manifest line `<path> fn <ns/name> <arity>`, the embedder interns the name (`vs.load.intern` over `ThreadUnsafeLoadScratch`) and calls the image's `__vs-kernel-rowname(k, leaf)` (by-index member `f3778` in u1, `f3780` in u1r) before the record loads. Only delta records carry the arity column, so core records stay unnamed (they need no Var publication).
2. **Arity (the 4-def failure 1, `ClassCastException vs.core/prog--pcalls--&`).** THE SESSION also names each fn record's arity at compile time (`$rowarity`, `"\x01ra:"<k>` = arity + 64). Without it a 2-arity publication is read as a multi-arity value. Fix: after naming, the embedder calls `rowarity_put(k, arity + 64)` (`f5016` u1 / `f5018` u1r, from the names files). The arity comes from the producer's `L … <arity>:held` row.
3. **Leaf relocation (the 4-def failure 2, `E 1 0 5 0 0 0 -`, only `lu-mentions?`).** A session record carries its leaves as absolute producer-heap addresses (`i32.const 44858752` = `vs.analyzer/lu-x?`). The session's stream `d<n>.rec` lists `(address, bytes)` for each record, but the per-record load relocates only `l.<bytes>` global imports. The three single-arity bodies reference no fresh leaf, so they passed; `lu-mentions?` names `lu-x?`, `lu-coll?`, `form-count`, `js-nth` and itself, and every delta form record (`in-ns`, `declare`, the `def` publication) trapped (`0:ran-trapped thrown Wasm exception word=44858752`, VS_EMBED_TRAP_TRACE=1). Fix: `reloc.py` rewrites each `m<i>.wasm` so every listed address becomes `global.get` of an imported `l`.<bytes> global (16 records, 0–11 leaves, 0–16 sites each). After it, 0 form records trap. Bisect evidence: logs/b4-bisect.log (one call per fn: only `lu-mentions?` errors), `work/b4/run-u1-4-core/bis5.out` (`lu-x?` and `lu-coll?` answer through the session; `(lu-mentions? 7 "b")` errors before relocation).

**Where each fix belongs (producer, not yet made):** (1) and (2) belong in the record loader every host shares (`vs-embed.c`, `vs-boot.c`, `node_records.mjs`): read the manifest's name and arity columns and do what THE SESSION does at compile time. (3) belongs in the session's record writer (`boot.vs ses_wrec`): emit leaves as `l.<bytes>` imports, as core's records already do, so a delta record is position-independent. This is a `src/` change, so it is John's to land.

**Command:** `sh run-heavy.sh logs/b4-all6.log bash work/b4/all5.sh` (scripts `docs/image-runner/b4/{b4.sh,all5.sh}`; embedder `cc -O2 -w -I$API/include -o vs-embed-b4 vs-embed.c bench.c mesh.c $API/lib/libwasmtime.a -lpthread -ldl -lm` with `API=~/.cache/vs-hosts/wasmtime-v45.0.1-x86_64-linux-c-api`). Provenance: the earlier failures are logs/b4-all4.log (ClassCastException, before arity) and logs/b4-all5.log (`E … -`, before relocation). They were two different failures, each fixed and re-run, not one failure seen twice.

### 2n. Static whole-program merge of core's records (John 1:14 PM ET) — 2026-12-06 13:53–14:44 ET, busy box (load1 6–27)

**Tools (binaryen 120, `sudo apt-get install -y binaryen`, John's authorization).** Scripts are in `docs/image-runner/merge/`.
- `mkmerge.py` rewrites each core fn record. A record calls another by name: `global.get $l.<callee>` then `call $u.d<N>` (the var-routed DIRECT/redef-N member).
  - When the callee is a record of the set whose `$entry` takes exactly N i32s, the pair becomes a direct `call` of that record's entry. wasm-merge resolves it as the import `r<j>.e<j>`.
  - With `IMGFNS=u1fns.json` (`imgfns.py`: the image's symtab rows, kinds 1 and 3, with all-i32 types), a call to a name the image itself defines becomes a direct call of the image's member `f<i>`. That is the import `c.f<i>`, which the loader already resolves (`img_export`).
- `mkshim.py` gives wasm-merge one shim module per host module (`env r h u k l c`). Without it every record keeps its own `env.memory`, and wasmtime refuses the module (`memories count exceeds limit of 100`, VERIFIED).
- `merge.sh` then runs wasm-merge `--rename-export-conflicts`, drops the shims' `_h` suffix and their exports, runs `wasm-opt --all-features -O3` (exceptions, threads, shared memory), and checks the result with `wasmtime compile`.

| set | records | direct record→record sites | direct record→image sites | var-routed kept | wasm-merge | wasm-opt -O3 | bytes in → merged → -O3 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| S4 closure (`s4.manifest`) | 396 | 1,601 | — | 5,845 | 2.9 s | 0.42 s | 836,272 → 626,396 → 576,084 |
| S4 closure, image-direct | 396 | 1,601 | 5,213 | 632 | 3.1 s | 0.35 s | 849,701 → 644,537 → 563,047 |
| all core | 3,205 of 3,212 (7 are forms) | 7,274 | — | 26,162 | 80.4 s | 1.95 s | 3,633,783 → 1,957,203 → 1,739,186 |
| all core, image-direct | 3,205 | 7,274 | 23,682 | 2,480 | 94.2 s | 1.32 s | 3,713,154 → 2,057,248 → 1,707,891 |

All four wasmtime-compile cleanly: core -O3 is a 9.3–9.6 MB cwasm in 0.5–0.8 s. Logs: `merge-s4.log`, `merge-core.log`, `merge-img.log` (copies `*.log.txt` beside the scripts). VERIFIED.

**S4 measurement.** In one boot of the u1 image on the wasmtime embedder (core's 3,212 records plus the merged modules, loaded from one manifest; 3,217 loaded, 0 refused), a one-function wasm driver loop calls `vs.core/char-count("hello, records")` 500,000 times, 5 repetitions. That is S4's `r-count` path, with no host call per iteration. Embedder hook: `VS_SPIKE_BENCH`, patch `vs-embed-s4bench.patch`. Every arm answers the same word, 22484800.

| arm | what runs | ns/call, 5 reps |
| --- | --- | --- |
| linked | the image's own member `f13846` | 121.5 · 142.5 · 107.8 · 95.8 · 83.1 |
| records-dev | core's own record, every callee var-routed (`u.d<N>`) | 7,680 · 8,185 · 7,063 · 8,597 · 6,701 |
| records-static (record→record direct), raw | merged core | 6,601 · 5,706 · 5,524 · 5,440 · 7,422 |
| records-static, -O3 | merged core | 6,605 · 5,574 · 5,738 · 5,735 · 5,533 |
| records-static, -O3, S4 closure only | 396-record merge | 5,524 · 5,766 · 5,807 · 5,681 · 5,507 |
| **records-static + image-direct, raw** | every resolvable call direct | **84.5 · 81.4 · 81.5 · 79.5 · 78.8** |
| **records-static + image-direct, -O3** | the same, -O3 | **81.8 · 78.7 · 77.2 · 78.7 · 81.2** |

Log `logs/merge-s4bench2.log`: HEAVY-START 14:43:19 ET, load1 9.76; foreign wasmtime jobs were running. An earlier 2,000,000-call run at 14:14 ET (load1 10.95) read linked 74.9–78.9, records-dev 5,554–5,795, records-static -O3 5,445–5,673. Its output file was overwritten by the second run, so those numbers are quoted from the live output: NOT VERIFIED by a kept log.

**What it says.**
- **The cost of not linking is the var-routed call, not the separate modules.** Merging the records and making record→record calls direct changes nothing for char-count: 5.5 µs → 5.5 µs. Its hot callees (`rt-text?`, `rt-text-count`, `rt-bin?`, `prog-h-struct-call`) are image members, not records, and each `u.d<N>` call through the Var costs about 1.1 µs.
- **With those calls direct as well, the record-built module runs at the linked image's speed:** 77–82 vs 83–142 ns/call. That is about 70× faster than records-dev.
- **-O3 adds little on top:** about 2 % here, while cutting the module 17 %.
- **For the dev loop this means:** a released image should bind its records' calls to direct calls, by a static merge or the linker. Redefinable var-routed calls belong only to what the developer is editing.

**ModC + clang native of the merged module:** queued behind the delta-release worker's jobs, which have priority on heavy.lock (`native.sh`; the C goes to the root disk). NOT YET RUN.

### 2e. Native u1 build and boot (2026-12-06 10:51–11:30 ET) — CORRECTED at 11:29 ET

**Build: VERIFIED.** With John's approval (10:50 ET), run alone under heavy.lock with free RAM checked first (avail 9,123 MB, load1 3.3):
`VS_AOT_JOBS=1 vs-aot --build work/u1/u1.wasm` compiled 8 C files, 1 at a time (3 came from the object cache), in **779.7 s**, linked in 0.46 s, rc 0. The lowest avail seen was 6,534 MB, so the guard never fired. Output `aot-cache/9dd60979…/linux-x86_64.d79eac8d/module.so` (logs/u1-aot-build-j1.log).

**Correction of my 11:18 ET entry.** I reported that vs-boot binds the manifest *before* `_start`, and that fix belonged in vs-boot. That was wrong, and I withdraw it. Re-read `vs-boot.c:276–293` and `:398–412`:
- vs-boot already loads the manifest at the image's first `fd_read(0)` (`boot_fd_read`, the read point).
- The two timeouts and the refusals came from my own command: **`--measure`** makes vs-boot run its bind census (`measure_all`, `vs-boot.c:248`) *before the session starts*, then return. There is no `_start`, so `vs.load.intern` runs on an image with an empty slab (that is the "out of memory: no memory left in the slab" loop), leaves intern as 0 and the empty-manifest run prints no `R` row. `--measure` can't be used with leaf relocation; the census numbers (`refused 5079`) are a harness artifact, not a bind failure.
- So no vs-boot change is needed, and nothing was moved in scratch.

**Native boot on u1 without `--measure`: VERIFIED** (logs/u1-native-nomeasure-c{1,2,3}.log; command `nb2.py u1.wasm … core.manifest smoke.in ex-core-u1 --so <u1 .so>`). **Load1 was 11.5–11.8** (a foreign agent's wasmtime compile jobs from /workspace/maint-landing, not mine), so these are not quiet-box figures:

| run | records loaded | X rows | `B manifest-loaded` | first answer `R 1 … 3` | wall | maxRSS |
| --- | --- | --- | --- | --- | --- | --- |
| core, 3 runs | **3,212 / 3,212** | 0 | 334–533 ms | yes | 1,977–3,076 ms | 128 MB |
| lazy S4 closure (396), 3 runs | 396 / 396 | 0 | 50–110 ms | yes | 663 / 679 / 1,841 ms | 75–76 MB |
| lazy `-e` (0), 3 runs | 0 | 0 | 0 | yes | 1,883–2,054 ms | 75–76 MB |

The wall is not the records. Each boot starts the resident emitter, a JVM that warms ModI (`vs-embed-native: emitter ready: JVM 157–352 ms, warm-up 20 × 435 B 432–1,411 ms`). That warm-up moved with the box's load (432 ms in the 663 ms run, 1,411 ms in a 2.0 s empty-manifest run), so the empty-manifest row is slower than the S4 row for a reason unrelated to the closure. What the closure does change is the record load: 334–533 ms for 3,212 against 50–110 ms for 396. A quiet-box re-run is needed for a wall comparison: NOT VERIFIED.

**SUPERSEDED at 11:42 ET by §2j:** the load 11.5–11.8 rows above are replaced by quiet-box runs (load1 5.3–5.9, no foreign wasmtime): native u1 boot without `--measure` is **empty 287–391 ms, S4 358–636 ms, core 1,063–1,854 ms** wall.
The 3,212 load is the first time the native image has taken every core record with **zero refusals** (Node, 0.6–0.7 s to bind, and wasmtime (§2h) agree: 24,867 leaves interned).

### 2f. Lazy, demand-driven boot (John 11:04 ET) — index, walk, boot (2026-12-06 11:10–11:15 ET)

**Dependency index at freeze: VERIFIED.** `docs/image-runner/deps_index.py build <jar> <manifest> <out>` writes one line per record: `<line> <offset> <len> <dep lines…>`.
- offset/len point at the module's bytes inside the STORE jar, so one pread fetches a record.
- A dep is a manifest record whose name the module imports as a leaf (an `l.<name>` global in its import section; the leaf text is the Var's name).
- Only import sections are read.

| index | records | edges | size | build |
| --- | --- | --- | --- | --- |
| core (`image-core.jar`, its own `image.manifest`) | 3,212 | 5,645 | 79,440 B | 165 ms (jar open 101 + scan 64) |
| every `*/fn.wasm` in the full record jar (`image-records.jar`) | 10,860 | 25,471 | 328,419 B | 738 ms |

(The full jar holds 110,904 files. 10,860 of them are `fn.wasm` defs. The rest are `record` metadata, `value.wasm`, closures and multi-body `fn.N.wasm` files, which the index doesn't cover yet.)

**Roots come from the session's own compile (nothing new written).** `docs/image-runner/lazy_walk.mjs` reads the request's stream `d<n>.rec`. Each tag-5 entry carries the names the session's analyzer and compile resolved, so THE SESSION is the analyzer (boot.vs `ses_exec`).
- Bare core names are qualified to `vs.core/<name>`.
- Session exec records import no `l.` leaves, so their Var references come only from the stream.

| entry | root names (in core manifest) | closure | bytes | walk: first / median / p99 |
| --- | --- | --- | --- | --- |
| `-e '(str (+ 1 2))'` | 2 (0) | **0** of 3,212 | 0 B | 61 µs / 2.2 µs / 9.6 µs |
| REPL start (no form) | 0 | **0** | 0 B | 73 µs / 2.0 µs / 10 µs |
| S4 program (`fuse_rows_session.vs`, 173 records) | 283 (17) | **396** of 3,212 (12 %) | 828,984 of 3,588,795 B (23 %) | 178 µs / 6.2 µs / 55 µs |
| S4, over the 10,860-def index | 283 (17) | 486 of 10,860 | 992,874 of 24,078,928 B | 180 µs / 10.2 µs / 50 µs |

**The walk is under 1 ms: VERIFIED.** That includes a cold first walk at ≤ 180 µs. Loading the index costs more than walking it: parsing the text index takes 5.5–9.8 ms (core) and 18 ms (full). A binary CSR index would take that to a read.
`-e` and REPL start need **no records at all**: `str` and `+` are served by the image's linked core.
ring_hello was not run (no session compile of it on the box today).

**Boot to first answer, Node 24 on u1, closure only (VERIFIED; 3 runs each; logs/lazy-node-{empty,s4}-r*.log; load1 5.7).**
Command: `node_records.mjs --tree ex-core-u1 --manifest work/lazy/<m>.manifest --serve 1 --ses … < smoke.in`.

| boot | records | first answer | image compile+instantiate | `_start` → read point | records | maxRSS |
| --- | --- | --- | --- | --- | --- | --- |
| full core (§2d) | 3,212 | 826–966 ms | — | 255–300 ms | ~300 ms | 274–285 MB |
| **lazy, -e closure** | 0 | **595–642 ms** | 130–161 ms | 291–382 ms | 0 | 158–159 MB |
| **lazy, S4 closure** | 396 | **712–754 ms** | 109–153 ms | 310–356 ms | 93–104 ms | 172–176 MB |

**What's left is the image start, not the records.** In the lazy -e boot, ~450–540 ms of the 595–642 ms is image compile+instantiate plus `_start` to the read point. Fewer records don't shrink that.
To shrink it, start a smaller image: a kernel-only base (the reader, session and loader) with the rest of core as records loaded by this walk. Then the start cost scales with the kernel's ~1.9 MB template (§7 `TEMPLATE … 1894373 B`), not with the 20 MB image. That is a unit at the link (which functions stay in the base), NOT VERIFIED.
Against the `-e` mark (33–65 ms): the gap is the image start plus the session's compile, about 10×.

**Native lazy: VERIFIED, see §2e** (S4 closure 396 records loaded in 50–110 ms against 334–533 ms for 3,212; wall dominated by the emitter JVM's warm-up, which is load-sensitive). Build + dlopen for the closure: 18 + 60 ms against 43 + 397 ms for the core.
**JVM lazy: NOT RUN** on the closure (the JVM serve path runs on the empty manifest only, §2g; an S4-closure run needs the leaf path exercised on endive, which is where the 24,867-leaf cost of ~6 s sits).
**Lazy-on-first-call** (V8 compiles wasm functions lazily already; native dlopen on demand): NOT RUN separately. With a 0–396-record closure the records' share is already 0–104 ms.

**Blocker 4 still applies.** The walk follows names, so dynamic linking only means something when calls go through Vars. Core records' calls are direct link calls today (§2d, STATUS.md blocker 4). So the closure is the set of records to *load*. It isn't a guarantee that a redefinition reaches every caller.

### 2g. JVM (endive 1.2.0) first answer, cold and warm (2026-12-06 11:21–11:27 ET)

`docs/image-runner/endive_serve.clj` (`work/ej.sh`, `EJ_MAIN=vs.spike.endive-serve`, `-Xmx4g`) boots u1 on endive and serves the session frame. **The `_start` trap is fixed (VERIFIED):** the image now reaches its read point, serves the frame and answers **`R 1 0 44650560 26108 1 0 3`**, the same row as Node, wasmtime and native.
Producer of the trap, re-derived (§status 10:5x): endive keeps a module's passive data segments on the *shared* Memory (`ByteArrayMemory.dataSegments`), so instantiating any record over the image's memory replaced the image's segments and the image's next `memory.init` hit an empty array. The wrapper saves the image's array by reflection and puts it back after each record instantiation. The proper fix is in endive (segments per instance): not made here.
First run failed on my own bug (a local named `get` shadowed by an entries function; fixed, logs/jvm-serve-r1.log).

Load1 was 4.6–9.5 during these (foreign wasmtime jobs, maint-landing), so none of these is a quiet-box figure. Empty manifest, so the core record binds are not in these numbers (the Node and wasmtime rows carry those):

| run | endive mode | first answer since launch | image parse | image instantiate | `_start` → read point | VmHWM |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | interpreter, no cache | **88.3 s** | 5.3 s | 43 ms | 76.1 s | 2.50 GB |
| 2 | JIT (`MachineFactoryCompiler`), **cold**, class bytes written to `~/.cache/vs-boot/f45b5f57dd240d58-core-jvm-endive120/classes` (one 9.8 MB entry, 1 miss/1 put) | **30.2 s** | 6.7 s | 20.7 s (the compile) | 2.0 s | 3.44 GB |
| 3–5 | JIT, **warm** (1 hit, 0 misses) | **14.7 / 14.0 / 13.1 s** | 8.7 / 8.0 / 7.6 s | 1.6 / 1.2 / 1.2 s | 3.1 / 3.6 / 3.0 s | 1.8–2.2 GB |

(logs/jvm-serve-jit-{cold,w1,w2,w3}.log.) Against the `-e` mark (33–65 ms) the warm JVM is 200–400×. Warm time is now **parsing the 20 MB image (7.6–8.7 s, 58 %)**, which neither a class cache nor a CDS archive touches (endive has no serialized parsed-module form).
**JDK 21 CDS archive: NOT RUN.** It archives loaded classes, not parsed wasm; the parse is 58 % of the warm time and the loaded-class share is the remaining ~1–2 s, so the ceiling is about 10–15 %. Not worth a unit before the parse is addressed. The JIT cache is keyed by the module's bytes, so a changed image or delta recompiles (cold 30 s).
Leaf interning and record rows on endive are exercised in §2i: VERIFIED.

### 2h. wasmtime 45 embedder, cold and warm (2026-12-06 11:26–11:30 ET)

`work/wt/vs-embed-rec` is the tree's `vs-embed.c` plus the spike patch (`docs/image-runner/vs-embed-manifest-boot.c.patch`): `--manifest` loaded at the image's first read, a per-record `.cwasm` cache (`--rec-cwasm`, keyed by an FNV-64 of the record's bytes), and the leaf relocation. The image's own `.cwasm` is `--cwasm`. Cache dir `~/.cache/vs-boot/f45b5f57dd240d58-core-wasmtime45/` (key = image sha16 + backend + toolchain). Load1 **9.7–12.9** (foreign), so not quiet figures. Every row below answered `R 1 0 … 3` (logs/wt-*.log):

| manifest | cache | records | leaves interned | refused | compile or deserialize | instantiate + row + run | boot (records) | first answer since launch |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| none | image cold | 0 | 0 | 0 | image compile 16,237 ms | — | 0 | 16.8 s |
| none | warm (2 runs) | 0 | 0 | 0 | image 13–23 ms | — | 0 | **504 / 517 ms** |
| S4 closure | cold | 396 | 5,079 | 0 | 4,142 ms (393 misses) | 139 ms | 5,288 ms | 5.9 s |
| S4 closure | warm (2 runs) | 396 | 5,079 | 0 | 14–49 ms | 106–148 ms | 247 / 267 ms | **567 / 613 ms** |
| core | cold | 3,212 | 24,867 | 0 | 24,221 ms (2,624 misses) | 798 ms | 31.9 s | 32.4 s |
| core | warm (2 runs) | 3,212 | 24,867 | 0 | 114–127 ms | 648–988 ms | 988 / 1,335 ms | **1,529 / 1,962 ms** |

- Warm image start is the floor: **~500 ms** (image deserialize 13–23 ms, then the image's own boot to its read point).
- Warm lazy S4 is 567–613 ms, core 1.5–2.0 s. Lazy therefore saves ~1–1.4 s on wasmtime.
- wasmtime refuses nothing: all 24,867 leaves bind through the u1 exports.
- Cold costs are one-time and cacheable: 16 s image, 4 s S4 closure, 24 s core records.

**SUPERSEDED at 11:42 ET by §2j for the warm rows:** the load 9.7–12.9 warm figures (504–613 ms; core 1.5–2.0 s) are replaced by quiet-box warm runs: empty 273–335 ms, S4 392–625 ms, core 933–1,982 ms since launch. The cold rows (16.8 s / 5.9 s / 32.4 s) were loaded-box compiles and are not re-measured.

### 2i. JVM with records: the U+2014 fix in scratch, and leaf interning on endive (2026-12-06 11:31–11:37 ET, load1 2.7–3.6)

**The nine records: VERIFIED.** The producer is endive's own name check. Stock `wasm-1.2.0.jar` `Encoding.readName(buf, true)` rejects any non-ASCII character that is not a Java identifier part. The tree already carries the fix as a source patch (`src/engine/endive-patches/wasm/src/main/java/run/endive/wasm/Encoding.java`: strict UTF-8 decoding and nothing more; the file's own comment cites `records/vs.core/coll-pop-rest/fn.wasm`).
In scratch I compiled that one file against the stock jar into `work/endive-fix/` and put it first on the classpath (`work/ejf.sh`; nothing in the tree changed):

| run (`endive_records.clj`, core jar, 3,212 modules) | parse refused | modules loaded | log |
| --- | --- | --- | --- |
| stock endive 1.2.0 | **9** (`malformed UTF-8 encoding`) | 3,203 | logs/jvm-u2014-stock.log |
| with the tree's `Encoding` patch | **0** | **3,212** | logs/jvm-u2014-fixed.log |

**JVM serve with records: VERIFIED.** `endive_serve.clj` through `ejf.sh`, u1 image, JIT class cache warm (one hit). Every row answered `R 1 0 … 3`:

| manifest | leaves interned | refused | parse refused | records bind | first answer since launch | VmHWM |
| --- | --- | --- | --- | --- | --- | --- |
| none (2 runs) | 0 | 0 | 0 | 25–30 ms | 7.4 / 8.2 s | 2.1–2.3 GB |
| S4 closure, 396 records (2 runs) | **5,079** | 0 | 0 | 353 / 481 ms | 7.5 / 8.4 s | 2.1 GB |
| core, 3,212 records (2 runs) | **24,867** | 0 | 0 | 1,273 / 1,596 ms | 7.7 / 10.1 s | 2.0–2.7 GB |

(logs/jvm-serve2-*.log.) Records are interpreted on endive here (the JIT cache covers the image only), so core bind is 1.3–1.6 s. The warm total is the image: parse 3.6–5.3 s plus `_start` to read point 1.5–1.9 s. At this lower load the warm image parse is 3.6–5.3 s against 7.6–8.7 s at load 8–9 in §2g, so §2g's warm figures are load-inflated.
Lazy saves only ~0.2–2.4 s on the JVM, since the image dominates.

### 2j. Quiet-box re-measure, browser, wasmer/wazero, and M2 (2026-12-06 11:41–11:50 ET)

**What "quiet" meant.** Before every run `work/waitquiet.sh` waited for no foreign `wasmtime run` (the maint-landing jobs) *and* load1 < 6. Native and wasmtime ran under `heavy.lock`, one at a time (load1 at start 5.3–5.9; 8 cores; the load is my own earlier jobs' tail plus the box's usual background, not pinned CPUs). The browser ran after, at load1 3.4–3.8. Node ran at 5.5–5.9. None of this is a "zero load" box; it supersedes the 10–13 figures, which had 6 foreign cores pinned. All runs answered `R 1 0 … 3`, 0 refused. Logs: `logs/nq-q-*.log` (native, `nb2.py`, **no `--measure`**), `logs/wt-wq-*.log` (wasmtime), `logs/nodeq-*.log`, `work/br-bq-*.out` (browser), `logs/quiet-matrix.out`, `logs/br-matrix.out`.

**The table (first answer since launch, ms; warm = the per-backend cache already filled; each cell is 3 runs, listed in run order). Baseline: the `-e` mark 33–65 ms.**

| backend | empty (0 records) | S4 closure (396) | core (3,212) | what is cached |
| --- | --- | --- | --- | --- |
| native `vs-boot` + u1 `.so` (warm; build 779.7 s one-time) | 391 / 287 / 296 | 636 / 385 / 358 | 1,854 / 1,063 / 1,134 | image `.so` (`aot-cache/`); records dlopen per boot |
| wasmtime 45 embedder (warm cwasm; cold = 16.8 s image, 5.9 s S4, 32.4 s core, loaded box) | 335 / 273 / 273 | 625 / 392 / 394 | 1,982 / 942 / 933 | image `.cwasm` + 3,212 per-record `.cwasm` |
| Node 24 (V8; no persisted cache: V8 recompiles per process) | 517 / 441 / 423 | 522 / 496 / 492 | 850 / 871 / 865 | none |
| Chrome 156 headless (dedicated Worker, no persisted cache; IDB refused, below) | 497 / 471 | 600 / 528 | 746 / 790 | none |
| JVM endive 1.2.0 JIT, warm (§2g, loaded box, empty manifest only) | 13.1–14.7 s | NOT RUN | NOT RUN | class bytes |

Reading it:
- **Every backend is 6–10× the `-e` mark on the empty manifest** (273–517 ms against 33–65 ms). That is the image's start (compile/deserialize + its own boot to the read point: 230–280 ms on wasmtime, Node and Chrome alike), not the records.
- **The records' share is what lazy boot changes:** native/wasmtime S4 adds ~100 ms over empty, core adds 650–1,500 ms. In Node and Chrome S4 costs +20–60 ms over empty and core +330–400 ms (V8 compiles lazily).
- **The first run of each triple is slower** (native core 1,854 vs 1,063/1,134 ms; wasmtime core 1,982 vs 942/933 ms): page-cache for the `.so`/cwasm files. Warm means the second and third rows.
- Native wall no longer shows the emitter JVM's warm-up the loaded runs had (§2e): empty is 287–391 ms.

**Browser harness: VERIFIED** (`docs/image-runner/browser/{index.html,server.mjs,worker.mjs,run.sh}`). It is a port of `node_records.mjs --serve`: the jars are fetched and their STORE entries parsed in JS, a 22-import WASI shim keeps session files in a Map, and the loader runs in a dedicated Worker (sync `new WebAssembly.Module` is refused on the main thread). The u1 image's shared memory needs cross-origin isolation, so `server.mjs` sends COOP `same-origin` + COEP `require-corp`. One real bug found at its producer: `crypto.getRandomValues` rejects views on shared memory, so `random_get` fills a private buffer and copies it. Chrome: `HeadlessChrome/156.0.0.0` on this box, `--headless=new --no-sandbox`. Per-phase, core manifest: fetch 76–84 ms, parse 11–12 ms, image compile+instantiate 51–58 ms, `_start`→read point 228–230 ms, records 289–321 ms (compile 114, bind+instantiate 168–200), first answer 746–790 ms; 3,212 records, 24,867 leaves, 0 refused.
- **Persisted module cache in the browser: REFUSED by Chrome 156, not VERIFIED as a speed-up.** I stored each compiled `WebAssembly.Module` in IndexedDB (`?cache=idb`). `put` throws `DataCloneError: A WebAssembly.Module can not be serialized for storage.` (398 failures of 398 puts in the S4 run, `idb.putErr` in `work/br-bq-*` / the dbg run). So the idb rows (cold/warm) equal the no-cache rows and are not listed as a cache result. What remains for the browser, each NOT RUN: `WebAssembly.compileStreaming` over an HTTP-cacheable per-record URL (V8's code cache for network wasm), or Cache Storage. Compile is only 17–128 ms of the 528–790 ms, so the ceiling is small (the compile share on the core manifest: 114–128 ms of 746–790).
- Memory: Chrome's `measureUserAgentSpecificMemory` is not available in this headless worker: NOT VERIFIED.

**wasmer 7.6.0 and wazero 1.12.0: installed (wasmer 1.7 GB; /workspace has 5.9 GB free now, 96 % used). Boot-to-first-answer NOT RUN on either; the evidence (logs/wasmer-wazero-refuse.log, re-derived at 11:50 ET) is:**
- **wazero 1.12.0 refuses u1:** `error compiling wasm binary: section memory: shared memory requested but threads feature not enabled` (u1 and probe `sh.wat`); and `tag section not supported as feature "exception-handling" is disabled` (probes `eh.wat`, `lg.wat`). A different image (no threads, no exceptions) would be needed: NOT VERIFIED.
- **wasmer 7.6.0 `--singlepass` refuses u1:** `The singlepass backend does not support the required features for the Wasm module`. **`--cranelift` does not refuse it:** the three probes (shared memory, tag, both) run rc 0, and `wasmer run --cranelift --volume <ses>:/ u1.wasm -- session exec lazy session.vs < smoke.in` compiles and starts u1 and exits **rc 74 after 0.72 s** with no output. (My earlier note that wasmer refuses u1 on every backend was wrong; I withdraw it.) That rc-74 run is not a boot to a first answer: the CLI has no hook for the record load at the read point or the session frame, which the wasmtime embedder, Node and the browser supply. Getting one needs wasmer's C API (`libwasmer.a` is in the install) and a port of the `vs-embed.c` patch: NOT RUN, John's 11:46 ET reprioritization.

**M2 (one real record through ModI's existing IR, in workerd): VERIFIED for correctness; timing only coarse.** No new IR layer (John, 11:35 ET): the IR is what `vs-aot --ir` (ModI, Java) already writes. The record is `records/eve.crypto/modinv/fn.wasm` (964 B, 33 imported funcs, 5 defined).
- **Translation (existing ModI): VERIFIED.** `vs-aot --ir` → `aot-cache/ir/5bc46bb0….vsi`, **7,592 B** (7.9× the wasm), 1,086 ms (logs/m2-ir.log). The IR's 286-opcode ISA is the one `vs-interp.c` reads.
- **The interpreter that was missing is now a 140-line JS file** (`docs/image-runner/m2/{vsi.mjs,interp.mjs}`): `vsi.mjs` is a reader of the VSI2 format (a port of `ir_read`, format only); `interp.mjs` runs the register code with `vs-interp.c`'s semantics, for the subset this record uses (control, i32 arithmetic/compare, immediates, fused branches, loads/stores, memory size/grow/fill/copy; calls to imports; anything else throws `unsupported op`). I first wrote "needs a WAT/C port, days"; the JS port took under an hour, and I withdraw that estimate: JS is allowed to be the interpreter in workerd, since only wasm *compile* is refused there.
- **Differential test against the AOT build: VERIFIED.** The record only runs inside the image (43 imports into the VS runtime), so the harness stubs every import deterministically (hash of name+args+seed) and records the call trace. Same imports, same shared memory, same imported globals; run the real wasm (workerd compiles the bundled module: AOT) and the IR interpreter on 5 entry points (`$entry`, `invoke.d0..d3`) × 4 argument sets × 60 stub seeds = **1,200 cases: 0 mismatches** in result, import-call trace (6,252 calls compared) and final memory hash. Node: `node docs/image-runner/m2/diff.mjs fn.wasm modinv.vsi`. **workerd (Worker and Durable Object, both): the same 1,200 cases, 0 mismatches** (`docs/image-runner/wd-m2/`; config port 18933). The first draft failed 480 cases on `unsupported op MSIZE`, which is the interpreter's gap being found by the test, then fixed.
- **Cost, coarse: NOT precise.** workerd's clock only advances at I/O, so its own timer rounds to ~0.08 ms steps. Reading it anyway: one `$entry` call including instantiation and stubs is ~0.08 ms AOT against ~0.18 ms IR in the Worker (about 2×) and 0.09 / 0.21 in the DO. From outside (curl wall, 1,000 and 5,000 reps of both paths per request): 230–357 ms and 1,120–1,345 ms, i.e. ~0.23–0.27 ms per AOT+IR pair. The record is almost all calls into the image, so this says nothing about compute speed; M1 stays the compute comparison.
- **What M2 does not show:** the record running against the real u1 image in workerd (the stubs stand in for it); a runtime translator in workerd (ModI is still Java: a delta whose IR is produced at deploy time can run; one arriving as raw wasm cannot be translated in workerd); ops outside the subset (i64, floats, tables, atomics, exceptions: this record has none). NOT VERIFIED.

### 2l. JIT bake-off (John 12:06 ET; cross-compile leg 12:33 ET) — 2026-12-06 12:23–13:06 ET

**Every number below was taken on a BUSY box, not a quiet one: load1 15–27 at each leg start, 0–18 foreign `wasmtime` processes** (the lane's `waitquiet.sh` gave up after 300 s; each leg's load1 is in `docs/image-runner/bake/bake-all.log`). Treat wall times as inflated and per-process figures as unable to resolve small differences; ratios inside one leg and the single-thread ns/el rows are the trustworthy part. Not re-run quiet: the box did not go quiet in the 45 minutes. Scripts and logs: `docs/image-runner/bake/` (`bake.sh` is the whole sequence under one `heavy.lock` hold; `s4run.sh`, `s4gcc.sh`, `xc_bake.py`, `embed-cold.sh`), harness sources `BakeEmit.java`, `XcMany.java`, `bake_endive.clj` beside them. Workload: core's 3,212 record `fn.wasm` (3,588,795 B), plus S4 two ways: the real `fuse_rows.vs` program compiled to one wasm (`VS_ENGINE=wasmtime bin/vs compile`, 472.8 s, 2,856,422 B; its rows are the §4 rows, identical to the linked arm on native) and a loop proxy (`b0/s/f.wat`: 1,048,576-element array `sum`, `fib(30)`; ns/el = (run with 1,000 sums − run with 1) ÷ 1.05 G, process start and compile cancel).

**Finding that changes the question: the native path's cc here is clang.wasm, not gcc.** `vs-aot`'s `cc_name()` returns `cc-wasm-boot` (R8's clang.wasm through wasmtime) when it sits beside `vs-aot`, and it does (`vs/src/engine/aot/out/cc-wasm-boot`); the host gcc is used only under `VS_HOST_CC=1` or `CC=`. Toolchain ids confirm it: modules built here land in `linux-x86_64.d79eac8d` (clang.wasm), a fresh cache with `CC=gcc` in `…174fde3f`. Both link and load: `vs-aot` ran the proxy and the S4 program from each.

**1. Where one core record goes on the native path** (one resident JVM, per record, warm; `BakeEmit.java`; JVM start and warm-up apart):

| step | per record | whole core (3,212) | log |
|---|---|---|---|
| JVM start to `main` | — | 35–106 ms, once | bake-all.log |
| warm-up (first 100 records over steady) | — | ≈ 110–150 ms, once (first 100: ModI 1.06–1.31 ms/rec, ModC 1.51 ms/rec) | |
| Endive parse | 0.34–0.52 ms | 1.1–1.7 s | |
| **ModI** (tier 0 IR) translate | mean 0.18–0.23 ms, median 0.03, p90 0.13–0.14 | 577–739 ms (2 runs), 25.4 MB IR, 0 refused | |
| **ModC** wasm→C emit | mean 0.28 ms, median 0.09, p90 0.35 | 913 ms, 0 refused | |
| ModC C write (split 8, 71.4 MB) | 0.62 ms | 2.0 s | |
| **cc on the same C**, host gcc -O2 (60-record sample, 21.5 KB C each, `XcMany` split 1) | **mean 77 ms, median 61, p90 166** | ≈ 250 s CPU extrapolated | bake-xc.log |
| cc, clang.wasm -O2, same 60 files | **mean 329 ms, median 181, p90 766** | ≈ 1,060 s CPU extrapolated | |

Split for John: JVM ≈ 0.1 s once, ModI/ModC ≈ 0.5–1.1 ms per record all-in (parse + translate/emit + write), cc 77 ms (gcc) to 329 ms (clang.wasm) per record. **cc is ≈ 70–300× the front end.** clang.wasm's per-record figure is dominated by its fixed start (a 364 MB `.cwasm` mapped and instantiated per process: 43–66 ms on a trivial file in an earlier, calmer trial); on the one big unit it matches gcc: the S4 program's cold native build (emit + cc, 4 jobs) took **35.7 s with clang.wasm and 37.4 s with gcc**. Consequence: batching many records into one cc invocation removes most of clang.wasm's gap. Larger cached-C sample (206 files, median 57 KB, 205 compiled; the 206th includes `module.h`, not stand-alone): gcc -O2 mean 464 ms / child CPU 63.7 s, -O0 278 ms / 34.3 s; clang.wasm -O2 648 ms / 113.4 s, -O0 170 ms / 27.6 s. clang.wasm -O0 is faster than gcc -O0 in CPU (27.6 vs 34.3 s).

**2. The JIT contenders on the same 3,212 records** (compile only; per-process = one `wasmtime compile` per record, which includes ≈ 18 ms of engine start on a trivial module, measured at 12:50 ET, load 15.6):

| contender | per-record compile | total cold | refused | generated code, proxy `sum` / `fib(30)` | note |
|---|---|---|---|---|---|
| (a) host gcc -O2 | 77 ms (60 sample) | ≈ 250 s CPU; 4 jobs ≈ 63 s | 0 | 0.52 ns/el / 0.73 ns/call | clang not on box |
| (b) clang.wasm -O2 | 329 ms (60 sample) | see §1 | 0 | 0.47 ns/el / 1.33 ns/call | the vs-aot default cc |
| (c) wasmtime Cranelift (speed) | CLI 24.5 ms/process (all of it ≈ process start); **in-process embedder cold: 23,612 ms / 3,017 misses = 7.8 ms/record** (re-derives §2h's 9.2) | CLI 78.7 s serial, **19.6 s on 4 jobs**; 52.2 MB cwasm | 0 | **0.45 ns/el** / 1.95 | opt-level=0: 33.3 s serial, same speed on the proxy; S4 program Cranelift compile 0.8 s |
| (d) wasmtime Winch | 8.9 ms/process | 28.6 s serial, 15.7 s on 4 jobs; 57.1 MB | 0 with exceptions OFF; **refuses `exceptions=y`** ("the wasm_exceptions feature is not supported on this compiler configuration"), so it **cannot run the S4 program** (needs exceptions; parse fails with them off) | 0.89 ns/el / 1.95 | ≈ 2× slower than Cranelift on loops |
| (e) endive-jit (`MachineFactoryCompiler`, JVM) | **6.97 ms mean, median 6.34, p90 11.85** (bytecode generation; HotSpot's own JIT of those classes is not in it) | 22.4 s compile + 1.1 s parse, wall 29.5 s | 0 | ≈ 1.9 ns/el, ≈ 1.05 ns/call (JVM) | `Instance.build` of the loop proxy took 2.1 s vs 40 ms for the trivial one: unexplained, NOT VERIFIED |
| tier 0: ModI + vs-interp | 0.2 ms translate | 0.6–0.7 s (once, resident) | 0 | **5.47 ns/el / 18.45 ns/call** | 12× / 14–25× off native |
| (b') R8 clang.wasm | see (b) | | | | clang.wasm found at `~/.cache/vs/cc-wasm` (LLVM 22.1.6, X86;WebAssembly, 106 MB) and used read-only |

Process-level legs (c)/(d) cannot separate compile from engine start on a loaded box: Winch's and Cranelift-O0's means (8.9 and 10.3 ms) fell below the 18 ms trivial-module baseline taken later, so I do not claim a Winch-vs-Cranelift compile ratio beyond "both are a few ms to tens of ms per record, an order of magnitude under gcc". The in-process embedder row (7.8 ms) is the reliable Cranelift figure.

**S4 rows per backend** (the `fuse_rows` program, ns/el median; linked arm of §4, same program on every engine; logs/bake-s4run.log, bake-s4gcc2.log):

| row | native, gcc | native, clang.wasm | Cranelift | Cranelift O0 | vs-interp | endive-jit |
|---|---|---|---|---|---|---|
| hand-loop | 0.566 | 0.538 | 1.14 | 1.73 | 25.9 | NOT RUN |
| sum-map | 1.36 | 1.47 | 1.74 | 1.87 | 33.9 | NOT RUN |
| first-filter | 340 | 423 | 385 | 441 | 7,026 | NOT RUN |
| into-xf | 353 | 449 | 458 | 479 | 7,315 | NOT RUN |

Native is the fastest by 2× on tight loops and level with Cranelift on allocation-heavy rows; the interpreter tier is 16–48× slower. Winch: refused (above). endive-jit on the whole S4 program: NOT RUN (the loop proxy only).

**3. Tiered JIT: a prototype already exists (`vs-interp --promote`, M6) and works.** On the proxy, interpreter only: 5.74 s; with `--promote 1000 --wasm s.wasm` (background `vs-aot --build` in a fresh cache, load 15): **1.68 s**. The log: "requested at 0.6 ms, the native build took 1,416.2 ms (JVM + emit + cc), swapped f1/f2 at 1,416.9 ms, hot at 0.5–6.3 ms", i.e. the hot function was identified in under 7 ms and ran interpreted until the compiled copy landed 1.4 s later (swap latency 1.41 s; the swap is one code-pointer write per vs_ref). Sketch for native vs-boot, with this lane's numbers: (1) tier 0 = ModI IR from a resident translator, all records runnable at ≈ 0.5–1 ms each (parse dominates; S4 closure 396 records ≈ 0.2–0.4 s by arithmetic, NOT measured on the closure); today's native boot already pays this tier plus the emitter JVM's start and warm-up (§2e: 432–1,411 ms), so the saving is the JVM: a native `modi` (the `VS_AOT_MODI` hook exists; no such binary is built on this box: NOT RUN) removes the JVM start and warm-up (35–106 ms and ≈ 110–150 ms in this run's resident harness; §2e's boots saw 157–352 ms and 432–1,411 ms) and their load sensitivity; (2) promotion driven by the lazy-boot walk's call counts, batching hot records into one cc call (amortizes clang.wasm's per-process 43–66 ms) and, for a cheaper middle tier, wasmtime Cranelift in-process at 7.8 ms/record — 10× cheaper than gcc, ≈ 2.1× slower than clang-built native on `hand-loop`, level on the allocation rows (385 vs 340–423 ns/el on `first-filter`); Winch is not an option for this program (no exceptions). Estimate for a promoted set of 40 hot records: cc 40 × 77 ms ≈ 3 s CPU in the background on spare cores, or 40 × 7.8 ms ≈ 0.3 s through Cranelift: ESTIMATE, NOT MEASURED end to end.

**4. Static-deployment refreeze: not prototyped as a merge; what is measured.** The box has no `wasm-merge`/`wasm-opt`/`wasm-tools` (clang.wasm's `wasm-ld` links relocatable objects, and record modules import the image's functions, so it cannot merge them). The existing `:direct` link is the static arm: the S4 table above runs the linked program. **Linked vs records-dev vs records-static: linked = records-static (VERIFIED, rows above); records-dev S4 on image records: NOT VERIFIED**, still gated on unit 1 (§4: the session arm's 5,600–12,100 ns/el rows ran over 3,128 refused core records and are not the image's cost). Cost of producing the static arm: `bin/vs compile` of the S4 program 472.8 s (busy box), whole-program Cranelift compile 0.8 s, whole-program native cold build ≈ 36 s.

**5. Cross-compile leg** (60 core records, every 54th; `xc_bake.py`; bake-xc.log):

- **Is ModC's C target-independent? Yes for the 206-file sample and `vsmod.h`, with named exceptions.** Fixed-width types only: 0 files use `size_t`, `long`, `uintptr_t`, `ptrdiff_t` or `intptr_t`; the only `sizeof` is `sizeof v` on a `void *` copied through `memcpy` to a `uint64_t` (205 files; assumes pointers ≤ 64 bit); `__asm__ volatile("")` is empty (205); no `__x86`, `__aarch64`, `__APPLE`, `__linux`, `_WIN32` (1 file has `__GNUC__ && !__clang__`, a compiler branch). Builtins: `__builtin_clz/ctz/clzll/ctzll` (205), `__atomic_*` in 41 files. libc: `setjmp.h`, `stdint.h`, `string.h`, `math.h` (`trunc` 1,367 uses, `floor`, `fabs`, `signbit`, `strchr`). Target-dependent in practice: `jmp_buf`'s layout (the header's `vs_handler` embeds it, so loader and module must share one libc), 64-bit pointers (`VSMOD_WINDOW` = 8 GiB + 64 KiB), the libc functions. Float edge cases (NaN-propagating min/max, float→int) were not compared across ISAs: NOT VERIFIED.
- **Targets this box can compile for.** The only clang is clang.wasm 22.1.6, registered targets `wasm32 wasm64 x86 x86-64`; **no AArch64** (it is the `X86;WebAssembly` build; `llvm-aarch64.wasm`, 87,087,847 B per PIN.md, is not on the box and was not rebuilt). No host clang; host gcc 14.2.0 is x86_64-linux only; no `qemu`, no aarch64 cross gcc.

| target | tool | ms/record (mean / median / p90) | objects | link / load |
|---|---|---|---|---|
| x86_64-unknown-linux-gnu | clang.wasm -O2 | 329 / 181 / 766 | 60/60, 530,384 B, ELF | **linked and loaded**: 10/10 records `gcc -shared` + `dlopen(RTLD_LAZY)` OK; whole programs built by `vs-aot` with clang.wasm run (above) |
| x86_64-unknown-linux-gnu | host gcc -O2, same C | 77 / 61 / 166 | 60/60, 537,216 B | same |
| x86_64-apple-macos11 | clang.wasm -O2 | 215 / 131 / 502 | 60/60, 405,704 B, Mach-O (`cffaedfe`) | compiled only; no Mac here, no SDK: I used 3 stub headers (`bake/xstub`: `setjmp.h` with `jmp_buf = int[48]`, `string.h`, `math.h`) with `-ffreestanding -nostdinc`, so this is codegen and timing, not a loadable build |
| x86_64-pc-windows-gnu | clang.wasm -O2 | 119 / 96 / 184 | 60/60, 432,633 B, COFF (`6486`) | compiled only, same stubs |
| **aarch64-apple-darwin** | clang.wasm | 78 / 69 / 120 (time to refusal) | **0/60** | **REFUSED**: `error: unable to create target: 'No available targets are compatible with triple "arm64-apple-macosx10.4.0"'` |
| x86_64 / aarch64-apple-darwin / aarch64-linux | `wasmtime compile --target` on the same records' `fn.wasm` | 25.2 / 20.6 / 22.2 per record (default-target baseline 25.0) | 950,592 B / 3,108,632 B / 11,955,992 B, all `.cwasm` (ELF-wrapped) | x86_64 loads under this wasmtime; aarch64 cwasm: not loadable here (no aarch64 host/qemu), NOT VERIFIED; the size gap between the two aarch64 triples is unexplained |

Reading: for the wasm→native route the cross-target cost per record is the cc column (x86 targets 100–330 ms with clang.wasm, wasmtime's Cranelift 20–25 ms of which nearly all is process start); for aarch64 the Cranelift path works today and the C path needs the aarch64 clang.wasm build.

Not done: native `modi`, endive-jit on the S4 program, a quiet-box rerun, a `wasm-merge`-style static prototype, aarch64 execution.

#### 2l-aa64. AArch64 clang.wasm (John 1:14 PM ET) — 2026-12-06 13:50–13:52 ET, load1 3.5–9.9

**No LLVM rebuild was needed.** The stored module on `r8-artifacts/llvm-wasm` (commit `270cf572da9e`) verifies against `toolchain/cc-wasm/PIN.md`: `llvm-aarch64.wasm.zst` sha256 `07fa084f…` → `llvm-aarch64.wasm` 87,087,847 B `3d268142eb913b937a0cd378106ff62991433ac70f8dc7051f1352ebf7377b7f`; `llvm-aarch64-o2.wasm.zst` `e304e86d…` → 107,402,140 B `2a371f5c…` (PIN.md lines 49–84; VERIFIED, `sha256sum`). Precompiled once with `wasmtime compile` in 17.3 s (O2, 366,506,656 B cwasm) and 15.1 s (size build, 308,472,464 B). Then the same 60 ModC C records as the cross-compile leg (`work/bake/xc/r*.c`), `-O2 -x c -c`, stub libc headers for the non-host targets:

| clang.wasm module | target | ok / 60 | ms/record mean · median · p90 | objects |
| --- | --- | --- | --- | --- |
| llvm-aarch64-o2 | aarch64-apple-darwin | 60 | **83.3** · 70.0 · 136.4 | 487,048 B, `Mach-O 64-bit arm64 object` (`cffaedfe0c000001`) |
| llvm-aarch64-o2 | aarch64-unknown-linux-gnu | 60 | 86.2 · 73.5 · 146.0 | 614,968 B |
| llvm-aarch64 (size build) | aarch64-apple-darwin | 60 | 119.2 · 91.9 · 204.0 | 487,048 B (same code) |
| llvm-x86_64-o2 (same window, reference) | x86_64-unknown-linux-gnu | 60 | 85.3 · 77.4 · 127.5 | 530,384 B |

The AArch64 module refuses x86_64 targets (`1 error generated.`), and the x86 module refuses aarch64. Each build carries one CPU target, so a release ships the module for the host's arch (PIN.md's arm64 row). Measured in the same window, arm64 and x86_64 codegen cost the same per record (83 vs 85 ms). The 329 ms in the table above was measured at load 15–27. Linking and loading the arm64 objects is NOT VERIFIED: there is no Mac on this box. John's M5 is where that would be tested. Command: `sh run-heavy.sh logs/aa64-xc.log python3 work/aa64/xc_aa64.py llvm-aarch64-o2 llvm-aarch64` (script and logs in `docs/image-runner/bake/aa64/`).

## 3. Q3 — Native code per record (S3)

**Measured in leg 1 (VERIFIED, 2026-12-05 22:20–22:27 ET, tree f030326ee71, gcc 14.2.0, 4 cc jobs, load1 2.47 at
start; logs/l1-measure-cold.log, l1-measure-warm{1,2,3}.log; detail §2):**
- **Cold, per record:** `M build 3212 modules 3588795 B · cached 172 · built 3040 · failed 0 · emit 2529 ms · cc 202075 ms
  (summed) · wall 51622 ms · jobs 4` — ~66 ms of cc a record; 3,017 record `.so` files, 54,663,976 B apparent.
- **Load from the cache (warm):** key checks 44–49 ms, `M dlopen 3212 modules` 379–440 ms, instantiate/bind 622–650 ms —
  **1.1–1.2 s** for core's whole record set.
- **Against the per-module build:** the image's own native object, cold, 253.3 s (`vs-aot --build valuescript-dev.wasm`,
  logs/l1-image-build.log; prices row native-builder-build 204 s) — paid per runner, not per release.
- **4 changed forms — measured (VERIFIED, 2026-12-06, §9, logs/pc-n4-r{1,2,3}.log):** a real 4-definition edit produced
  16 session modules; compiling only those, cold: `built 13 · cached 3 · cc 784–1,098 ms (summed) · wall 392–556 ms`,
  step 439–611 ms (1 definition: 4 modules, `cc 184–213 ms · wall 241–278 ms`).
- **Full-set cache:** 19,040 / 3,040 × 51.6 s ≈ 5.4 min on 4 jobs, and 19,040 / 3,017 × 54.7 MB ≈ 345 MB of `.so` —
  NOT VERIFIED (estimates, basis above).
- **Which engine:** not compared — the `wasmtime compile` (`.cwasm`) sample and V8's code cache were NOT RUN. The cited
  Cranelift rate (1.0–1.6 ms a record, BUILD-CUTOVER C4) is ~40–60× cheaper per record than cc at the cost of slower
  code; that trade stays an open S3 item.

The paragraphs below are the cited ground the leg's numbers sit on.

What the cited ground already fixes:

- The cache law exists and is per-content, not per-link (vs-aot's header, §0): a module's native
  artifacts are keyed by sha256(toolchain id, module sha256, names sha256 when named), and a named
  build recompiles only the files that changed — receipts: cold 254 s, after a records-only
  landing 81.3 s, after a kernel landing 25.1 s (prices.tsv). Applied per record instead of per
  linked module, the same law makes a release's native cost proportional to its changed records.
- The per-record native compile is the slow step wherever cc is the compiler: 44–205 ms a new
  record (BUILD-CUTOVER C4). An estimate, with its basis: a cold native cache for the full set at
  that range × 19,040 definitions ≈ 14–65 min single-threaded, divided by the build's jobs — the
  vs-boot `--measure` leg (2,830 core records, jobs 4) measures the real per-record rows.
- The wasmtime arm's per-record compile is Cranelift's: 1.0–1.6 ms a record (BUILD-CUTOVER C4).
  Estimate, same basis: the full set compiles in ≈ 19–30 s of one core's time at load, before
  instantiation; S3's `wasmtime compile` sample was NOT RUN, so this stays an estimate.
- The interpreter tier is the bridge for a record with no native object yet: 0.34–7.32 ms
  (median 0.87 ms) to first execution (BUILD-CUTOVER C8) — a changed record never waits for cc.
- **The cost of a release that changed 4 forms** is then, by the cache law: 4 records' compiles
  on whichever arm serves them (native: 4 × 44–205 ms of cc, or 4 × 1.0–1.6 ms of Cranelift, or
  the interpreter tier at first execution) plus the pack — against today's 968 s t-ship for the
  same change. VERIFIED as a mechanism (the fast loop loads changed records into the running dev
  image at 2–52 ms a load, §2); the priced form is leg 1's rows (top of this section).
- Cache size for the full set: ≈ 345 MB of native `.so` by leg 1's basis (top of this section) — NOT VERIFIED; the
  `.cwasm` sample's bytes per record were not measured (NOT RUN).

## 4. Q4 — The run-time cost of not linking (S4)

**Rows MEASURED (VERIFIED, 2026-12-06 09:35–10:03 ET); the steady-state image-vs-linked ratio NOT VERIFIED (gated on unit 1).**

Provenance: `bench/perfc/fuse_rows.vs` (cited by `docs/PERF-SCOREBOARD.md:12` as `valuescript@ebbdac9e7:bench/perfc/…`) was
removed from the tree by 6ab54c779e. Per the operator's 2026-12-06 09:05 ET instruction it was restored **into scratch only**:
`git show ebbdac9e7:bench/perfc/fuse_rows.vs > work/s4/fuse_rows.vs` (62 lines, self-contained; nothing written to the tree).
Two arms, the same rows (n 100,000, 5 runs a row, median ns per element):

- **Linked arm** — `VS_MAX_THREADS=1 bin/vs run work/s4/fuse_rows.vs` (the shipped linked pair), load1 2.1 at start;
  r1 was a cold first run (321 s: compile); r2/r3 1.3 s wall each. logs/s4-linked-r{1,2,3}.log.
- **Record-loaded session arm** — `vs-boot --manifest core.manifest … session exec lazy session.vs` with the rows fed as a
  session (`work/s4/fuse_rows_session.vs`: the ns line dropped), load1 2.0 at start; 186–190 s wall a run, 3,128 `X` rows
  (unit 1's refusals) every run. logs/s4-session-r{1,2,3}.log.

| row | linked, ns/el (r2 / r3) | record-loaded session, ns/el (r1 / r2 / r3) |
| --- | --- | --- |
| hand-loop | 0.566 / 0.645 | 5,938 / 5,697 / 5,729 |
| sum-map | 1.44 / 1.44 | 5,935 / 5,648 / 5,822 |
| map-filter-sum | 2.42 | 51.5 / 6.3 / 5.8 |
| count-filter-map | 11.9 | 8,373 (r3) |
| first-filter | 434 / 414 | 11,782 / 11,172 / 10,954 |
| some | 104 | 11,967 (r3) |
| take-while | 113 | 7,898 / 7,759 |
| take | 1.23 | 5,606 / 5,513 |
| closure-local | 1.51 | 29 / 4.2 |
| param-read | 1.79 | 35 / 3.7 |
| map-indexed | 2.12 | 42 / 1.6 |
| transduce | 1.51 | 8,297 / 7,916 / 8,038 |
| into-xf | 415 / 424 | 12,102 / 11,478 |
| reduce-max | 1.13 | 8,483 |

What it shows, plainly: rows that call the session-defined fn `f` run 10³–10⁴× slower in the session arm, every one at
6.69 allocs/el (a boxed call per element); rows built only from inline anonymous fns land within 1–30× (1.6–51 ns/el).
**This is not the image's steady-state cost.** The session arm runs dev-session exec-mode records (the session's
`f` behind a Var, INLINER off, a lazily compiled exec module) over a core whose own records refuse at load (3,128 of
3,212), so its core calls go to the image's linked core. A valid comparison needs unit 1 (the image takes its records)
and the rows compiled as image records rather than session forms; that is unit 8's bar (§11).

## 5. Q5 — The image file (S5)

*Operator change 2026-12-05 21:55/21:56 ET: the image format is a jar (header note). The `.vsi` draft is
superseded by the jar layout below (leg 2).*

**Leg 2 — the image as a jar (VERIFIED, 2026-12-05 22:30–22:47 ET; tree a201b428e89; load1 1.6–2.7 at every
start; logs under `~/workspace/image-runner-spike/logs/l2-*.log`; outputs in `work/`, never the tree).**

*What the tree already has (cited, read here):*
- **The jar writer/reader:** `src/vs/toolchain/build_jar.vs` (ns `vs.toolchain.build-jar`, CLI `toolchain/build-jar.vs`):
  a deterministic **STORE-only** zip — entries sorted by name, DOS time/date 0, no extra fields or comment, so two
  packs of the same inputs are byte-identical (its ns doc) — `zip-store` to write, `jar-entries` (a central-directory
  walk that refuses a non-STORE entry) to read.
- **The metadata file our jars carry:** `META-INF/vs/caps.edn`, an EDN map `{:vs/manifest 1 :label … :caps {sister
  #{cap…}} :namespaces … :aggregate-world … :analyzers …}` (`caps-manifest`), the lockfile's proven capabilities. A leg
  rides beside it as `<sister>/<ns>.<sister>.leg` (`leg-entry-name`).
- **The `java -jar` entry:** `vs dist jvm` (docs/release/DISTRIBUTION.md "jvm", steps 3–5): build-jar packs the leg jar;
  `clojure -M:endive-uber <leg.jar> <out.jar>` (`src/hosts/jvm/src/vs/host/endive_uber.clj`) adds the AOT-compiled
  runner, Clojure, Endive and ASM and writes **`Main-Class: vs.host.endive_app`**; `java -jar` runs
  `vs.host.endive-app/-main` → `vs.host.endive-jit/run-jar` on its own jar: `jar-leg` reads `META-INF/vs/caps.edn`,
  picks the leg, grants world ∩ policy, JIT-compiles the module through Endive and runs `_start` under WASI preview1.

*The image jar (spike writer/reader: `docs/image-runner/image_jar.vs`, `.vs` only, over `vs.toolchain.build-jar`;
compiled once by `bin/vs compile` in 69.8 s, logs/l2-tool-compile.log; run precompiled under wasmtime 45.0.1):*

```
META-INF/vs/caps.edn          the existing metadata file, caps-manifest shape, plus one key:
                              :image {:manifest "META-INF/vs/image.manifest" :symtab "META-INF/vs/image.symtab"
                                      :records <n> :modules <n>}
META-INF/vs/image.manifest    vs-boot's manifest, one module a line `<entry> <fn|form> <name>`, load order
META-INF/vs/image.symtab      the image's symbol table (the runner's --symtab)
vs/vs.image.vs.leg            the image itself (valuescript-dev.wasm) as the jar's `vs` leg — the entry name
                              endive-jit's jar-leg looks up, and the bytes vs-aot keys the image's native object by
records/<ns>/<name>/record    each record's own provenance file, byte-for-byte the tree's
records/<ns>/<name>/<m>.wasm  each record module, entry name = its tree path
```
STORE (no compression), sorted, reproducible. Compression choice: STORE keeps every entry's bytes contiguous at
`local-header offset + 30 + name length`, so a runner can mmap the jar and hand a record's bytes to the key / the
emitter without inflating; deflate would shrink the 3.6 MB of record modules but cost an inflate per record at boot
and per key check — the boot rows below show the key check is the warm boot's only per-record read (51–58 ms for
3,212 modules), so STORE is the boot-cost choice.

| step (core.vs: 2,830 records, 3,212 modules) | command | result line (quoted) | log |
| --- | --- | --- | --- |
| write, with the image leg (3 runs) | `image_jar write <tree> core.manifest valuescript-dev.symtab image-core.jar valuescript-dev.wasm` | `entries 6046 · records 2830 · modules 3212 · bytes 28996420 · read 331–376 ms · pack 25947–26315 ms · write 34–63 ms · total 26312–26754 ms`; three packs byte-identical (sha256 8c6c3ece4ef8…); `unzip -t`: no errors | l2-write-r{1,2,3}.log |
| write, records only (no leg) | same, no 5th argument | `entries 6045 · bytes 8310533 · read 331 ms · pack 6983 ms · write 11 ms · total 7325 ms` | l2-write-noleg.log |
| read back (3 runs) | `image_jar read image-core.jar` | `entries 6046 · manifest modules 3212 · missing 0 · file read 238–266 ms · central dir + entries 561–584 ms · total 799–850 ms` | l2-read-r{1,2,3}.log |
| verify (each module's sha256 against its record line) | `image_jar verify` | `3212 modules · sha mismatches 0 · total 840 ms` | l2-verify.log |
| extract (the C runner's stand-in) | `image_jar extract image-core.jar x1/` | `6046 entries · read + walk 803 ms · write 614 ms · total 1417 ms`; `diff -rq` against the tree's records: 0 differing files | l2-extract.log |
| **update by re-pack**, 1 and 4 records (3 runs each) | `image_jar rewrite <jar> <out> <entry> <file>…` | 1: `total 26572–26881 ms`; 4: `total 26552–27852 ms` (pack 25.7–27.0 s of it) | l2-rewrite{1,4}-r{1,2,3}.log |
| **update by append**, 1 and 4 records (3 runs each) | `image_jar append <jar> <entry> <file>…` | 1: `appended 533811 bytes · read + cd 365–395 ms · build 109–117 ms · write 0–2 ms · total 474–508 ms`; 4: `appended 536849 bytes · total 489–507 ms`; the appended jar passes `unzip -t` and `verify` (`sha mismatches 0`); three more appends on one jar: 474–502 ms each, +536,849 B each | l2-append{1,4}-r{1,2,3}.log, l2-verify-ap4.log |

What it settles:
- **"An image updated in seconds" — VERIFIED, on the append path: 0.47–0.51 s to replace 1 or 4 records** in a
  29 MB image jar (0.6 s wall with wasmtime's start). The zip's own update rule does it: the changed entries are
  appended after the old bytes with a new central directory, and the old copies stay as dead space; every reader
  (unzip, the spike reader, `java.util.zip`) takes the last central directory. Its cost: each append adds a whole
  central directory (~530 KB for 6,046 entries), so an image accumulates dead bytes until a freeze re-packs it.
- **The re-pack is not seconds-fast in `.vs` today: 26–28 s**, every run, independent of how many records changed —
  `pack` is 97 % of it, and it is the CRC-32 over every entry's bytes in `.vs` (`build_jar.vs` `crc32`, a byte loop):
  ~1.1 MB/s (29.0 MB in 26 s; 8.3 MB in 7.0 s without the leg). The freeze (a release) is the place to pay it; caching
  each entry's CRC beside its sha (the record line already holds the sha) would make a re-pack a copy. Estimate, with
  that basis: a re-pack with cached CRCs ≈ read + write ≈ 0.4 s — NOT VERIFIED.
- **Read-back is under a second (0.80–0.85 s)** for the whole image, and verifying every module against its provenance
  line adds nothing measurable (840 ms total) — the freeze's provenance gate is cheap at this size.

*Can the C launcher boot from records inside the jar today?* **No — VERIFIED.** `rg -i 'zip|central dir|PK sig'` over
`vs-boot.c`, `vs-embed-native.c`, `vs-load.c`, `vs-aot.c`, `vs.c` finds no zip reader (the only `jar` in them is
vs-aot's Endive jar, `--jar`). Measured instead, **extract + boot** (l2-boot-extracted-r{1,2,3}.log, load1 1.95): from
the extracted jar, `vs-boot --symtab META-INF/vs/image.symtab --manifest META-INF/vs/image.manifest … vs/vs.image.vs.leg
session exec lazy session.vs` with **no `--so`**: vs-aot keyed the leg's bytes and hit the image's cached native object
(`toolchain 47–172 ms`), `M build … cached 3212`, `M dlopen … wall 337–415 ms`, `B 0 3212 84 241490–260549 0 0
manifest-loaded`, `R 1 0 44650560 26108 1 0 3`, **1.0–1.2 s wall** — identical rows to leg 1's tree-path boot, so the
jar carries everything the C runner needs. Extract (1.4 s) + boot (1.0 s) ≈ 2.4 s is today's jar boot. What a direct
read needs (NOT VERIFIED, an estimate with its basis): the jar is STORE, so a C reader walks the end-of-central-directory
and 6,046 central rows (pure pointer arithmetic over an mmap) and passes each record's in-place bytes to the key
check it already does; the native objects themselves stay in vs-aot's cache (dlopen needs a file — a per-platform `.so`
inside the jar would need extraction or `memfd_create`), so the warm boot should approach leg 1's 1.0 s. That reader is
a runner unit (C, src/engine/aot/), not built here.

*Can `java -jar` (Endive on the JVM) run the image jar?* **It reads it — VERIFIED; it does not run it — VERIFIED
refusal.** endive-jit (`run-jar`, the same function `java -jar` calls) on `image-core.jar`, twice
(l2-endive-jit-r{1,2}.log, load1 1.6–1.9, 5.8–6.6 s wall each): `endive-jit: instantiation refused: image:core leg :vs
imports wasi:cli/environment, grant has []` — it parsed `META-INF/vs/caps.edn`, found the `vs` leg, parsed the 20 MB
image and refused at THE GRANT because this spike's caps.edn carries no proven set (no `build-proof` run). Not run: the
uber-jar build (`clojure -M:endive-uber`) and a proven-caps jar, so the Endive JIT boot of the dev image is NOT
VERIFIED. Two environment facts on the way: the tree's `:endive-jit` alias passes `-XX:AOTCache=…`, which JDK 21.0.13
refuses (`Unrecognized VM option 'AOTCache=…'`, l2-endive-jit.log) — the run used the same deps through `clojure -Sdeps`
without the JVM options; and **the JVM side has no record loader**: `rg -l 'vs\.load|load\.module|vs_load'
src/hosts/jvm` → 0 files, so `java -jar` can only ever run the jar's one leg — a linked module — never the image's
records, until a JVM embedder of the dynamic-link ABI exists (ABI §10's browser gap has a JVM twin).

*How the leg-1 blocker limits every jar result:* the boot from the jar answers `3` from the image's own linked core;
3,128 of the 3,212 records still refuse at load (`UNRESOLVED!l.…`), because the image exports neither
`ThreadUnsafeLoadScratch` nor `vs.load.intern` (§2). The jar's write, read, verify, update and extract numbers stand on
their own; "boot into the records in that jar" is NOT VERIFIED on either launcher until that export unit lands.

**Six backends: one shared loader, thin adapters, measured boot (2026-12-06 10:00–10:30 ET).**

*The contract, around six backends* (operator, 2026-12-06 09:55 ET). An image jar is loaded the same way everywhere; what
differs is only how bytes are read and how a wasm module is compiled and instantiated. So:

- **One shared loader, in `.vs`** (a new `src/vs/image/load.vs`-shaped namespace; today its pieces exist in C and spike
  wrappers): (1) read `META-INF/vs/caps.edn` and check `:image` (and `:runner-abi`, records digest, base sha once written);
  (2) resolve base + delta — a delta jar's entries win, a delta naming another base is refused (`image_jar overlay`,
  VERIFIED §9); (3) walk `META-INF/vs/image.manifest` in order; (4) parse the symtab (`VSYMSEAL`/`VSYM`, kind 5 leg rows →
  `f<fi>`, kind 3 function rows); (5) fill each record's imports by class — `env.memory` → the image memory; `h.* k.* r.* u.*`
  and `c.*` → an image export or a leg/function row's `f<fi>`; `l.*` leaf globals → `vs.load.intern` (absent today, so
  refused); anything else a stub; (6) the bind census (memory · export · leg-row · stub · refused, plus parse refusals)
  and the refusal list, printed the same on every backend.
- **Each backend is an adapter with five calls:** `entry-bytes(name)` (read a jar entry — in place from a STORE mmap, or a
  file from the extracted tree), `compile(bytes)`, `instantiate(module, imports)`, `export(instance, name)`,
  `refuse(module, import, reason)`. Nothing else is backend-specific.
- **Why wasmtime means the C API, not the CLI:** `wasmtime run --preload` links named modules but cannot fill a shared
  import class (every record's `l.*`/`h.*` resolved against one image instance's exports and a symtab); the wasmtime
  backend is therefore the C runner embedding the wasmtime C API (`src/term/hosts/c/vs-embed`).

| # | backend | what exists in the tree | what its adapter needs | measured here |
| --- | --- | --- | --- | --- |
| 1 | native TeaVM/endive AOT (`vs` → vs-boot) | `src/engine/aot/vs-boot.c` (manifest walk, `measure_bind` census), `vs-embed-native.c` (`read_symtab`, `leg_index`, `img_find`), vs-aot cache law | an in-jar STORE reader (unit 6); today reads the tree or an extracted jar | yes: tree, extracted jar, extracted jar + delta overlay |
| 2 | JVM endive (`java -jar`) | `src/hosts/jvm` endive-jit `run-jar` (one leg only; no record loader — `rg -l 'vs\.load' src/hosts/jvm` → 0) | the five calls over `java.util.zip.ZipFile` + endive `Parser`/`Instance`; spike: `docs/image-runner/endive_records.clj` | yes: jar, jar + delta jar, tree, tree + overlay |
| 3 | wasmtime (C API) | `src/term/hosts/c/vs-embed` (wasmtime C API embedder, used by `toolchain/fast-loop`; loads on request, no manifest walk) | the manifest walk + census over its existing linker | **NOT RUN** — needs the manifest-walk adapter written in C (> 30 min); not cheap |
| 4 | Node | `src/term/hosts/node/vs-load-node.mjs` (Worker + node:wasi, `readLegs`; loads on request, no manifest walk) | the five calls over `WebAssembly.compile/instantiate`; spike: `docs/image-runner/node_records.mjs` | yes: jar (in place), jar + delta jar, tree, tree + overlay |
| 5 | browser | none for records (ABI §10's browser gap); Chrome is on the box | the Node adapter's calls behind `fetch` + a page harness + a headless driver | **NOT RUN** — no page harness or driver exists; writing one is a unit, not a measurement |
| 6 | any other wasm runner | none (no wasmer/wasmedge/iwasm installed) | the five calls in that runner's embedding API | **NOT RUN** — no runner on the box; installing one needs a report first (no apt installs) |

*Boot times, core manifest (3,212 record modules) to first answer.* Baseline first (today's linked pair, warm runs, load1
2–4, logs/base-*-r{1..6}.log): **`vs -e '(+ 1 2)'` 34–65 ms native, 33–43 ms wasmtime; REPL start → answer 327–406 ms
native, 460–622 ms wasmtime.** (First-run costs are cache builds, not boots: `-e` native 123 s building the fast evaluator;
REPL 127 s and wasmtime REPL 105 s. A REPL build left running from those runs — `vs` → vs-aot → cc-wasm-boot + 7 clang
instances under wasmtime — was found at 10:18 ET driving load1 to 45 and available RAM to 3.1 GB; it was this spike's own
process tree and was stopped.)

| backend | layout | boot to answer / to bound, ms (3 runs) | RSS | census (modules with a refused import · parse refused) | vs baseline | tag |
| --- | --- | --- | --- | --- | --- | --- |
| native vs-boot | tree (`vs/records`) | **1,059 / 1,060** to `R … 3` (r1 3,959 cold page cache) | 127 MB | 3,128 · 0 | 16–31× `-e`; 2.6–3.2× REPL | VERIFIED (nb-tree-r*.log, load1 3.1–3.2) |
| native vs-boot | extracted jar (`work/ex-core`) | **937–988** to `R … 3` | 127 MB | 3,128 · 0 | 14–29× `-e`; 2.3–3.0× REPL | VERIFIED (nb-ex-core-r*.log, load1 3.6) |
| native vs-boot | extracted jar + delta overlay | **997–1,381** (r1 1,381 cold) to `R … 3` | 127 MB | (same rows; 2 replaced) | 15–40× `-e` | VERIFIED (nb-ex-core-dl-r*.log, load1 4.1) |
| native vs-boot | jar in place | NOT BUILT (no C zip reader, unit 6) | — | — | — | NOT RUN |
| Node 24.22 | jar in place (STORE offsets) | **688–697** bound (read 31–45 · walk 3 · image 91–100 · records 543–554) | 182–188 MB | 3,128 · 0 | 11–21× `-e`; 1.1–2.1× REPL | VERIFIED (node-jar-r*.log, load1 3.6–3.8) |
| Node 24.22 | jar + delta jar (delta wins) | **675–719** bound | 186–189 MB | 3,127 · 0 | — | VERIFIED (node-jardl-r*.log) |
| Node 24.22 | extracted tree | **655–676** bound | 173–174 MB | 3,128 · 0 | — | VERIFIED (node-tree-r*.log) |
| Node 24.22 | extracted tree + delta overlay | **605–674** bound | 163–175 MB | 3,127 · 0 | — | VERIFIED (node-treedl-r*.log, load1 2.9) |
| Node 24.22 | jar, then `_start` session | `_start` reached the session's eval and returned in 329 ms (895 ms since launch), but stopped at the session's `_vshost delta d1.rec` request — the spike does not serve the host load protocol (`vs-load-node.mjs` does) | — | — | — | first answer NOT VERIFIED (node-start-r1.log) |
| JVM endive 1.2.0 (interpreter, `-Xmx3g`) | jar (`ZipFile`) | **7,383–7,470** bound (read 138–168 · walk 14–16 · image parse+instantiate 5,327–5,544 · records 1,687–1,944); JVM wall 8.2–9.6 s | VmHWM 1.77–2.15 GB | 3,119 · **9** | 110–220× `-e`; 12–23× REPL | VERIFIED (ej-core-r1.log, ej-jar-r{2,3}.log, load1 2.6–3.8) |
| JVM endive | jar + delta jar | **7,007–7,193** bound | 1.99–2.17 GB | 3,118 · 9 | — | VERIFIED (ej-jardl-r*.log) |
| JVM endive | extracted tree | **7,037–8,661** bound | 2.02–2.10 GB | 3,119 · 9 | — | VERIFIED (ej-tree-r*.log) |
| JVM endive | extracted tree + delta overlay | **7,034–7,505** bound | 1.92–2.53 GB | 3,118 · 9 | — | VERIFIED (ej-treedl-r*.log) |
| JVM endive | jar, then `_start` session | `_start` trapped after 1,166 ms: `Index 7 out of bounds for length 0` | 2.04 GB | — | — | first answer NOT VERIFIED (ej-first-r1.log) |
| wasmtime C API · browser · other | — | NOT RUN (reasons in the backend table) | — | — | — | NOT RUN |

Native and Node stop at different points: vs-boot's figure includes the session's first answer, Node's and the JVM's
stop when every record is bound and instantiated (`_start` not run), so for those two the figure is a lower bound on
"to first answer".

What the table settles:
- **The record boot is not yet at the `-e` mark on any backend.** Today's `-e` answers in 33–65 ms from a linked pair with
  a fast evaluator; the fastest record boot here is Node's 0.61–0.72 s to bound, the native one 0.94–1.06 s to answer.
  Per-record bind/instantiate is the cost: Node spends 494–567 ms of its total on 3,212 `WebAssembly.compile` +
  instantiate calls (≈ 0.16 ms a record); native's warm boot is dominated by dlopen of the cached objects (§2: 337–415 ms)
  plus the bind. A boot matching the REPL (327–622 ms) is within reach on Node already and on native with an in-jar
  reader and fewer, larger objects; matching `-e` needs a boot that does not bind 3,212 modules up front (lazy bind at
  first call, or a per-image snapshot of the bound state — §5's embedder unit). Estimate, NOT VERIFIED.
- **The jar layout costs nothing on Node**: reading entries in place from the STORE jar (31–45 ms) and from a tree
  (13–20 ms read + 23–40 ms walk) come out the same within noise; a delta jar adds 0–20 ms. On native the extracted jar
  boots as fast as the tree (937–988 vs 1,059–1,060 ms).
- **JVM endive is 7–9× slower than native and about 2 GB resident**: 71–75 % of its time is parsing and instantiating
  the 20 MB image on endive's interpreter (5.3–6.1 s). The JIT path (`endive-jit`, ModC) or an AOT-compiled image class
  is the lever; not measured here. It also refuses to parse 9 records the other two accept
  (`records/vs.core/-hostless-wall/fn.wasm: section size mismatch … malformed UTF-8 encoding` first) — endive's parser
  is stricter on names than vs-boot and V8; a finding for the record emitter or for endive, not yet bisected.
- **The census is the contract's proof of sameness**: native and Node agree exactly (3,128 modules with a refused import;
  delta: 3,127); the JVM agrees once its 9 parse refusals are subtracted. Every backend is capped by unit 1.
- The JVM spike needs the `clojure -Sdeps` launch (the tree alias's `-XX:AOTCache` is refused by JDK 21, §5 above).
  An earlier JVM run was OOM-killed (rc 137) while the stray REPL build above held the box at load1 45; with the box
  quiet and `-Xmx3g` every JVM run after that completed.

**Can a running image's memory be frozen and restored? No — not as this format, and the docs say
why.** A live slab holds the tally's holder counts and the retire queue under the current epoch
(`docs/memory-model.md` §THE TALLY), reader pins on the epoch ring, per-thread `ThreadUnsafe…`
scratch that rule 12 forbids treating as content (it "holds no value and is never reachable from
one"), and host state no wasm bytes name (the embedder's fd table, the bridge's child processes,
thread stores). A snapshot is therefore an embedder act — a named import group of the second kind,
done by the embedder (CLAUDE.md "Host capabilities"; the brief's §2.5) — and its first blocker is
already measured: the image carries 7 active data segments, two of them mutated by the running
session, so a second instance instantiated over a live memory resets two live words (ABI §5, §10a).
The image jar freezes *code and provenance*; a warm-start snapshot is a separate unit with its own
contract, priced in §11 if the recommendation is a go.

## 6. Q6 — What releasing becomes

A release = **a per-change update to the image**: the edit names the definitions it changed; their records
(already written by the harvest, the fast loop's own step) are appended to the image jar, only those records are
compiled to native code, and the runner boots warm from the updated jar to run the image's own tests. There is no
whole-tree records check in that path — provenance is checked for the named definitions. Packing the whole tree is a
one-time act (the initial freeze; 77.3 s measured, §5), not a release leg. The by-form build's checks do not
disappear; they move to the artifact they actually bind:

| today's check (owner) | binds | under an image release |
| --- | --- | --- |
| the provenance rule — each record valid while its span, stamps, layout family and minter are unchanged (`docs/procedure.md` §1.3, run by the records check) | the record set | **per change**: the update refuses a named definition whose record is stale against its span (the same rule, applied to the changed definitions only); the whole-tree check runs at the initial freeze (this branch's tree read stale 4 at the earlier seat, §1 — a refused freeze, cured by the harvest, never by a link) |
| the artifact freshness check — the thirteen corpus files read by definition against the records the pair was linked from (CLAUDE.md) | the pair | becomes a check of the image against its records: the frozen image's index names every record's span sha, so freshness is the pack-time verification itself; the corpus-files list survives as the definition of what a *compiler* change is (it forces a runner-class release, §8) |
| the link's own checks — dropdel --verify (no dropped member reachable), the arm check (every name sent to a `u.f<n>` dispatcher has exactly one arm), the core's walk with no coarse fallback, both seals verified (`docs/procedure.md` §3) | the linked module | the seals and the symtab move **into the image** (they are its sidecars); dropdel and the arm check bind the *link*, so they run when a module is linked from the image (Q7's deploy leg), not at freeze; what replaces them at freeze is the bind census (S2: every record's imports tallied by resolution class against the runner — a record nothing can bind is a refused freeze, the image form of an unresolved callee) |
| the speed gate (byform-land's, over the shipped pair) | the pair | runs on the runner at runner releases; at an image release the equivalent is S4's suite: the image booted from records against the frozen image's own previous release, ratios named per benchmark |
| the gate battery (tier 2: WASI-only imports, the ABI, the import layers) | the shipped artifacts | WASI-only binds the *runner and the base module* (an image's records import legs, never WASI — ABI §2 — so the contract flips: the battery checks the runner's imports and that every record's imports are in the ABI's classes); the import layers bind the base module the runner ships |

What an image update does **not** need: the linkstream laid out for a link, the template built from the
records, the link, the land, the nine installed files, or a dev image linked beside the pair — the
image *is* the dev image's content, unpacked. S1's table (§9) prices each.

## 7. Q7 — Cloudflare and the browser (S6)

*2026-12-06 update: the browser record loader is backend 5 of §5's six; NOT RUN — Chrome is on the box but no page harness or headless driver exists, and writing one is a unit, not a measurement. Node (backend 4, the same `WebAssembly` API) binds the core manifest in 0.61–0.72 s, the nearest measured proxy.*

*workerd M0 — does workerd refuse runtime compile? MEASURED 2026-12-06 11:12 ET (workerd 2026-12-03, the lane's install; `work/wd/m0/`; VERIFIED):*

| where | `new WebAssembly.Module(bytes)` / `compile` / `instantiate(bytes)` | `new Function` / `eval` | instantiate a bundled wasm module | `WebAssembly.validate` |
| --- | --- | --- | --- | --- |
| request handler (Worker `fetch`) | **refused**: "Wasm code generation disallowed by embedder" | **refused**: "Code generation from strings disallowed for this context" | allowed, 4 ms | allowed |
| Durable Object `fetch` | **refused** (same message) | — | allowed | — |
| **module top level (isolate startup)** | **allowed** (`42`) | **allowed** | allowed | — |

So DESIGN.md:12's "no runtime compile" holds in request and DO handlers, which is where a delta arrives. But **startup may compile bytes that are already in the bundle** (a `data` module). That opens one more option besides the four in DESIGN §3: ship the delta records as bundle `data` modules and compile them at isolate start. That still needs a redeploy for each delta, so it's not "delta without rebuilding the bundle". It does avoid re-linking. Production Cloudflare's startup policy may differ from local workerd: NOT VERIFIED.
The IR question is settled by `work/ir-archaeology.md` §0 and §3: VS's IR (`src/vs/ir.vs`) is a tree IR that was never meant to be interpreted. The register-bytecode candidate is ModI over a record's `fn.wasm` (`emit-c/spike/modc/ModI.java`, `aot/vs-interp.c`), and it is native-only today. M1 (hand-written WAT: AOT vs br_table register loop vs call_indirect closure tree) is next.

*workerd M1: the two no-compile dispatch shapes against AOT, hand-written WAT (2026-12-06 11:17–11:18 ET, load1 1.7; VERIFIED). Files in `docs/image-runner/wd-m1/`.*
The three modules are bundled `wasm` modules, so nothing is compiled at run time:
- **aot.wasm** (125 B): fib and the sum loop as plain wasm.
- **reg.wasm** (456 B), register bytecode:
  - 4-word instructions with the destination first;
  - 8 i32 registers per 32 B frame in linear memory;
  - one `br_table` dispatch loop;
  - CALL recurses into the loop on the wasm stack (ModI's shape, without its superinstructions).
- **clo.wasm** (422 B), closure tree:
  - 16 B nodes, each `[handler, a, b, c]`;
  - each node runs by `call_indirect` to one of 10 precompiled handlers, `(node, fp) → i32`;
  - generic nodes, no specialization.

Every run is answer-checked: fib(30) = 832040 over 2,692,537 calls; sum = 536346624 over 2^20 elements. Each figure below is the median of 5 requests, with the ping wall subtracted.
In this workerd, `performance.now()` inside the handler agreed with the outside wall to within 1 ms.

| shape | fib, ns/call: Worker / DO / Node 24 | sum, ns/el: Worker / DO / Node 24 | vs AOT (Worker, fib / sum) |
| --- | --- | --- | --- |
| AOT (bundled) | 1.02 / 0.96 / 1.16 | 0.62 / 0.52 / 0.40 | 1× |
| register bytecode (`br_table`) | 7.40 / 7.59 / 6.10 | 7.35 / 8.25 / 5.80 | **7.3× / 12×** |
| closure tree (`call_indirect`) | 24.4 / 25.2 / 23.0 | 37.7 / 37.5 / 32.3 | **24× / 61×** |

Startup and memory:
- workerd first answer: 82 ms from spawn. The DO's first answer took 2.4 ms after that.
- workerd process VmHWM: 77 MB after start, 83 MB at the end, with all three modules at 8 MiB linear memory each. That is the whole process; it is not an isolate heap figure.

Closure compilation, the tradeoffs:
- In this naive form it is 3–5× slower than the register loop. Each node costs a `call_indirect` plus a wasm call frame. The sum's inner loop runs about 7 nodes per element, and fib about 9 per call.
- Where it can win: specialized nodes (`add(get, const)` as one handler), superinstruction fusion, and handlers that keep values in wasm locals rather than frame memory. The register loop's version of the same fusion is ModI's own (STATUS.md:1660–1700, cited in `work/ir-archaeology.md` §3.1).
- The register loop's dispatch costs about 1 ns per instruction here: the sum loop is 6 instructions/element at 7.35 ns.
- Either shape has to be built from a record's wasm at run time by a translator running in-module. The translator is ModI (Java), so it would need porting or a TeaVM build to wasm. None exists (`work/ir-archaeology.md` §3.1).
- Endive's own stack interpreter is about 13× its AOT on the JVM (archaeology §3.2). An endive-on-TeaVM interpreter running in workerd: NOT RUN (no wasm build of endive's interpreter on the box).
- M2 (one real record translated with ModI and run in this loop) is next.

**Leg 3 (S6), 2026-12-05 22:49–22:56 ET, tree 5143e6f5847, load1 1.3–2.8 at every start; logs
`~/workspace/image-runner-spike/logs/l3-*.log`; outputs in `work/`, never the tree.**

*workerd, re-installed on the re-seated box (VERIFIED):* `npm install --save-exact workerd@1.20261203.1` into
`~/workspace/image-runner-spike/tools/` (rc 0, 1 s, 155 MB; logs/l3-workerd-install.log) — `workerd --version` →
`workerd 2026-12-03`. The tree's own driver pins another: `test/hosts/hostlib.py` `WORKERD_VERSION = "1.20261012.1"`,
installed by the driver itself into `~/.cache/vs-hosts/workerd` (`workerd 2026-10-12`, installed during the driver run
below). The report's "workerd 2026-12-03" is the lane's scratch install; the tree's tested pin is 2026-10-12. Both ran.

*The deploy module, today's route (VERIFIED):* `scripts/build-cf-worker test/hosts/progs/ring_hello.vs work/cf`
(`VS_ENGINE=wasmtime`): `build-cf-worker: …/work/cf/program.wasm 4407113 bytes` — **cold 102.4 s** (first compile on
this box: the program's compile plus the core's derived templates, `LINK-TEMPLATE valuescript-core+rx+lib.wasm`;
logs/l3-cf-build.log), **warm 5.0 s** with the same bytes out (`cmp`: identical; logs/l3-cf-build-warm.log). Note what
this link reads: the program's stream over **the shipped core** (`valuescript-core.wasm` + `valuescript-core.modules`,
`scripts/vs-wasm-leg` §core-modules) — not the records tree. A deploy module is already one link of the program over a
frozen core artifact; it needs no harvest and no pair link.

*End to end under workerd (VERIFIED):*
- The tree's driver, `python3 test/hosts/workerd/worker_test.py` (workerd 2026-10-12, the tree's pin): `HOST-TEST:
  workerd checks=16 pass=16 fail=0` — GET /x → 200 `hi /x`, 100 requests on one live instance (`x-instantiations` 1,
  `x-count` 100), binary and non-ASCII POSTs byte for byte, a trap answered 500 and the next request on a fresh program;
  wall 91.1 s including the driver's own rebuild of the bundle and its one-time workerd install
  (logs/l3-workerd-e2e.log, load1 2.57).
- The same bundle under the lane's workerd 2026-12-03 (`work/wd-e2e.sh`, a host wrapper over `hostlib.capnp`; 3 runs,
  load1 2.42–2.46, logs/l3-wd-tools-r{1,2,3}.log): `FIRST-ANSWER body=[hi /x] ms_from_spawn=264–288` (workerd's start
  plus V8's compile of the 4.4 MB module plus the first request), `100-REQUESTS ms=742–797` (one curl process a
  request), `x-instantiations: 1`.

*The link from the frozen image's records (the probe-pair route) — RUN 2026-12-05 23:02–23:34 ET under the operator's
narrow permission* (John, 22:58 ET: "Allow byform-link into scratch only, no land."; probe pair into
`work/` only, never byform-land, nothing installed, nothing committed). The route is `vs-build build <tree> --link <work>`
(`toolchain/vs-build.vs` `build`): plan + records check, kernel/corpus legs, check, linkstream, then
`toolchain/byform-link` (vs-build.vs:791); it stops before `--land` (vs-build.vs:795). Tree 3e64284e037; native host
`src/engine/aot/out/vs-aot` (built this seat); wasmtime 45; OpenJDK 21.0.13.1. Each step under heavy.lock (run-heavy.sh),
logs under `logs/`.

| step | command (abridged) | load1 at start | wall | result line | |
|---|---|---|---|---|---|
| full-set image jar pack | `ij.sh pack-tree vs work/records.list work/image-records.jar` (ZIP64; spike tool `docs/image-runner/image_jar.vs`) | 2.01 | **77.3 s** (read 4.3 s · CRC+pack 72.7 s · write 0.17 s) | `entries 110905 · bytes 85466845`; `unzip -tq` → No errors | VERIFIED (logs/lr-pack-tree.log) |
| extract into scratch tree | `git worktree add work/linktree HEAD`, `rm -rf records`, `ij.sh extract-tree work/image-records.jar work/linktree` | 2.02 | **5.1 s** | `110905 entries (zip64 true)`; `diff -rq records vs/records` → clean | VERIFIED (logs/lr-extract-tree.log) |
| compile vs-build | `VS_ENGINE=wasmtime bin/vs compile toolchain/vs-build.vs -o work/vs-build.wasm` | 2.02 | 127.2 s | 6,464,780 B, rc 0 | VERIFIED (logs/lr-vsbuild-compile.log) |
| plan | `vs-aot --host --inherit-env --dir /::/ work/vs-build.wasm build work/linktree --plan` | 3.53 | 158.6 s (72.1 s of it vs-aot's one-time native build of vs-build.wasm, 1,301 C files) | `stale set: 0 records in 0 files` | VERIFIED (logs/lr-plan.log) |
| link, run 1 | `… build work/linktree --link work/link`, `timeout 720` | 2.99 | **720.0 s — STOPPED at the 2× probe-pair cap** | last line `kernel ports and corpus harvest side by side (jobs 8)` | VERIFIED (logs/lr-link.log) |
| link, run 2 | same | 5.44 | vs-build killed at the 720 s cap (23:32:18 ET); its byform-link child ran on to `BYFORM-LINK DONE` 23:34:21 ET → **843 s end to end** | below | VERIFIED (logs/lr-link2.log, work/link/link/byform-link.log) |

Run 1, investigated: `kernel-leg` (vs-build.vs:620–621) compiles `toolchain/kernel-encode.vs` into `<tree>/.work/vs-build/ke.wasm`
**whenever ke.wasm is absent, even with zero stale kernel ports** — 23:09:23 → 23:18 ET (~8.5 min, ke.log `U 25`) on a stale
set of 0, then the cap. A producer defect in vs-build (the compile should be skipped when the port list is empty), NOT
fixed here (measure, don't land). ke.wasm being present, run 2 skipped it.

Run 2, stage by stage (stamps from the log lines, ET): vs-build start + records check `stale set: 0` 23:20:18 → 23:22:11
(113 s); kernel/corpus legs (no work) + second records check `RECORDS-CHECK: definitions 19043 · stale 0 · doubled 0` →
23:23:23 (72 s); linkstream `runs 13 · 7463 definitions · 8019 modules · all.rec 2272232 B` (3,808 kernel-port records left
to the bake) → 23:24:25 (62 s); **byform-link 23:24:25 → 23:34:21 = 596 s** (link row 351 s, cap 702 s: 1.7×, inside):
`TEMPLATE: built from records by this link — 1894373 B … in 308s`; `pairlink rc=0 wall=48s`; `DROPDEL-VERIFY … -> OK`;
`byform VALID: 20181436 B sha 5523634846c42afb`; `UNRESOLVED-CALLEES: sites=1124 names=47 allowed=1124 stale=0 -> CLEAN`;
`ARM-CHECK: sites=25720 names=59 arms=562 unserved=9 -> CLEAN`; `BYFORM-LINK DONE`. Outputs in `work/link/link/`:
byform.wasm 20,181,436 B, byform.symtab 545,476 B, byform.names 525,285 B, byform.rec 2,272,232 B; `work/link` 67 MB.
min availMB 7,556 (guard log), load1 2.9–5.4 throughout.

Two stops past the 2× probe-pair price (720 s): run 1 on the ke compile, run 2 on the end-to-end sum (records checks
185 s + linkstream 62 s + byform-link 596 s). Not re-run a third time. A second finding from run 2: the 720 s `timeout`
killed vs-build but **not its byform-link child**, which finished on its own 702 s timeout — vs-build's `run-log!` children
outlive a killed parent (VERIFIED: `pgrep` showed `timeout -k 30 702 bash …/toolchain/byform-link` alive at 23:32:26 ET
after vs-build's exit). Whether heavy.lock stayed held through the orphan (inherited fd) is NOT VERIFIED.

Against the shipped pair: the records-linked byform.wasm differs from the shipped `valuescript.wasm` (20,181,131 B, sha
d551488e3687b0ab, the kmem landing's link receipt) by +305 B; `byform.names` differs from line 277. The tree's `records/`
moved after the pair landed (last records commit 4349d6220f 2026-12-05 22:11 ET; pair 1d182492af 16:08 ET; 7,039 records
files in 4349d62), so a different link is expected; that the gap is *only* that move is NOT VERIFIED.

What it shows, for Q6/Q7:
- An image jar round-trips the whole record set losslessly and fast: 77 s to freeze 110,904 files into one 85 MB jar,
  5 s to lay them back down byte-identical. The freeze is not the release's cost.
- The records → linked-program step stays the expensive leg: 596 s for byform-link alone here (template build 308 s of
  it, then pairlink 48 s and the checks), ~14 min through vs-build. The deploy-module path (5.0 s warm / 102.4 s cold,
  above) avoids it by linking over the frozen core artifact. The records-loaded path skips the link entirely but is
  blocked at bind (§2), so today **there is no measured path from records to a running program that is faster than a
  link** — the gap the blocker unit closes.
- Leg 5 (probe-link) was NOT started: per the permission it needs the operator's go first; this run already answers
  whether a records link from the image works (yes, VALID) and what it costs.

*The browser arm* rests on cited ground (§0): V8 instantiates modules cheaply (ABI §8 — a 200-function module compiles in
11.5 ms and instantiates in 18 µs; a cross-instance call 1.34 ns against a direct 0.32 ns). The workerd rows above are
V8 compiling one 4.4 MB module in well under 288 ms. Whether a per-record load loop over ~19k records stays cheap under
V8 is S2's Node arm — not run. The leg-1 blocker applies there too: a V8 record loader binds the same leaf globals.

### 7c. Cloud-fill design (John 1:07 PM ET item 4) — DESIGN, nothing here is built or measured unless cited

**Two atoms, both content-addressed.**
- **Disk atom: the records.** This is the image jar of §5: a frozen base plus delta jars, each record a `fn.wasm` keyed by its sha256 with the manifest's name and arity columns (§2m). It is immutable once written, so a key never changes meaning. A release is a new manifest root over mostly the same keys. A delta of 1–4 definitions adds 974–4,069 B (§5, VERIFIED).
- **Network atom: translated output.** The key is `(record sha256, translator id)` and the value is the artifact. The translator id names exactly what produced it:
  - ModI IR: the VSI2 version plus the ModI build (Java `modi-038537a002e3dae3`, or the .vs port's module sha).
  - Native: the ModC build plus the toolchain id (`d79eac8d` clang.wasm, `174fde3f` gcc) and the target triple.
  - A wasmtime `.cwasm`: the wasmtime version, target and the `-W` flags.
  A runner never trusts a value it can't name. Its manifest carries the record keys, and the fill index maps each key and translator id to the artifact's own sha256, so a fetched artifact is checked before use.

**One workerd fills it.**
- A single Worker owns the fill, so there is no duplicated work. On a miss for `(record, translator)` it reads the record from the disk atom (R2, or the jar by range), translates it, and writes the artifact under its key plus an index entry.
- Translators that run inside workerd: ModI through the .vs port's wasm module, and `wasmtime`-independent translations. Native objects need clang.wasm, which runs under any wasm runtime (§2l-aa64: 83–85 ms per record on x86_64 or arm64 targets).
- One filler serializes each key, so a cold release that many runners hit at once costs one translation per record, not one per runner.
- Sizing from measured numbers:
  - ModI: 0.18–0.23 ms per record warm (§2l, Java).
  - Cranelift: 7.8 ms per record in-process (§2l).
  - clang.wasm: 83–85 ms per record (§2l-aa64).
  - So all 3,212 core records come to about 0.7 s of ModI, about 25 s of Cranelift, or about 4.5 min of clang.wasm on one filler. A delta of 4 definitions is under 0.5 s on every backend.
  - These are estimates from the per-record means, not measured in workerd: NOT VERIFIED.

**Lazy fetch at boot.**
- The runner walks its entry's closure (§2f: an `-e` needs a few records; S4 needs 396 of 3,212) and asks the network atom only for those.
- A miss does not block the answer. The record runs at tier 0 (vs-interp over ModI IR, or the in-process Cranelift path) while the fill happens, and the native artifact hot-swaps in when it arrives. That is the tier-1 design of item 4 (§2n context: a direct-bound record body is as fast as the linked image).
- Every key is content-addressed, so a local disk cache in front of the network atom never needs invalidating. A new release only adds keys.

**Releases and the static merge (§2n).** A release that wants linked speed publishes one more artifact per platform: the image-direct static merge of its records (one module of 1.7 MB for core, wasm-opt -O3), keyed by the manifest root. A development runner keeps loading per-record artifacts, so an edited definition stays redefinable (var-routed only where it is being edited). Both are entries in the same network atom.

**Open questions (NOT VERIFIED):** R2 read latency per record against the jar range reads measured locally (0.8 s for the 29 MB core jar, §5); workerd CPU limits for a clang.wasm translation (83 ms of CPU per record is inside the paid plan's limit, by the numbers above); signing the fill index (a manifest root signed at release, then a merkle path per key).

## 8. Q8 — When must the runner change?

**What couples the runner to a VS release today** (each item read in the tree):

- **The kernel ABI.** The slab layout, the tally's counts, the row word (slab header cell 664),
  `vr-row-alloc` and the var registry are the kernel's; a kernel change (a port edit — this branch
  carries one, §1) changes what every record runs on. Kernel records are 3,805 of the set
  (the linkstream's count, §1) and are *left to the bake* today: they are not linked from records
  at all, they are baked into the template. Under the split they belong to the runner.
- **The `u.d0`–`u.d8` call-direct convention** — the name-last members THE LINK writes into every
  pair (ABI §3). A record compiled today calls `u.d<n>` name-last; a runner whose image lacks the
  nine members misbinds every direct call (the 2026-11-09 wall). The convention is therefore part
  of the contract, versioned with it — it already cost nine functions in every pair to keep stable.
- **The import layers and the leg set.** A record's imports are the legs `r.* h.* u.* k.*`, `c.*`
  by-index members, `l.*` leaf globals and `env.memory` (ABI §2–§3). A new leg, a changed leg
  signature or a new import class is a runner change; a new *definition* is not.
- **The names file and the sealed symtab format** (`VSYMSEAL`/`VSYM`, ABI §3): the loaders read
  leg rows from it; its format is contract.
- **The record format itself** (`vs-record 1`, the module lines' sha256+kind): the packer and the
  loaders read it; a format change is a contract change.
- **The base module's data segments and memory limits** (shared memory, 266…32,768 pages): the
  runner creates the one `SharedMemory` every instance shares (ABI §5).

**The contract** (draft; §5's header carries its version): a runner publishes
`runner-abi = <n>` and the set of leg names+signatures it serves, its symtab format version and
its record-format version. An image names the `runner-abi` it was packed against, its records'
tree digest and its base module's sha256. A runner refuses an image whose `runner-abi` it does
not serve, by name, before any record loads. An image release changes only records whose spans
changed (plus callers the harvest recompiles) — none of the list above — so it never rebuilds the
runner. A runner release is forced by: a kernel port change, a leg set/signature change, a
symtab or record format change, a base-module change, or an engine change (wasmtime/Endive pins).

**Where the Endive build sits.** ModC (`vs-aot --jar`: the pinned Endive jar, fetched and checked
once) is how the *runner's* native objects are made — it belongs to the runner's build, run when
the toolchain id changes (the cache law's key already hashes it in), never on an image release.
An image release on the native arm spends only the changed records' native compiles (S3), and on
the wasmtime arm only their Cranelift compiles at load (S2) — the two numbers the recommendation
rests on.


**The runner ↔ image-jar contract (operator's jar change, 2026-12-05 21:55/21:56 ET; leg 2's draft).** *Superseded in
shape by §5 "Six backends" (2026-12-06): one shared `.vs` loader plus a five-call adapter per backend; the two-launcher
text below stays as the per-launcher detail for backends 1 and 2.* One jar, two launchers:
- *What the jar promises* (§5 layout): `META-INF/vs/caps.edn` — the existing metadata file — carries the capability
  grant (`:caps`, proven by `build-proof`) and an `:image` key naming the manifest, the symtab and the record/module
  counts; proposed additions to that key, not yet written by the spike: `:runner-abi`, the records-tree digest and the
  base module's sha256 (the contract fields above). The image's base module rides as the `vs` leg
  (`vs/vs.image.vs.leg`); every record rides at its tree path with its own `record` file; all entries STORE.
- *The C launcher* (`vs` → vs-boot / vs-embed-native): reads the end-of-central-directory and the central rows (STORE,
  so entries are read in place from an mmap — NOT BUILT; today it needs the jar extracted, §5, VERIFIED), checks
  `:runner-abi` before any load, keys the leg's bytes for the image's native object (VERIFIED: the leg's bytes hit the
  same cache entry as the tree's `valuescript-dev.wasm`), keys each record's bytes for its object by the cache law, and
  loads the manifest in order at the first read point (vs-boot's step 5).
- *The JVM launcher* (`java -jar`, `Main-Class: vs.host.endive_app` → endive-jit `run-jar`): reads the same
  `caps.edn`, grants world ∩ policy, runs the `vs` leg through Endive's JIT (VERIFIED as far as THE GRANT, §5). It
  ignores `records/` and `META-INF/vs/image.*`: it has no dynamic-link embedder (VERIFIED absence), so on the JVM an
  image jar runs as its linked base module only. The spike's JVM adapter (`docs/image-runner/endive_records.clj`) now
  binds and instantiates all 3,212 core records on endive in 7.0–8.7 s (VERIFIED, §5 table); landing it is unit 4.
- *An image release* rewrites `records/` entries and the manifest (append: 0.5–0.7 s on the core jar, 5.2–6.8 s on the ZIP64 full-set jar, §9) and never touches the runner
  binaries or the uber jar's runner classes; a *runner release* changes `vs`/vs-aot/vs-boot, the Endive pins, or the
  `vs` leg's base module (a kernel change, §8 above) — and the uber jar's classes, which ride in the same jar as the
  image today, so a JVM-shaped image jar pairs one runner build with one image; the C launcher's jar needs no runner
  classes inside it.

## 9. Today's release legs against the proposed ones

Prices from `toolchain/prices.tsv` re-read at 5143e6f5847 (VERIFIED by reading; receipt
docs/receipts/2026-12-05-kmem-landing/land.txt). "This box" walls are this lane's runs (VERIFIED, logs named; load1 named
at start; the box was shared, so they are upper readings).

**A records-only release** (the common one) — the original plan: a release is a per-change update to the image.

**Measured end to end, 2026-12-06 09:10–09:13 ET (VERIFIED; tree 069c93aaba5; load1 6.3–6.7 at the starts — decaying
from this lane's own preceding job, no other heavy job — so upper readings).** One timed script per release,
`work/pc/pc-release.sh <n> <tag>` (a bash host wrapper; nothing written to the tree), run under heavy.lock 3× for 1 changed
definition and 3× for 4; logs `logs/pc-n1-r{1,2,3}.log`, `logs/pc-n4-r{1,2,3}.log`. The edits are the fast loop's own
cases (`toolchain/fast-loop`): `vs.analyzer/vs-prim-size` (4 → 1); for 4 also `vs.core/prog-h-coll-pathlast?` (+1 → +2),
`vs.reader/vs-octal-digit?` (`<= b 55` → `56`) and `vs.analyzer/lu-mentions?` (stride 1 → 2).

| step | today (prices row · this box) | per-change image update, 1 definition | 4 definitions |
| --- | --- | --- | --- |
| produce the changed definitions' records | the harvest, inside the release legs | THE SESSION compiles the edit (`vs-boot … session exec lazy`, image start included): **427–485 ms**, 4 modules | **936–1,003 ms**, 16 modules |
| check the record set | records check over the whole tree | **none over the tree** — the edit names the changed definitions | same |
| lay out + template + link | linkstream 4 s + link **351 s** rows · this box 62 s + byform-link **596 s** | **gone** | gone |
| install: append to the image jar (core jar, 6,046 entries) | land **282 s** row | `image_jar append`: **608–727 ms** wall (tool's own `total 491–549 ms`; +535,910 B) | **654–661 ms** (`total 522 ms`; +544,956 B) |
| lay the changed entries down for the C launcher | — | `unzip` of the changed entries only: **3–4 ms** | 3–6 ms |
| native code for the change only | inside the land (the whole module) | `vs-boot --measure` on the changed records, private cold cache: `built 4 · cc 184–213 ms (summed) · wall 241–278 ms`, step **292–330 ms** | `built 13 · cached 3 · cc 784–1,098 ms · wall 392–556 ms`, step **439–611 ms** |
| warm boot of the released image (core manifest + changed records) + call | — | **1,088–1,825 ms** (`B 0 3216 88 … manifest-loaded`) | **1,138–1,170 ms** (`B 0 3228 100 …`) |
| **total** | **landing-records 637 s** (linkstream 4 + link 351 + land 282) | **2,532–3,349 ms** (VERIFIED, one run each) | **3,244–3,488 ms** (VERIFIED, one run each) |

The earlier ≈ 1.8–2.0 s figure (append + compile + boot, summed) is borne out in shape; the measured run is ~0.6–1.5 s
more because it also times producing the records (the session's compile, 0.43–1.0 s) and each tool's own process start.

**Where the boot still answers from the linked core (VERIFIED):** the changed records load (88 = 84 + 4 and 100 = 84 + 16
loaded modules) and bind — the session's modules refuse nothing (`M bind refused 0` over them, the probe at 09:08 ET) —
but the calls answer the **old bodies**: 1 definition `… 4` (want 1); 4 definitions `[4 false false true]` (want
`[1 true true false]`), with the same 3,128 core `X … UNRESOLVED!l.…` rows. A manifest-loaded `fn` record is held, not
published through its Var, and core's own records cannot bind (Q2's export blocker, unit 1) — so a released image does
not yet serve its changes. The session that produced them does (the fast loop's receipt, §2).

**Append on the ZIP64 full-set jar (VERIFIED, 09:12–09:13 ET, load1 3.2–4.1; logs/z64-append-n{1,4}-r{1,2,3}.log;
spike tool `docs/image-runner/image_jar.vs` append extended to ZIP64 end records; script `work/z64/z64-append.sh`):**
1 record **5,201–5,711 ms** wall (`total 5070–5500 ms`: read + cd 2,692–2,980 ms, build 2,364–2,583 ms, write 14–26 ms);
4 records **5,830–6,762 ms** (`total 5692–6491 ms`); each append adds **11,828,291 B / 11,831,116 B** (the whole 110,905-row
central directory). Verified: `unzip -tq` → `No errors detected` with `110905 files` on both; the spike reader
(`extract-tree`, `zip64 true`, 8.6–8.9 s) lays down the appended jar with the replaced entries byte-equal to the new
records (`cmp`) and every other file equal to the tree (`diff -rq` → exactly 1 / 4 differing files, the replaced ones);
logs/z64-verify-n{1,4}.log. So on the full-set jar the append step is ~10× the core jar's, dominated by reading and
rewriting the central directory in `.vs`; the core-jar totals above stand, and a full-set per-change update carries that
append step instead (no combined run measured).

**Delta jar beside a frozen base (VERIFIED, 2026-12-06 09:18–09:20 ET; spike tool verbs `delta` / `overlay`, logs
`logs/dl-*.log`, `logs/pcdl-n{1,4}-r{1,2,3}.log`).** The frozen full-set ZIP64 jar stays untouched (sha256 3637dbbfaf6ae646…
before and after every run, 85,466,845 B, mtime 2026-12-05 23:02 ET); a release writes a small classic STORE jar holding only
the changed records plus `META-INF/vs/caps.edn` with `:image {:delta true :base <base sha256> :files n}`.
- **Write the delta** (load1 3.8 at start): 1 record **974 B**, tool `total 3 ms`, wall 0.1 s (3 runs); 4 records **4,069 B**,
  `total 6–7 ms`, wall 0.1 s (3 runs); `unzip -tq` clean on both.
- **Resolve, delta wins:** `overlay <base-sha> <delta.jar> <dir>` over the base laid out once (the cold-start fact:
  `extract-tree` of the frozen jar 6.6–6.7 s, logs/dl-base-layout.log): 1 record `total 1–2 ms`, 4 records `total 1–2 ms`,
  wall 0.1–0.2 s (3 runs each); the 4 replaced files `cmp`-equal to the new records, and `diff -rq` against the tree shows
  exactly those 4. A delta naming another base is refused: `IMAGE-JAR FAIL: … does not name base 0000000000000000`, rc 1.
- **The one-script per-change release against base + delta, full set** (`work/pc/pc-release-dl.sh`: produce → delta →
  overlay → compile the changed records → warm boot with core's manifest pointed at the base's layout + the changed
  records). **Load1 9.2–10.8 at every start — another agent's `/workspace/maint-landing` job (wasmtime + vs-load at
  ~100 % CPU each) was running, so these are loaded-box upper readings, not quiet-box numbers:**

| step | 1 definition (3 runs) | 4 definitions (3 runs) |
| --- | --- | --- |
| produce (session compile) | 551–1,419 ms | 1,291–1,457 ms |
| write the delta jar | 130–197 ms (tool 6–9 ms; 3,089 B) | 252–301 ms (tool 16–21 ms; 12,136 B) |
| overlay onto the base layout | 124–317 ms (tool 1–4 ms) | 120–176 ms (tool 1–2 ms) |
| compile only the changed records | 760–1,713 ms | 1,279–1,832 ms |
| warm boot + call | 1,411–5,927 ms | 1,399–1,578 ms |
| **total (one run)** | **3,412–9,667 ms** (3,412 / 3,440 / 9,667; the 9.7 s run was the first, at load1 9.2, boot 5.9 s) | **4,642–5,312 ms** |

  **Quiet-box re-run (VERIFIED, 2026-12-06 10:29 ET, load1 3.2–3.3, logs/pcdl-quiet-n{1,4}-q{1,2}.log)**, same script:

  | step | 1 definition (q1 / q2) | 4 definitions (q1 / q2) |
  | --- | --- | --- |
  | produce | 429 / 396 ms | 966 / 924 ms |
  | write the delta jar | 159 / 117 ms | 146 / 136 ms |
  | overlay onto the base layout | 120 / 104 ms | 108 / 107 ms |
  | compile only the changed records | 387 / 307 ms | 438 / 423 ms |
  | warm boot + call | 2,124 / 1,032 ms | 1,149 / 1,137 ms |
  | **total (one run)** | **3,262 / 2,002 ms** | **2,880 / 2,803 ms** |

  Answers again the old bodies (`4`; `[4 false false true]`), the same 3,128 core refusals — unit 1's blocker, unchanged.
  What the delta settles: the install step no longer scales with the image — 0.1–0.3 s for the delta and its overlay on
  the 110,905-entry full set, against 5.2–6.8 s to append into that jar; the base is never rewritten. The rest of the
  run's spread here is the loaded box (compile and boot read 2–5× their quiet core-jar values above).

What is not yet proven, plainly:
- **Boot answering from records** — blocked until the image exports `ThreadUnsafeLoadScratch` and `vs.load.intern` (unit 1).
- ~~A quiet-box run of the base + delta release~~ — done 2026-12-06 10:29 ET: 2.0–3.3 s (1 definition), 2.8–2.9 s (4).

One-time and cold-start facts, measured on their own and **not** part of a release: the initial freeze of the full
record set into one jar, 77.3 s (VERIFIED, logs/lr-pack-tree.log); the first boot on a C launcher without an in-jar
reader extracts the jar, 5.1 s (VERIFIED, logs/lr-extract-tree.log); a cold native cache for the full set, ≈ 5.4 min on
4 jobs (NOT VERIFIED, §3).

**A kernel-change release** (landing-kernel **2,472 s**: kernel-rebuild 241 + linkstream + link + land; plus the census,
which has no prices row — the S1 attempts did not finish, §1): under the split it is a *runner* release and keeps its
legs; the image model saves it nothing. **A deploy module** (Q7): 5.0 s warm / 102.4 s cold over the frozen core, the
same under both models.
## 10. Risks

- **The bind census is the freeze's only whole-set gate, and it is unproven at the full set.**
  dropdel and the arm check bind the link; at a freeze their replacement is the census of every
  record's imports against the runner (§6). S2 measured it over core.vs's 2,830 records (refused 24,867, §2); the full
  19,040-definition census at freeze time is NOT VERIFIED, and a record class the census tallies
  as resolvable but a runner cannot in fact bind would freeze a broken image.
- **Kernel records change sides.** 3,805 of the set are kernel records, baked into the template
  today, never linked from records. Under the split they belong to the runner — so the runner's
  release cadence inherits the kernel's change rate, and a "runner is stable" claim is exactly as
  strong as the kernel port's stability. This branch is itself the counterexample in flight: one
  `program_runtime.vs` fix makes the tree read stale 4 and, under the image model, is a runner
  release, not an image release.
- **Per-thread instances are blocked by the image's own data segments** (ABI §10a): 7 active
  segments, two mutated at run time. An image-of-records runner inherits the limit — one instance
  per shared memory until the segment work lands; the linked pair has the same limit today, so
  this is not a regression, but the image model must not be sold as removing it.
- **A warm-start snapshot is not in this format** (§5): host handles, the tally's epochs and
  thread-local scratch are embedder state. Any future snapshot unit starts from the embedder's
  side, and its first measured blocker is the same two mutated segments.
- **The cold native cache is a real cost, paid once per machine** (§3's estimate: 14–65 min of cc
  for the full set, or the Cranelift/interpreter arms' much smaller prices). A release process
  that assumes the cache is warm will, on a cold machine, pay it inside what was sold as a
  seconds-fast update; the contract (§8) must say which arm a cold runner starts on.
- **workerd versions float.** The lane's scratch install (2026-12-03) and the tree's driver pin (2026-10-12) both ran
  green (§7, VERIFIED); a deploy leg must name its pin, or its numbers drift with the npm registry.
- **The dev image is the thing being frozen, and it is a `:redef` image**: its records resolve
  through Vars by design (procedure §1). A frozen image inherits that semantics — the run-time
  cost question (Q4/S4) is precisely whether `:redef` indirection is the image's steady state or
  only its editing state, and S4's rows decide how the recommendation is worded.

- **The image path does not run its records yet.** Every image-model saving in §9 is the price of a pipeline whose
  output answers from the image's linked core (Q2): until the export unit lands, a frozen image of records is a
  packaging result, not a runtime one.
- **S4 is unmeasured.** The run-time cost of `:redef` indirection over imports versus the link's direct calls and
  inlining is unknown; a large ratio would turn the go below into a no-go for production images (dev images only).
- **The records link is past its price and has two vs-build defects** (§7): byform-link 596 s against its 351 s row
  (1.7×), vs-build end to end 843 s against probe-pair's 720 s cap; `kernel-leg` compiles ke.wasm with zero stale
  kernel ports (~8.5 min); a killed vs-build orphans its byform-link child. Any process that still links from records
  (deploy cores, the transition) inherits them until fixed.
- **ZIP64 is mandatory at full size.** 110,905 entries pass the classic zip's 65,535; the spike writer/reader handle
  ZIP64 (VERIFIED round trip), and `unzip -tq` accepts it; the C reader must, and `java.util.zip` does by its spec
  (NOT VERIFIED here). Append on the ZIP64 full-set jar is measured (§9): 5.2–6.8 s, the central-directory read and
  rewrite in `.vs` dominating. The delta jar beside a frozen base removes it (VERIFIED §9: 0.1–0.3 s for write + overlay);
  the risk moves to delta accumulation — a runner must read base + every delta since, until the next freeze.
- **The records link differs from the shipped pair** by +305 B (sha 5523634846c42afb vs d551488e3687b0ab); records moved
  after the pair landed, so expected — that the move is the whole difference is NOT VERIFIED.
- **Dead bytes from appends.** Each append adds a whole central directory (~536 KB at 6k entries; 11.8 MB at
  110,905, VERIFIED §9); images need a periodic freeze/re-pack.

## 11. Recommendation

**CONDITIONAL GO — build the units, do not yet cut a release from an image.** The plan holds: a release is a per-change
update to the image — produce the changed records, append them to the jar, compile only those, boot warm — measured
end to end at **2.5–3.3 s for 1 definition and 3.2–3.5 s for 4** (core jar, VERIFIED, §9) against today's 637 s
landing-records; on the full-set ZIP64 jar the append step alone is 5.2–6.8 s, and a delta jar beside the frozen
base replaces it (write + overlay 0.2–0.3 s; the full-set per-change run 2.0–3.3 s for 1 definition and 2.8–2.9 s for 4 on a quiet box, VERIFIED). Further VERIFIED ground: the image jar round-trips the full record set losslessly (the
initial freeze 77.3 s and a cold-start extract 5.1 s, both one-time facts, not release legs), and per-record native
code is cached by content. The record boot stands on three backends with one census (native 0.94–1.06 s to answer, Node 0.61–0.72 s and JVM endive 7.0–8.7 s to bound; today's `-e` is 33–65 ms, REPL 327–622 ms, §5). The
condition: the image cannot yet take its own records (3,128/3,212 refuse at load), and S4's rows (§4) measure a dev session, not image records. Until unit 1's bar passes and unit 8 measures S4 on image records, today's link/land stays the release path. If S4 shows the
record-loaded image within the scoreboard's tolerance, retire linkstream + link + land for records-only releases: the
release becomes the measured per-change image update (2.5–3.5 s on the core jar) against landing-records' 637 s.
Unproven: the boot answering from records (unit 1) — today the released image answers its changed definitions with the
old bodies — and a full-set per-change update as one run.

Units, in dependency order (each: what · done bar (a check) · expected saving, with basis):

1. **The image exports `ThreadUnsafeLoadScratch` and `vs.load.intern`** (prototyped post-link in §2a: Node refusals 24,867 → 0; the source unit is a `program_runtime.vs` kernel-port change; kernel/link side; the runner already reads both,
   `src/engine/aot/vs-embed-native.c`). Bar: `vs-boot --measure --manifest core.manifest` prints `M bind refused 0` and
   the core boot shows 0 `X … UNRESOLVED` rows with the answer from a loaded record. Saving: none alone; it unlocks every
   image-model release (§9: the per-change update, measured 2.0–3.5 s against 637 s, which today still answers old bodies). Gate for 2, 6–9.
2. **The shared image loader in `.vs`** (§5 "Six backends": caps check, base+delta resolution, manifest walk, symtab, the
   import-class fill for `env h k l r u c`, the bind census; after 1). Bar: the native, Node and JVM adapters print the
   same census on `image-core.jar` and on base + `d4` delta (today's spike census: 3,128 / 3,127 native and Node; JVM 3,119
   + 9 parse refusals), each through the five-call adapter interface. Saving: one loader instead of three hand-copies
   (vs-boot.c, endive_records.clj, node_records.mjs); every later backend is an adapter only.
3. **Node adapter** (`src/term/hosts/node/`, over 2; it already boots the core manifest in 0.61–0.72 s, VERIFIED). Bar:
   `node … --jar image-core.jar --start` answers `(+ 1 2)` from records with the `_vshost` load protocol served
   (vs-load-node.mjs has it), census refused 0. Saving: the fastest measured record boot; within 1.1–2.1× of today's REPL.
4. **JVM adapter for `java -jar`** (over 2; the spike `docs/image-runner/endive_records.clj` binds all 3,212 in 7.0–8.7 s).
   Bar: `java -jar <image jar>` with proven caps answers `(+ 1 2)` from a loaded record, refused 0, parse refused 0 (the 9
   endive parse refusals fixed at their producer), and boots under 2 s through endive's JIT path rather than the
   interpreter (image parse+instantiate is 5.3–6.1 s of today's 7 s). Saving: lets the JVM launcher run images without a
   linked leg (today it runs only the `vs` leg, VERIFIED §5).
5. **wasmtime C-API adapter** (`src/term/hosts/c/vs-embed`, over 2). Bar: the same census and answer as native on the core
   jar. Saving: a non-AOT native-host boot; NOT RUN here (`wasmtime run --preload` cannot fill a shared import class).
6. **C zip reader in the runner** (`src/engine/aot/`: EOCD/ZIP64 → central rows → in-place STORE bytes from an mmap; the
   native adapter's `entry-bytes`). Bar: `vs-boot` boots `image-records.jar` directly with rows identical to the
   extracted boot and `M bind refused 0`. Saving: the 5.1 s extract (VERIFIED) and its disk copy per boot.
7. **vs-build `kernel-leg` skips the ke.wasm compile when 0 kernel ports are stale** (`toolchain/vs-build.vs:620`;
   independent). Bar: `vs-build build <tree> --link <work>` on a stale-0 tree with no ke.wasm prints no `ke.log` and
   reaches linkstream within the records checks' time. Saving: ~8.5 min (510 s) on a first link per tree (VERIFIED,
   logs/lr-link.log: 23:09:23 → 23:18 ET).
8. **S4 on image records** (after 1; the harness runs today from scratch, §4). Bar: `fuse_rows.vs` compiled as image
   records (not session forms), best of 3 on a quiet box, against the linked pair, ratio per row, refused 0. Saving: none;
   it is the go/no-go for retiring the link. Restoring the harness into `test/perf/` is John's call.
9. **Boot to the `-e` mark** (after 2–6; 2026-12-09, Agent C: the `-e` and REPL evaluators now answer with the deltas after the pair without booting from records — `delta.forms` evaluated before their snap points (vs.repl.session/install-deltas!), the snapshot re-made at the prepare; a compiled caller inside the evaluator keeps its compiled body, as one inside the pair does. The record boot below is still not built): lazy bind at first call, or a bound-state snapshot (§5's embedder unit). Bar:
   `vs -e '(+ 1 2)'` from an image jar within 2× today's 33–65 ms. Saving: the 0.6–1.1 s up-front bind of 3,212 modules
   (VERIFIED, §5 table). Estimate of reachability NOT VERIFIED.
10. **A killed vs-build kills its byform-link child; heavy.lock held through it is checked** (independent). Bar:
   `timeout 60 vs-aot … build … --link` leaves no `toolchain/byform-link` process (`pgrep` empty) and the lock is free
   after exit. Saving: no time; removes an orphaned ~10-minute job under no lock (VERIFIED, §7). The same holds for the
   REPL's cache build (§5 baseline note: a stray build ran to load1 45).
11. **CRC caching in the packer** (record line carries the entry's CRC-32 beside its sha; `build_jar.vs`). Bar: two packs
   byte-identical to an uncached pack (sha256 equal), full-set pack ≤ 10 s. Saving: the CRC step of the initial
   freeze (72.7 s of the measured 77.3 s pack, logs/lr-pack-tree.log) — a one-time cost, not a release leg.

Not in this list (separate, later): the browser adapter (needs a page harness + headless driver; NOT RUN, §5), other
wasm runners (none installed), the `.cwasm` vs cc engine choice (S3's open item), the contract's `runner-abi` refusal
(§8, lands with 2), and a warm-start snapshot (§5: an embedder unit).
