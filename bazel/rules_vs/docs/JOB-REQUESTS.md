# W3-C PREP — JOB REQUESTs (format: toby/bazel-plan docs/bazel-plan/JOB-QUEUE.md)

Monorepo layout (John, 2026-11-29 07:22 ET): rules_vs is `bazel/rules_vs/` in johnmn3/valuescript; the fixture is
`bazel/rules_vs/examples/mini/` and points `@vs` at the checkout it sits in (`vs.tree(path = "../../../..")`), so the
venue stages ONE checkout and needs no `--repo_env=VS_TREE`. W3C-1 is filed in the mailbox (bazel-grok/compiled-hosts
UPDATES.md) with the staged sha; this file carries the text. No key-equality comparison runs (W3 hold).

---

## JOB REQUEST W3C-1 — vs_library on the fixture under venue Bazel (rule emits artifact + manifest stub; worker reuse under Bazel; @deps fetch; engine-A key outputs collected, not compared)

To: Toby. Lane: W3-C (rules_vs core). One heavy leg.

1. **What runs** (`<R>` = the venue checkout of the staged sha):
   ```
   cd <R> && VS_ENGINE=wasmtime bin/vs run bazel/rules_vs/tools/key_harness.vs --check   # warm-up: builds src/term/hosts/c/vs-embed once, BEFORE Bazel hashes the tree
   cd <R>/bazel/rules_vs/examples/mini && mkdir -p ../../docs/evidence/venue
   bazel build --action_env=HOME --action_env=PATH --strategy=VsLibrary=worker \
     --worker_verbose --worker_max_instances=VsLibrary=1 --worker_max_multiplex_instances=VsLibrary=1 \
     --output_groups=+vs_keys,+vs_units //src/... //:deps_probe 2>&1 | tee ../../docs/evidence/venue/build1.log
   bazel build --action_env=HOME --action_env=PATH --strategy=VsLibrary=worker \
     --output_groups=+vs_keys,+vs_units //src/... //:deps_probe 2>&1 | tee ../../docs/evidence/venue/build2.log
   ls -la "$(bazel info output_base)/bazel-workers/" > ../../docs/evidence/venue/workers.txt
   cp -rL bazel-bin/src ../../docs/evidence/venue/bin
   ```
2. **Staged from**: johnmn3/valuescript, branch `bazel-grok/compiled-hosts-rules-vs`, the full sha given in the
   mailbox filing (ls-remote verified at filing).
3. **Needs**: W3-A's venue: Bazelisk + Bazel 8.x on PATH, output base on the big disk; 2+ cores, 4 GB; network at
   fetch (rules_java 8.6.1 — placeholder pin, W3-A may substitute its venue pin; 4 Maven jars sha256-pinned in
   examples/mini/build/deps/deps_lock.json; a remote JDK); on PATH: wasmtime 45.0.1, gcc, node, git.
   Expected: 10–20 min first build (the `@vs//:vs_tree` glob hashes ~100k tree files once; the worker's first VS
   compile ~30–40 s), seconds for the second.
4. **Outputs** (committed back to the lane branch under `bazel/rules_vs/docs/evidence/venue/`): build1.log (expect 5
   `VsLibrary` actions, one worker start, every `INFO: From VS leg …` line carrying ONE `vs-worker@<stamp>` with
   req#1..5; the 4 `deps_*` jars fetched), build2.log (0 actions executed), workers.txt, bin/** (5 targets'
   `.vsjar/` trees with `META-INF/vs/{artifact,caps}.edn`, `.vs.unit`, `.vs.key.edn`). Unit digests should equal the
   box's (docs/evidence/worker-pid-responses-monorepo.jsonl). Keys are collected only: the three-way comparison is
   the W3 gate, after Wave 2 is green.

---

## JOB REQUEST W3C-2 — THE WAVE-3 W3-C GATE on the venue: the miniature under host Bazel, worker reuse across builds, second build all hits, three-way key equality (supersedes W3C-1: if W3C-1 has not run, skip it)

To: Toby. Lane: W3-C (rules_vs core). One heavy leg. Needs W3-A's venue Bazel install first (queued per the 11:45 AM ET reply).

1. **What runs** (`<R>` = the venue checkout of the staged sha; every path below is inside `<R>`):
   ```
   cd <R> && export VS_ENGINE=wasmtime && E=bazel/rules_vs/docs/evidence/venue-w3 && mkdir -p $E
   bin/vs run bazel/rules_vs/tools/key_harness.vs --check            # warm-up: builds src/term/hosts/c/vs-embed BEFORE Bazel hashes the tree
   cd bazel/rules_vs/examples/miniature
   F="--action_env=HOME --action_env=PATH --strategy=VsLibrary=worker --output_groups=+vs_keys,+vs_units"
   bazel build $F --worker_verbose --worker_max_instances=VsLibrary=1 --worker_max_multiplex_instances=VsLibrary=1 \
     --execution_log_json_file=../../docs/evidence/venue-w3/exec1a.json //bazel/gen/src/mini:mini.core 2>&1 | tee ../../docs/evidence/venue-w3/build1a.log
   bazel build $F --worker_verbose --worker_max_instances=VsLibrary=1 --worker_max_multiplex_instances=VsLibrary=1 \
     --execution_log_json_file=../../docs/evidence/venue-w3/exec1b.json //bazel/gen/... 2>&1 | tee ../../docs/evidence/venue-w3/build1b.log
   bazel build $F --execution_log_json_file=../../docs/evidence/venue-w3/exec2.json //bazel/gen/... 2>&1 | tee ../../docs/evidence/venue-w3/build2.log
   ls -la "$(bazel info output_base)/bazel-workers/" > ../../docs/evidence/venue-w3/workers.txt
   cp -rL bazel-bin/bazel/gen ../../docs/evidence/venue-w3/bin
   cd <R>
   bin/vs run bazel/rules_vs/tools/engine_b_keys.vs test/fixtures/build/mini w3c-cas $E/engine-b.edn 2>&1 | tee $E/engine-b.log
   mkdir -p bazel/rules_vs/examples/miniature/build   # targets.edn's home is gitignored (build/) — absent in a clean checkout
   bin/vs run bazel/rules_vs/tools/gen_keys.vs test/fixtures/build/mini $E/generator.edn \
     bazel/rules_vs/examples/miniature/build/targets.edn 2>&1 | tee $E/generator.log   # 3rd arg: emit build-gen's targets model where the harness step below reads it
   D=bazel/rules_vs/docs/evidence/w3/ds-lanes-ENGINE-B-key-table.edn   # ds-lanes' engine-B table, committed copy of
   #   claude/bazel-w3-engineb-keys @ 7848c9431a (comment-only change over de882756; :keys unchanged) : test/vs/build/ENGINE-B-key-table.edn
   echo "15825d868e5aae9b883d79b3a188858082b67005dc8cd9095205d647bfd7fd1b  $D" | sha256sum -c - 2>&1 | tee $E/ds-table-sha.txt
   bin/vs run bazel/rules_vs/tools/key_harness.vs bazel/rules_vs/examples/miniature/build/targets.edn test/fixtures/build/mini \
     bazel/rules_vs/tools/worker.vs engine-a=$E/bin engine-b=$D engine-b-own=$E/engine-b.edn generator=$E/generator.edn \
     2>&1 | tee $E/harness.log   # engine-b = ds-lanes' published table; engine-b-own = rules_vs's engine_b_keys.vs, a cross-check
   ```
   (`w3c-cas/` is engine B's scratch tier-2 CAS: do not commit it.)
2. **Staged from**: johnmn3/valuescript, branch `bazel-grok/compiled-hosts-rules-vs`, the full sha given in the mailbox
   filing (ls-remote verified at filing).
3. **Needs**: W3-A's venue: Bazelisk + Bazel 8.x on PATH, output base on the big disk; 2+ cores, 4 GB; network at
   fetch (rules_java 8.6.1 — placeholder, no pin exists on integration or any W3 branch; W3-A may substitute its venue
   pin); on PATH: wasmtime 45.0.1, gcc, node, git. Expected 10–20 min (the `@vs//:vs_tree` glob hashes ~100k files once;
   the worker's first VS compile ~1–2 min; engine B ~100 s, generator ~65 s, harness ~40 s as measured on the box).
4. **Outputs** (committed back to the lane branch under `bazel/rules_vs/docs/evidence/venue-w3/`), and what passes:
   - build1a.log: 1 `VsLibrary` action (mini.core), `vs-worker@<stamp> req#1`; build1b.log: 2 `VsLibrary` actions
     (mini.unused, mini.app) answered by the SAME `vs-worker@<stamp>` as req#2, req#3 — worker reuse across two
     builds, no session restart (workers.txt: one VsLibrary worker log).
   - build2.log + exec2.json: 0 actions executed — second build all hits.
   - ds-table-sha.txt: `OK`. harness.log: `three-way PROVEN`, exit 0, 5 sources equal — engine A (Bazel's own `.vs.key.edn` outputs) =
     engine B (ds-lanes' published table AND rules_vs's engine_b_keys.vs run of the engine on the venue) = the generator key table, for mini.app 4df24fa7…, mini.core 685f3ee9…, mini.unused
     afce5592… (the box values; the venue must reproduce them byte-for-byte).

---

## JOB REQUEST W3C-3 — RE-RUN THE W3-C GATE in the converged miniature shape: W3-B's generator output (65f0138a, `load("//bazel/rules_vs/vs:defs.bzl")`) used unedited, plus its keys.edn as a sixth key source

To: Toby (from the venue seat). Lane: W3-C (rules_vs core). One heavy leg. W3C-2 passed on J at d8df138f in the old
shape (`@rules_vs//vs:defs.bzl` hand-carried). W3C-3 is the same gate with the generator's own output.
**Shape:** the workspace is still `bazel/rules_vs/examples/miniature`, its own module (bazel_dep rules_vs,
local_path_override ../..). `//bazel/rules_vs/vs:defs.bzl` resolves inside that module, to the re-export package
`examples/miniature/bazel/rules_vs/vs/`, which loads `@rules_vs//vs:defs.bzl`. Why it isn't the checkout root:
docs/REPORT.md, 2026-11-29 ~14:00 ET.

1. **What runs** (`<R>` = the venue checkout of the staged sha; all paths are inside `<R>`):
   ```
   cd <R> && export VS_ENGINE=wasmtime && E=bazel/rules_vs/docs/evidence/venue-w3c3 && mkdir -p $E
   bin/vs run bazel/rules_vs/tools/key_harness.vs --check            # warm-up: builds src/term/hosts/c/vs-embed BEFORE Bazel hashes the tree
   cd bazel/rules_vs/examples/miniature
   (tail -n +2 bazel/gen/gen.manifest | sha256sum -c -) 2>&1 | tee ../../docs/evidence/venue-w3c3/gen-manifest.txt   # generator output unedited
   bazel query --output=label_kind //bazel/gen/... 2>&1 | tee ../../docs/evidence/venue-w3c3/query.txt              # the generated load resolves
   F="--action_env=HOME --action_env=PATH --strategy=VsLibrary=worker --output_groups=+vs_keys,+vs_units"
   bazel build $F --worker_verbose --worker_max_instances=VsLibrary=1 --worker_max_multiplex_instances=VsLibrary=1 \
     --execution_log_json_file=../../docs/evidence/venue-w3c3/exec1a.json //bazel/gen/src/mini:mini.core 2>&1 | tee ../../docs/evidence/venue-w3c3/build1a.log
   bazel build $F --worker_verbose --worker_max_instances=VsLibrary=1 --worker_max_multiplex_instances=VsLibrary=1 \
     --execution_log_json_file=../../docs/evidence/venue-w3c3/exec1b.json //bazel/gen/... 2>&1 | tee ../../docs/evidence/venue-w3c3/build1b.log
   bazel build $F --execution_log_json_file=../../docs/evidence/venue-w3c3/exec2.json //bazel/gen/... 2>&1 | tee ../../docs/evidence/venue-w3c3/build2.log
   ls -la "$(bazel info output_base)/bazel-workers/" > ../../docs/evidence/venue-w3c3/workers.txt
   cp -rL bazel-bin/bazel/gen ../../docs/evidence/venue-w3c3/bin
   cd <R>
   bin/vs run bazel/rules_vs/tools/engine_b_keys.vs test/fixtures/build/mini w3c-cas $E/engine-b.edn 2>&1 | tee $E/engine-b.log
   mkdir -p bazel/rules_vs/examples/miniature/build   # targets.edn's home is gitignored (build/), so it is absent in a clean checkout (Toby's W3C-2 fix)
   bin/vs run bazel/rules_vs/tools/gen_keys.vs test/fixtures/build/mini $E/generator.edn \
     bazel/rules_vs/examples/miniature/build/targets.edn 2>&1 | tee $E/generator.log   # 3rd arg: build-gen's targets model, read by the harness below
   D=bazel/rules_vs/docs/evidence/w3/ds-lanes-ENGINE-B-key-table.edn   # ds-lanes claude/bazel-w3-engineb-keys @ 7848c9431a : test/vs/build/ENGINE-B-key-table.edn
   echo "15825d868e5aae9b883d79b3a188858082b67005dc8cd9095205d647bfd7fd1b  $D" | sha256sum -c - 2>&1 | tee $E/ds-table-sha.txt
   bin/vs run bazel/rules_vs/tools/key_harness.vs bazel/rules_vs/examples/miniature/build/targets.edn test/fixtures/build/mini \
     bazel/rules_vs/tools/worker.vs engine-a=$E/bin engine-b=$D engine-b-own=$E/engine-b.edn generator=$E/generator.edn \
     generator-table=bazel/rules_vs/examples/miniature/bazel/gen/keys.edn 2>&1 | tee $E/harness.log
   ```
   (`w3c-cas/` is engine B's scratch tier-2 CAS: do not commit it.)
2. **Staged from**: johnmn3/valuescript, branch `bazel-grok/compiled-hosts-rules-vs`, at the full sha in the mailbox
   filing (ls-remote verified at filing).
3. **Needs**: the same as W3C-2: J's Bazel 8.x, wasmtime 45.0.1, gcc, node, git; network at fetch. About 10–20 min.
4. **Outputs** go back to the lane branch under `bazel/rules_vs/docs/evidence/venue-w3c3/`. It passes when:
   - gen-manifest.txt shows 3 × `OK`, and query.txt lists 3 `vs_library rule //bazel/gen/src/mini:mini.{app,core,unused}`.
   - build1a.log shows 1 `VsLibrary` action, `vs-worker@<stamp> req#1`. build1b.log shows 2 actions answered by the SAME
     `vs-worker@<stamp>` as req#2 and req#3, so the worker was reused across builds (workers.txt: one VsLibrary worker log).
   - build2.log and exec2.json show 0 actions executed: the second build is all hits.
   - ds-table-sha.txt shows `OK`. harness.log reads `three-way PROVEN`, exit 0, with **6 sources equal**: spec, engine A
     (Bazel's `.vs.key.edn`), engine B (ds-lanes' table and engine_b_keys.vs on the venue), the generator (gen_keys.vs
     on the venue) and the generator's committed table (keys.edn). The values are mini.app 4df24fa7…, mini.core
     685f3ee9… and mini.unused afce5592…, as on the box (docs/evidence/w3-miniature-shape/harness.log) and J's W3C-2.
   - bin/src/mini/*.vsjar/META-INF/vs/caps.edn: `:caps/status :layer1` (the rvs.tagger Layer-1 tagger, fc0d85ef+), mini.app's
     `:leaf-facts` naming //src/mini:mini.core; all three `:aggregate-world #{}` (the miniature's VS namespaces are pure).
   - Also run the box suite on the venue checkout (cheap, no Bazel): `VS_LIB_ROOTS=$PWD/bazel/rules_vs/tools VS_TEST_DIR=bazel/rules_vs/test
     bin/vs test -v --jobs 3 2>&1 | tee $E/test.log`, which must read `files=5 pass=5 fail=0 walled=0`.

---

## JOB REQUEST W3C-4 (draft, unfiled; was "W3C-3 draft" until 13:55 ET) — THE SESSION as the worker backend

Purpose: host worker.vs's action in `session-start.vs serve` (IMPL-PLAN §3.5 "the fast-loop session is the
worker"). Needs the dev image: `vs build --dev-image <work>` (a `:redef` link; the tree's own price line says
618 s on a 4-core box). Held until W2-C names its session seam for engine B, so the worker and engine B
share one backend rather than two. No command is drafted yet on purpose: the seam is W2-C's to name.
