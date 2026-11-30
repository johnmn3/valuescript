# W4-A (TeaVM rule) — box gate re-derivation, seat cohost — 2026-11-29, 5:15–5:27 PM ET

Taken over from teavm-driver (coordinator 2026-11-29 5:14 PM ET). teavm-driver's 2:36 PM ET claim of box gates a–d
was NOT copied: every number below was re-measured on the box from a fresh fork clone and the branch tree.
No Bazel ran on the box. The Bazel half of (a) and (d) is the venue job W4A-1 (job-requests/W4A-1.md).

Branch: `claude/bazel-w4-teavm-b`, cut from `claude/bazel-w4-teavm` @ b85aa704c230063f5e66263253b26a96ddafb371;
integration `claude/zealous-lamport-t99phl` @ ae99ee3df7abb990b1cdf1fd6916c63868a435cf merged at f1212b682a.
That merge had one textual conflict, in generated output only (build/targets.edn, "do not edit"). It was resolved at
the producer: `build-gen.vs /` -> 522 targets (integration's 521 + vs.toolchain.build-tags-java), then
`build-starlark.vs /` (54 files, tree stamp adc114de…). `check-build-gen-fresh.vs /` -> PASS on both halves.

Tools on the box: openjdk/javac 21.0.13.1, node v24.22.1, wasmtime 45.0.1, wasm-objdump 1.0.39 (wabt). Load at start was
4.56 / 3.48 / 2.73.

## Sister runtime (fresh)
Fresh blobless clone of johnmn3/atom.broker `lane-m/teavm-c1-j6-transferto` @ 0068983caef63043ecf2267944e05a2c00773754
(ls-remote 5:17 PM ET), sparse `/multi-bodied/teavm/` only (non-cone, so no root files). `git diff --stat 8023e82a 0068983c`:
TReader.java +19, test/fork-transferto.sh +48, test/transferto/TransferTo.java +41, and nothing else.
fetch-fork-upstream.sh + the Gradle relocateJar set (box-logs/fork-build.log), GRADLE-EXIT 0, WALL-SEC 23 (warm cache):
| jar | bytes | sha256 | vs W3-D-4 |
|---|---|---|---|
| core-0.14.1-c1.jar | 3,006,675 | 1a7dff0dbd2efccfe38f98e3639fdba6fc4820a9f54f7e1953fa7311779ead63 | identical |
| classlib-0.14.1-c1.jar | 17,731,535 | 93024ff1b39d474efaddaab127ed49a83fbd0d9d3daab28aafa6c443ffa1b0cc | changed (b37b3ba5… → the TReader fix) |
| tools/core core-0.14.1-c1.jar | 68,350 | b3453446c1de2a63d73bc463b824d7a672947a1f363c6f8bc74ed111b82d045e | identical |
These equal the extension's _PINNED map (bazel/rules_vs/teavm/extensions.bzl).

## Gates (fixture test-fixtures/build/mini/java/mini/TimeFiles.java, java.time + java.nio.file)
| gate | box re-derivation | log |
|---|---|---|
| (a) builds to wasm | The rule's actions 1–3 outside Bazel (entry.java.tpl → javac --release 21 → TeaVMRunner -t wasm-gc -O 2): 244 classes, 2823 methods, classes.wasm **122,848 B, da4e62f8de42aca49fd49aec2aa7e484f3e1e979ba196dbbac082f9a9270f822**. This equals toolchain/fixtures/teavm-timefiles.wasm. *Under host Bazel on the venue: W4A-1.* | det-run1.log |
| (b) index = crossing surface | teavm_shim.vs → crossing 24, unattributed 0, findings 0; shim 46f3087f…, equal to examples/miniature/expected. teavm_gate.vs GATE-B: module function imports 24, index 24, missing 0, extra 0. Independent parser (wabt wasm-objdump): 24 function imports (+ env.memory, which is not a call) give the same set as the index's 24 :import, both directions empty, 0 duplicates. Doctored index: minus putcharStdout → FAIL missing 1; plus teavmDate/getYear → FAIL extra 1. | gate-bc.log, gate-bc-doctored.log, b-*.txt |
| (c) inferred ⊇ proven | build_proof over the built module: 25 imports, 0 unknown, proven {vsx:host, wasi:cli/stdout, wasi:clocks/wall-clock} = inferred (caps 7ea8a0ac…), proven−inferred ∅, headroom 0. Doctored caps minus wall-clock → FAIL proven-not-inferred [wasi:clocks/wall-clock]. | gate-c.log, gate-bc*.log |
| (d) build-twice | Run 1 forward javac order in the lane work dir; run 2 reversed order in a separate tmp dir; fresh JVMs: wasm da4e62f8… ×2, shim 46f3087f… ×2, caps 7ea8a0ac… ×2. Run 3: javac output jar'd, and the runtime staged exactly as W4A-1 stages it (20 renamed jars, Bazel's sorted-glob classpath order) → da4e62f8… again. *Under Bazel in two output bases: W4A-1.* | det-run{1,2,3}.log, shim-run{1,2}.log |

Tests on the wasmtime leg (`bin/vs test -v 'vs/(build_tags_java|build_proof|toolchain_wasm)_test'`): build_proof 27/0 ·
build_tags_java 37/0 · toolchain_wasm 70/0 · VS-TEST files=3 pass=3 fail=0 (84 s).
Probe (teavm/testdata/probe): classes.wasm 124,454 B 7e4901403cb0…, equal to toolchain/fixtures/teavm-probe.wasm.

## Corrections banked (discriminators)
- **Probe expected/ label.** The old files said `:label "//bazel/rules_vs/teavm/testdata/probe:probe"`. The rule's
  _gen_label uses label.package relative to the rules_vs module, which gives `//teavm/testdata/probe:probe`. The
  regeneration differed only in that string. Fixed at 9f4429d023.
- **teavm-driver's draft W4A-1 (box lanes/w4a/JOB-W4A-1.md, never pushed)** would have failed on the venue for these reasons:
  (1) It used `cd bazel/rules_vs && bazel build //teavm/testdata/probe:probe`. rules_vs's MODULE.bazel has no
  vs.tree tag, so vs/extensions.bzl _vs_impl would fail with "exactly one vs.tree(path=...)… got []" even
  when VS_TREE is set. This was read from the code, not run: the comprehension runs over tags, and there are none. W4A-1 builds from examples/miniature, which carries vs.tree.
  (2) It said to copy the fork-classpath.sh jars into one dir, but four of them are named core-0.14.1-c1.jar and two
  are named impl-0.14.1-c1.jar. W4A-1 renames each by module path; the pin names core-, classlib-, tools-core-.
  (3) Its probe .edn diff would have failed on the label (above).
- The atom.broker clone is sparse **non-cone**, so the root files (including CLAUDE.md) are not checked out. A
  cone-mode sparse checkout writes root files; this box's first clone did, and it was switched to non-cone before
  any build. The file was never opened.
