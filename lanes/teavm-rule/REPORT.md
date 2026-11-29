# W4-A — TeaVM rule — REPORT (seat cohost; 2026-11-29)

The lane was taken over from teavm-driver on the coordinator's 5:14 PM ET reply (mailbox c1ed62cf). teavm-driver's
W4A-1 filing was never pushed. This is the lane's one REPORT on the branch. Box detail is in BOX-GATES.md and
box-logs/, the venue job is in job-requests/W4A-1.md, and the W4-D hand-off is in HANDOFF-W4-D.md.

**Gate status: not done.** Legs (b) and (c) are green on the box, and the box re-runs them over the venue module.
Legs (a) and (d) need host Bazel on the venue. They are pending venue receipt W4A-1 (section 6).

Gate (verbatim, brief of 2026-11-29 2:12 PM ET): GATE (measured, all four legs): (a) the miniature's Java dep
(`test-fixtures/build/` — the tiny Java class using `java.time` + `java.nio.file`) builds to wasm under host Bazel
on the venue; (b) the shim index lists EXACTLY its crossing surface — every crossing call in the index, nothing in
the index that doesn't cross (assert both directions against the artifact); (c) the tagger's inferred set ⊇ the
Layer-2 proven set for that leg (`build_proof` over the built module; proven ⊄ inferred is W4-D's drift failure —
your lane proves the superset direction holds on the real fixture); (d) build-twice digests equal.

## 1. Base and branch
| what | sha |
|---|---|
| cut from `claude/bazel-w4-teavm` (teavm-driver's tip, untouched since) | b85aa704c230063f5e66263253b26a96ddafb371 |
| integration `claude/zealous-lamport-t99phl` merged | ae99ee3df7abb990b1cdf1fd6916c63868a435cf → merge f1212b682a1b7add83c6b72e2f303e4438121cfd |
| teavm_gate.vs + probe expected/ label fix (W4A-1's staged sha) | 9f4429d023dc6287c8f9de42f0e06be0bca6b82a |
| W4A-1 filing + BOX-GATES.md + box-logs | eb5f50b0c2183fef98641eb78420cc6c1f6565ce |

### targets.edn regeneration (the merge)
The merge produced one textual conflict, in `build/targets.edn`. That file is generated output with a "do not edit"
header, and both sides had added targets. No hand edit was made. I took the integration side and regenerated it with
the producers (vs compile + wasmtime 45.0.1 `--dir .::/` on the box):
- `build-gen.vs /` → `build-gen: 522 targets -> //build/targets.edn`. That is integration's 521 plus
  `//src/vs/toolchain:vs.toolchain.build-tags-java`. It differs from integration's file by exactly that one line.
- `build-starlark.vs /` → 54 files, tree stamp adc114de8a14c60d2cfc11f7eb5bcea2d683dcadfa1049d288b5dbc44731790c. The
  merge changed toolchain sources, so keys.edn, gen.manifest and src/vs/toolchain/BUILD.bazel moved.
- `check-build-gen-fresh.vs /` → PASS (targets half) and PASS (Starlark half), exit 0. `build-gen.vs / --check` →
  FRESH, and `build-starlark.vs / --check` → FRESH. I re-ran the check after 9f4429d023: PASS/PASS.

## 2. TeaVM sister at the lane's pin
- Fork: johnmn3/atom.broker `lane-m/teavm-c1-j6-transferto` @ 0068983caef63043ecf2267944e05a2c00773754, which is W3-D-4's
  pin 8023e82a plus `TReader.transferTo(Writer)`. `git diff --stat 8023e82a 0068983c` shows three files (TReader.java
  +19, test/fork-transferto.sh +48, test/transferto/TransferTo.java +41).
- Box clone: fresh, blobless, sparse **non-cone** `/multi-bodied/teavm/` (no root files are checked out).
  fetch-fork-upstream.sh, then the Gradle relocateJar set, gave GRADLE-EXIT 0 in 23 s with a warm cache. Load was
  3.52 at the start and 6.67 at the end.

| jar | bytes | sha256 | vs W3-D-4 (148 s on J) |
|---|---|---|---|
| core-0.14.1-c1.jar | 3,006,675 | 1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63 | identical |
| classlib-0.14.1-c1.jar | 17,731,535 | 93024ff1b39d474efaddaab127ed49a83fbd0d9d3daab28aafa6c443ffa1b0cc | changed from b37b3ba5… (the TReader fix) |
| tools/core core-0.14.1-c1.jar (staged as tools-core-0.14.1-c1.jar) | 68,350 | b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e | identical |

These equal `_PINNED` in bazel/rules_vs/teavm/extensions.bzl. A mismatch fails the @teavm_runtime fetch.

## 3. What the lane ships (rule side, from teavm-driver's commits, re-verified here)
- `bazel/rules_vs/teavm/defs.bzl`: `teavm_runtime` (adapts the W3-D sister_runtime jars to TeavmRuntimeInfo) and
  `teavm_library`. teavm_library has four actions: entry template, javac (rules_java), TeaVMRunner `-t wasm-gc -O 2`,
  and teavm_shim.vs. Its unit is `ns` by default. `_TIER3_ADMITTED = True` on the box build-twice evidence; the
  venue receipt is W4A-1.
- `bazel/rules_vs/teavm/providers.bzl`: TeavmInfo and TeavmRuntimeInfo (see HANDOFF-W4-D.md).
- `src/vs/toolchain/build_tags_java.vs` and `.edn`: the Java Layer-1 tagger and its table, read as data.
- `bazel/rules_vs/tools/teavm_shim.vs`: rule action 4.
- `bazel/rules_vs/tools/teavm_gate.vs`: gate legs (b) and (c) over any built module. This one is new from cohost.
- Targets: the real fixture `examples/miniature //:mini_java_teavm` (java/ → test-fixtures/build/mini/java), and the
  mechanics probe `@rules_vs//teavm/testdata/probe:probe`. Their expected outputs are checked in.

## 4. Gate legs: box evidence (re-measured by cohost 5:15–5:27 PM ET, not copied from the 2:36 PM claim)
Fixture: `test-fixtures/build/mini/java/mini/TimeFiles.java` (Instant.now + Files.writeString/readString).
Tools: javac/java 21.0.13.1, node v24.22.1, wasmtime 45.0.1, wabt wasm-objdump 1.0.39.

| leg | box result | box-logs/ |
|---|---|---|
| (a) builds to wasm | I ran rule actions 1–3 outside Bazel: 244 classes, 2823 methods, `classes.wasm` **122,848 B, sha256 da4e62f8de42aca49fd49aec2aa7e484f3e1e979ba196dbbac082f9a9270f822**. This equals `toolchain/fixtures/teavm-timefiles.wasm`. The "under host Bazel on the venue" part is **W4A-1**. | det-run1.log |
| (b) index = crossing surface, both directions | teavm_shim.vs gave crossing 24, unattributed 0, findings 0; shim `46f3087f5c8c130ea255b23eb66cbf00be25bb645ea1d6ef073306453e6efb99` (= expected/). teavm_gate GATE-B: module function imports 24, index 24, missing 0, extra 0. wabt `wasm-objdump` is an independent parser; it lists the same 24 function imports, with 0 differences either way. The 25th import is `env.memory`, which is not a call. Doctored controls: removing putcharStdout → FAIL missing 1; adding teavmDate/getYear → FAIL extra 1. | gate-bc.log, gate-bc-doctored.log, b-*.txt |
| (c) inferred ⊇ proven | `build_proof` over the module: 25 imports, 0 unknown, proven {vsx:host, wasi:cli/stdout, wasi:clocks/wall-clock}. Inferred (caps `7ea8a0ac1d4feace99ac106e30000947f649f5ce82e26f03df406735729465cd`) is the same set. proven − inferred = ∅, headroom 0. Doctored caps without wall-clock → FAIL, naming it. | gate-c.log, gate-bc*.log |
| (d) build-twice | Three runs all gave wasm da4e62f8…, shim 46f3087f… and caps 7ea8a0ac…: forward javac order in the lane work dir; reversed order in a separate tmp dir with fresh JVMs; and javac output jar'd with the runtime staged exactly as W4A-1 stages it (20 renamed jars, Bazel sorted-glob classpath). Two Bazel output bases are **W4A-1**. | det-run{1,2,3}.log, shim-run{1,2}.log |

The probe's `classes.wasm` is 124,454 B, `7e4901403cb0794fad81dcc6996868a377d8a6629c073dd67be473aa641a0f73` (=
toolchain/fixtures/teavm-probe.wasm). Its shim is d984f1e3… and its caps are 9cb750a8… (= expected/ after the label fix).
Tests (wasmtime leg): build_proof 27/0 · build_tags_java 37/0 · toolchain_wasm 70/0 (VS-TEST files=3 pass=3 fail=0).

## 5. Corrections banked (teavm-driver's unpushed draft, box lanes/w4a/JOB-W4A-1.md)
Each of these would have made the venue job fail. Each is fixed in W4A-1 or on the branch.
1. **No vs.tree from the rules_vs root.** The draft ran `cd bazel/rules_vs && bazel build //teavm/testdata/probe:probe`.
   rules_vs's MODULE.bazel carries no `vs.tree` tag, so `vs/extensions.bzl _vs_impl` fails with "exactly one
   vs.tree(path=...)… got []". It fails even with VS_TREE set, because the list comprehension runs over tags. I read
   this from the code and did not run it (no Bazel on the box). W4A-1 builds from `examples/miniature` (which has
   `vs.tree(path = "../../../..")`) and builds the probe as `@rules_vs//teavm/testdata/probe:probe`.
2. **Jar name collisions in the runtime dir.** fork-classpath.sh's jars include four named `core-0.14.1-c1.jar`
   (tools/core, core, jso/core, interop/core) and two named `impl-0.14.1-c1.jar`. Copying them into one dir loses jars.
   W4A-1 renames each one by module path (`tools-core-…`, `jso-core-…`, …). Those are the names `_PINNED` keys on.
3. **The probe's expected/ label.** The files said `"//bazel/rules_vs/teavm/testdata/probe:probe"`. `_gen_label` gives
   `//<label.package>:<name>` with the package relative to the rules_vs module, so the right label is
   `"//teavm/testdata/probe:probe"`. The box regeneration differed only in that string. Fixed at 9f4429d023.

Other notes:
- The atom.broker clone must be sparse non-cone. Cone mode always writes root files, including CLAUDE.md. My first
  box clone was cone and was switched to non-cone before any build; the file was never opened. W4A-1 uses non-cone.
- FIXED (doc text only): the `pin` doc example in providers.bzl's TeavmRuntimeInfo said `lane-m/teavm-c1-j6 @ 8023e82a…`.
  It now says `lane-m/teavm-c1-j6-transferto @ 0068983c…`, matching the real pin attribute (teavm/runtime/BUILD.bazel:
  `johnmn3/atom.broker@0068983caef63043ecf2267944e05a2c00773754`). Behaviour is unchanged. After the edit, buildifier
  --mode=check --lint=warn was clean and check-build-gen-fresh.vs / gave PASS on both halves. No Bazel ran.
- teavm-driver's commit 2b84b302b5 message says "50 JDK API rows". The table has 42 :api rows, 2 :findings and 14
  import attributions (teavm-driver's own correction, carried).

## 6. PENDING VENUE RECEIPT — JOB W4A-1
Filed 2026-11-29 5:30 PM ET: `lanes/teavm-rule/job-requests/W4A-1.md` @ eb5f50b0c2, staged at valuescript
9f4429d023dc6287c8f9de42f0e06be0bca6b82a and atom.broker 0068983caef63043ecf2267944e05a2c00773754. Toby runs it on J. The
lane does not wait on it. The last check found no receipt, on either toby/coordinator-updates (tip
ba3746996f, 5:29 PM ET) or bazel-grok/cohost.

| receipt field (J fills it) | box reference | J |
|---|---|---|
| LOAD-START / LOAD-END | — | _pending_ |
| FORK-WALL-SEC | 23 s (warm); W3-D-4 148 s on J | _pending_ |
| runtime core / classlib / tools-core sha256 | 1a7dff0d… / 93024ff1… / b3453446… | _pending_ |
| BUILD1-WALL-SEC / BUILD2-WALL-SEC | — | _pending_ |
| (a) mini classes.wasm sha256, size (build1) | da4e62f8… 122,848 B | _pending_ |
| (d) build1 vs build2: TWICE-EQUAL ×6 (mini + probe wasm/shim/caps) | equal ×3 runs | _pending_ |
| BOX-EQUAL ×6 (wasm vs fixtures, .edn vs expected/) | — | _pending_ |
| build1-again actions executed (expect 0) | — | _pending_ |
| (b)+(c) teavm_gate.vs on the venue module | GATE PASS (b) (c) | _pending_ |

**Gate claim rule:** I claim the gate only when (a) and (d) are green on J and the J run of teavm_gate.vs is PASS.
Bazel's javac (rules_java, remotejdk_21) is not the box's javac. A BOX-DIFF on the wasm combined with TWICE-EQUAL still
counts as a valid (d). If that happens, expected/ and the fixtures get refreshed from J's bytes, and _TIER3_ADMITTED
stays True. A TWICE-DIFF flips _TIER3_ADMITTED to False (tier-2-only, §7).

## 7. Waits on / consumed by
- **W4-D** consumes `TeavmInfo.caps` and `TeavmInfo.shim_index` (HANDOFF-W4-D.md).
- **W4A-1** (venue receipt): filed, not waited on.
- Wave 4 exit: the TeaVM leg sits in the same graph as the VS leg (examples/miniature has both vs_library targets
  under bazel/gen and //:mini_java_teavm).
