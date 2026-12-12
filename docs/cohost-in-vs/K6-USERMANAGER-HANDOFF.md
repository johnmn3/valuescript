# K6 handoff: usermanager-example on cohost (2026-12-09, 1:55 AM ET)

The goal: `vs run` starts Sean Corfield's usermanager-example on the cohost core (Clojure's core.clj semantics),
serves its pages on a port, and gets there fast (the operator's bar: well under 5 minutes the first time, under a
second on the second launch). **It does not serve yet.** The last full run (run 11) stopped inside the app's libraries.
The fix for that stop is committed and minted, but no run has carried it yet.

Branch: `grok/k6-land-1207` (johnmn3/valuescript), pushed. Main has moved since (`a03a7af9dd8`, Agent C's pins), so
merge main into the branch before landing.

## What is on the branch (newest last, all pushed)

| commit | what |
| --- | --- |
| `a00bac379ea` | landing 23: pair `da57e7541ab9dac5`, dev image `2e052dc8d260d2a0` |
| `88fe8dec46c` | cohost is served from records like eve (`records.vs` `served-order` = eve list + `toolchain/cohost-closure.txt`; `build.vs` `served-listed`). Before this, every program recompiled cohost.core from source. Also `src/vs/java_seqs.vs` `enumeration-seq` (ring needs it; cohost leaves it out) and `compose.vs` `core-language-refers` |
| `616c8374455` | a Clojure file no longer pulls the js/ and goog/ shims (175 forms gone from usermanager) |
| `7407085fe6d` | note only |
| `bcca8759914` | **front fix:** `served-ctx` reads the artifact's symbol table before deciding the stream. Without it `clojure.string` resolved to Clojure's distribution under vendor/cohost and the front linked eve's whole stream: a 49 MB front that crashes at start |
| `877c1e85b45` | `cohost.hosts.vs` `host-eval` / `data-eval`: `eval` without the REPL answers constants, quote, symbols, `var`, `if`, `do`, collections and plain calls. instaparse's `compile-if` macro evals `(resolve 'clojure.core/mix-collection-hash)` while expanding |
| `f5ae2d83d58` | `toolchain/attach-sourcemap.vs`: a p.rec field read stops at the string's end (cohost's `subs` throws past the end; VS's clamped) |
| `1393e724d04` | records: `cohost.hosts.vs` re-minted with `877c1e85b45` (records check: 23,358 definitions, stale 0) |

## The usermanager run

Box setup (none of it is in the repo except the copies under `k6-probes/`):
- App: `git clone https://github.com/seancorfield/usermanager-example /home/user/um` (commit `d85f20d`), then put
  `k6-probes/usermanager-run.vs` there as `um_run.vs`.
- Dependencies: `k6-probes/usermanager-deps.pom.xml` → `mvn dependency:copy-dependencies` (61 jars) → unzip each jar
  into `/home/user/um-deps/roots/<jar-name>/`. `roots.txt` is those directories joined by `:`.
- Run (on this box `VS_HOST_CC=1` is required, or the dev image's native build is redone, 918 s):

```bash
cd /home/user/um && env -u VS_CORE VS_HOST_CC=1 VS_SESSION_KEEP=1 VS_COMPOSE_TRACE=1 VS_CLJ_ROOTS="/home/user/um/src:/home/user/um/resources:$(cat /home/user/um-deps/roots.txt)" PORT=8080 /path/to/valuescript/bin/vs run um_run.vs > um-run.log 2>&1
```

Then probe `GET /`, `GET /user/list`, `GET /user/form`, `POST /user/save` on `:8080`.

Measured runs:
- **Run 10** (before `88fe8dec46c`): THE SESSION compiled 1,873 forms in 4m18s, 774 of them cohost's. Stopped at
  `enumeration-seq` (ring.util.response).
- **Run 11** (9:32–9:39 PM ET, 7m23s): cohost served from records; the closure stream covered 62 of 160 listed
  sources. The session compiled 832 forms in 3m49s and stopped at instaparse's `eval` ("eval needs the REPL").
  Time went: about 90 s composing, about 1 min minting the closure stream (once), and 3m49s of session.
- **Run 12** (1:45 AM ET, first run with the `eval` fix): stopped by me at 4 min, still in its first step with no
  output. Probably re-minting the served stream, since cohost's records changed. Not measured.

About 60 library namespaces come after instaparse in the load order (clout, medley, compojure, 25 ring middleware,
selmer, next.jdbc, the app). None has been reached yet.

## Traps (each cost hours)

1. **The committed front seed has the `bcca8759914` bug.** Any front rebuild by the seed comes out 49 MB and broken.
   Rebuild once with `VS_CORE=vs VS_HOST_CC=1 VS_UPGRADE=1 LIB_CHAIN_SKIP=clojure.string bin/vs --version`, which gives
   an 8.9 MB front (about 8 min). From then on that front builds itself correctly. Re-seed `src/vs/main/front.*`
   from a good front before landing; check-pin requires it.
2. **Editing a cohost source blocks the build tool.** Cohost is in the served stream now and the tool composes on
   the cohost core, so the edited source's stale records refuse the stream the tool needs. Run every mint with
   `VS_CORE=vs`.
3. **`eve-mint`'s out-root must be absolute.** A relative one writes under `/` (the tool runs at the guest's `/`).
   A stray `/records` from that mistake is on this box (the safety check refused to delete it).
4. Run every heavy job under `flock /home/user/bigjob.lock`. Do not end a turn waiting on a background job: the box
   is reclaimed while idle and the job dies with it (lost 3 h on 12-09).

Mint one source (about 3 min the first time for the tool, then about 20 s):

```bash
echo vendor/cohost/src/cohost/hosts/vs.vs > /tmp/list.txt
env VS_HOST_CC=1 VS_CORE=vs bin/vs build eve-mint "$PWD" /tmp/list.txt "$PWD/records" "$PWD/.work/mint"
```

Commit `records/` after it prints `RECORDS-CHECK: … stale 0`.

## 2026-12-11 (cohost / Grok Bot): where the lane stands

Branch `grok/k6-um-1211` (from hopeful-fermat, main 0b3ad8fd4e0 merged — a fast-forward: main already contained it — and
the six deferral commits reverted). Box state for the recipe on this box: app at /workspace/um (d85f20d, um_run.vs
copied), 61 jars unzipped under /workspace/um-deps/roots (roots.txt), maven from apt; logs in /workspace/k6-um-logs; the
heavy-job lock is /workspace/bigjob.lock (no /home/user on this box). Found and fixed this session: see PLAN.md §4's
2026-12-11 line. Learned: the build tool compiled on the default core is a 29.6 MB module whose native build is 4,551 C
files (474 MB); under a box overload cc1 was OOM-killed (probe2, exit 73) — not a source defect. A whole-family eve-mint
on main's dev image died silently at cohost.io form 118 (rc 74, request 632 of 2912; mint2 log) — open; core.vs alone
mints clean.

- The build tool's native compile, probes 2 and 3 (MEASURED, this box, 2026-12-11): exit 73 both times, at the same
  file. The tool's module (aot ee0aab93…) has five giants. module.big2.c is F_invoke/d1, at 690,692 lines (18.3 MB of
  C); the other dispatchers, d0, d2 and d3, are 64k–75k lines, and _start is 299k. ModC.java's own measurement of
  invoke/d1 was 134,780 lines, so d1 is now about 5x that. vs-aot compiles a giant at -O0 (file_opt). But under host gcc
  (VS_HOST_CC=1), ModC.wrapBig's `#pragma GCC optimize ("O1", "no-tree-dominator-opts", "no-tree-pta")` overrides the
  command line, so the giant really compiles at O1. clang and cc-wasm-boot never see the pragma: that is where vs-aot's
  -O0 measurements came from. Probe 2 (11:19 AM ET): cc1 was OOM-killed under load 74 (cc.log reads "Killed signal
  terminated program cc1"). Probe 3 (11:26–11:45 AM ET): cc1 reached 7.5 GB RSS and was thrashing at about 35% CPU. It
  ran past VS_AOT_STALL_S (default 900 s), was stopped, and left an empty cc.log. Probe 4 (from 11:51 AM ET) runs with
  VS_AOT_STALL_S=0 to measure whether the O1 compile finishes. Proposed producer fix, needing a decision because it
  changes ModC.java and so the toolchain id, every module key and the packs: guard the pragma with
  `&& defined(__OPTIMIZE__)`. A -O0 giant would then stay at -O0 under gcc too, and an explicit -O1 or -O2 still gets
  the trimmed passes. Open, too: why d1 grew 5x. Linking the cohost family into the build tool, now that its marker is
  reverted, is the likely cause (not verified).
- Probe 4's result (MEASURED, 11:51 AM–12:15 PM ET): with VS_AOT_STALL_S=0, cc1 was OOM-killed again, twice: once in
  the batch and once on vs-aot's retry alone. The fix at the producer is 76d2b0d960b. `vs build` compiled
  toolchain/vs-build.vs on whatever core the caller had (run.vs build-run → edit-compile), whereas every other tool
  compiles on VS_CORE=vs (build.vs vs-tool-src, "A TOOL IS THE LANGUAGE'S PROGRAM"). The build tool now compiles on the
  language's core, and "core=vs" joins its key. Probe 5 (MEASURED): the front was rebuilt by trap 1 in 3 m 51 s
  (12:19–12:23 PM ET); the build tool then compiled in about 5 m 17 s (12:23:41–12:28:58 PM ET), and the stale set was
  14 records in 3 files.
- Probe 5 then failed at 12:53 PM ET, "session-start did not compile": the same giant, now in session-start (30.2 MB on
  the default core). 94a03832fb5 and 8f247eedf87 send every tool that vs-build compiles through TOOL-CORE (VS_CORE=vs).
  That covers session-start, kernel-encode, wat-port in both legs, kernel-records, the kernel-wasm leg's tools, tool!
  and speed-probe, and "core=vs" joins tool-key. The front's own tools in run.vs (edit, inspect, repl) are not on this
  path and were not changed. Probe 6 (MEASURED, 12:56–1:08 PM ET, 94a03832fb5): the build tool compiled (about 5.7 min),
  and session-start compiled to 9.0 MB in about 3.5 min (it was 30.2 MB). The build then failed at both legs:
  - corpus: the harvest session dies at its first request, `inst 1 bundle.vsrb` (2,804,226 B; 1,653 records, 565
    templates), with "memory fault at wasm address 0x3110000 in linear memory of size 0x3110000" in the pair image
    53e611a8 (src/vs/kernel/wasm/valuescript.wasm, main's committed pair), rc 134. It reproduces in about 10 s, with
    or without VS_CORE=vs, and for analyzer.vs or core.vs alone:
    `src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ .work/vs-build/session-start.wasm --root $PWD/.work/layout --work <w> harvest $PWD/.work/layout/vs/src/vs/core.vs=src/vs/core.vs`.
    Not diagnosed. Next step: the same harvest against main's records, to tell whether this branch's records (the
    re-minted cohost family and the resolve edits) or the bundle/inst path is the producer.
  - kernel: "kernel-census: begin 69381, end 71431, length 70958" for vars.vs (census-vars.log). Not diagnosed.
- Both diagnosed (MEASURED 1:07–1:44 PM ET). Unmarked, `count` and `subs` work in characters: `(count "a—b")` gives 3,
  `(.-length "a—b")` gives 5, under VS_CORE=vs and unset alike.
  - The harvest: the K6 rewrite of records.vs left `(count span)`, `(count nm)` and `(count dep)` in the bundle's
    tags 8 and 9. A span holding a "—" was announced short, and the install read past the bundle. Main's records
    failed the same way with this session-start (worktree /workspace/k6-um-mainwt at 0b3ad8fd4e0; bundle 5,289,892 B),
    so the defect is the writer, not this branch's records. Fixed by a1f122ea2d4, which also makes session-start key
    the bundle by records.vs: it had keyed only toolchain/records.py, so the fixed writer kept serving the cached
    bad bundle. Verified: the harvest goes past `inst 1` and compiles modules.
  - The census: K6 unmarked toolchain/vs-build.vs without converting its byte-oriented body (subs over byte spans).
    5d7fbc5d28d gave it back its marker, but 089bbaba4bc superseded that. The file stays unmarked and cuts byte
    strings with .slice and .-length (34 subs sites, 20 counts). Probe 7's "18,081 stale records in 178 files" was
    not the marker: my manual harvest tests (hv-e, hv-f, hv-g), run with --root .work/layout (whose vs links to the
    tree), wrote into the tree's records. I restored them to HEAD: checkout of 9,005 changed and 4,962 deleted
    files, and a clean of the 529 files the harvest added. A harvest test never points --root at the tree again.
  - The box freeze (MEASURED 2:12–4:28 PM ET): probe 8's top process was killed (rc 137), but its children kept
    compiling: 37 cc1 at about 340 MB each, vs-load and the harvest's wasmtime, about 13 GB in all, for 2 h 15 m.
    f7a69cb1e97 bounds it at the producer (vs-aot.c): a build's compile count is capped by available memory for
    every compiler (512 MB per host cc1), and all compiles on the box share cores() flock'd slots under
    <cache>/.cc-slots. Probes now run under setsid, and stragglers are checked (`pgrep -f k6-um-xdg`) before and
    after each one.
  - Open (not done): the other 120 or so toolchain files that main marks and this branch leaves unmarked
    (/workspace/k6-um-notes/tool-unmarked.txt, with the size of each K6 rewrite). Each needs the same check when it is
    reached.
- Probe 8b (MEASURED, 4:47–5:02 PM ET, 7ff75cb5d96): the kernel leg passed (vars 39/39), but RECORDS-CHECK read
  stale 14062. The harvest wrote every corpus record without its `span` line and `deps` file, because THE SESSION
  emitted no K or Y rows. The cause is on main too: the same harvest of main's core.vs (worktree at 0b3ad8fd4e0, pair
  53e611a8) also gave 0 K rows. analyzer.vs ses-defn-store (collation landing 47e83b9a1d7) unrolls every bare
  top-level defn into the defn and its Var store, and boot.vs ses_unit dropped the cache for the rest of the request
  on any unroll. Every pair since the collation landing (e06e56b2, 53e611a8) therefore harvests spanless records, so
  no corpus file has been harvestable on main since then. ses-defn-store's own records were minted by the pair
  before it (8bb8317a), which is why main's records still carry spans. The fix at the producer is 0c3d96317d1: the
  defn arm keeps the reader form's span, and the store form gets none. It is a kernel change, and the harvest runs
  on the installed pair, so it bootstraps in two steps. Step 1: with core.vs and analyzer.vs held at main's text
  (only kernel boot 2 and vars 1 are stale), `vs build --link … --kernel` installs a pair with the fixed session.
  Step 2: K6's corpus edits are harvested on that pair.
- Disk (MEASURED 5:15 PM ET): /workspace was 100% full (125 G). This clone is partial (promisor packs). A `git log
  -S` pickaxe, plus `git checkout -- records` after the harvest, lazily fetched about 8 GB twice (pack-4ed7e424 at
  17:14, a 7.9 GB tmp_pack). I removed the tmp_pack garbage and pack-97365c39, an 8 GB pack whose 1,203,363 objects
  are all in pack-4ed7e424 (checked by idx diff). That left 15 G free. Never run pickaxe or full-history blob reads
  in this clone. Use GIT_NO_LAZY_FETCH=1 when the blobs are already local.
- Open, by the parent's ruling (not done): the ModC pragma guard (`&& defined(__OPTIMIZE__)`). It re-keys every
  cached module and the packs, and the build no longer needs it.

## Open (in order)

1. Run usermanager. Fix each stop at its producer: cohost (`vendor/cohost`, then re-mint), VS's core or the shims.
   Repeat until the four probes answer.
2. Speed, which is needed for the 5-minute bar:
   - The Java prelude is not served: about 60 java.* shim namespaces compile in every session. The lists are in
     `k6-probes/`. Append `java-prelude-unserved.txt` (119 files) to `toolchain/eve-closure.txt`, then eve-mint
     `java-prelude-mint-list.txt` (137 files) into `records/`. These must go together: a listed file without records
     refuses the stream.
   - `compose`'s Java-library scan runs once per compose and the compile composes four times: 52 s, 24 s and 7 s in
     run 11. `java.vs` `java-regs` memoizes per (file, wanted names), so each library misses; memoize per file.
   - THE SESSION ran at about 3.6 library forms a second in run 11 (7.3 in run 10, which had no background build
     competing).
3. The dev image has one unresolved callee: `clojure.edn/read-string` in `clo-4cb31c86f1c41aee` (cohost.hosts.vs
   `:edn-read-string`).
4. Landing K6: merge main, re-seed the front, Tier 2 (`scripts/gate-battery`, `scripts/host-smoke`), release
   refreeze/cut/push (origin and `VS_RELEASE_REMOTE`), packs and pins (Agent C), `check-pin`, fast-forward main.
   Then Q7 and T7, both measured but not landed:
   - Q7: 0.343/0.509/0.508/0.508 ns/op, build 11 s.
   - T7: thin/base ×0.778/×0.906, stored ×0.811/×1.141, first build +19.5/+30.3 s, VS/JVM 9.9→8.2, 10.7→6.0.

## 2026-12-11/12 night (cohost)

- Bootstrap of the K-row fix (0c3d963): step 1 3a011aeb18e (core.vs, analyzer.vs at main's text) landed pair dabc8768
  (5904525e6e3); harvest f21dfbd1aad (stale 0); step 2 b1e9c179cbb restored the K6 core.vs/analyzer.vs (420bfd0cc27's
  naming); s2 pair fe944117 (6f1b47886c0); 9b1d7b00842 prog-h-ns-own redirect; s3 pair 62c8c29c46a19627, core
  bb2d7ce69c179ee3 (7e946197b9d; speed ratio 1.00, callees CLEAN).
- TOOL-CORE: every tool compile a land runs must run with VS_CORE=vs (runtime leg 9debc604e1d, callees and dev
  byform-link 1fe0dec7e12). The default core in a tool compile made giant modules and cc1 exit 73 / OOM.
- toolchain/speed-probe.vs is main's text again (80ef4d14015): the K6 port ran over 220 s a run and tripped the land's
  price stop at 775 s.
- Dev seal RUN-TRIP form 1018 cohost.shim/PersistentTreeSet-create: cohost.core had been minted alone on main's
  family-less dev image. Fixed by the K6 procedure: family records out (ca5804bda79), corpus-only dev image
  374a2f07 (e452f9c31a0), family minted whole (c34924390c3), dev image aac458ffe41024fa with the family
  (148780086dd, rc 0, 5m53s, 12:07 AM ET).
- MEASURED: do not remove the family's records by hand before eve-mint. eve-mint removes them itself and carries
  provenance across the removal. With them already gone (first write, famint.log) it carried 0 and the check read
  5194 unverified (stale). Restoring them in the work tree and resuming the write (EVE_MINT_RESUME=1) carried 3898:
  RECORDS-CHECK 24632 · stale 0 (famint2.log, 12:00 AM ET). The builder of record is the plurality minter
  (records/check bor-arg is nil at every caller); there is no pointer to move.
- MEASURED 12:08 AM ET (strmap.log), default core: (str #'map) -> #'clojure.core/map; (= (resolve 'clojure.core/map)
  (resolve 'map)) -> true; (+ 1 2 3) -> 6.
- At 12:24 AM ET something outside this lane deleted the two tracked dirs records/eve.crypto/out and
  records/eve.crypto-io/out (20 files) during um1. Restored from HEAD; a cleaner that sweeps directories named out
  must not touch records/.
- um1 (first launch on a new dev image, 12:08 AM ET): compose 40 s; vs-aot of valuescript-dev.wasm took 2148 s (26
  C files, 354 MB; four parallel cc1 were OOM-killed at 12:23 AM ET when box load reached 39, then serial). That native
  build belongs at land time, not at the first launch.
