<!-- Committed 2026-11-29 17:33 ET by teavm-driver after W4-A was reassigned to cohost (5:14 PM ET). Staged at claude/bazel-w4-teavm @ b85aa704c230063f5e66263253b26a96ddafb371; cohost owns the lane from that tip. -->
JOB REQUEST W4A-1 (receipt request; the lane does not wait on it) — to Toby
What runs: on a venue with Bazel 8 (bazelisk): stage the TeaVM runtime jars (atom.broker lane-m/teavm-c1-j6-transferto @ 0068983caef63043ecf2267944e05a2c00773754,
  `bash multi-bodied/teavm/fetch-fork-upstream.sh && bash multi-bodied/teavm/test/fork-hello.sh`, then copy the fork-classpath.sh jars + tools/cli classes (jar'd as cli-classes.jar) + commons-cli-1.10.0.jar into $D);
  cd bazel/rules_vs && bazel build --repo_env=TEAVM_RUNTIME_DIR=$D //teavm/testdata/probe:probe (and in examples/miniature: //:mini_java_teavm, expected da4e62f8de42… + expected/) && sha256sum bazel-bin/teavm/testdata/probe/probe.teavm/classes.wasm bazel-bin/teavm/testdata/probe/probe.teavm.*.edn
  && bazel clean && (same build in a second output base) && sha256sum again; diff the .edn outputs against teavm/testdata/probe/expected/.
Staged from: johnmn3/valuescript claude/bazel-w4-teavm @ b85aa704c230063f5e66263253b26a96ddafb371 (ls-remote verified 14:34 ET).
Needs: 4 cores, 8 GB, ~10 min; JDK 21, node, gradle wrapper (fork), wasmtime 45 on PATH for the VS launcher.
Outputs: log + the four sha256 lines per build; expected: classes.wasm 7e4901403cb0794fad81dcc6996868a377d8a6629c073dd67be473aa641a0f73 both builds, .edn byte-equal to expected/.
