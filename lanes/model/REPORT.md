# W1-A the model — REPORT (finishing lane under Coordinator reply 2026-11-29 01:13 ET; venue: Grok box)

GATE MET at claude/bazel-w1-model @ becf6692388b1f91c5cc0a49d4f65d92ecb9b4cb (01:30 ET).

Lane: # Brief — Wave 1 Lane A: the model (bazel.vs.edn schema, validator, lockfile)
Gate: Gate: suite green in the session, records check clean, branch pushed + ls-remote read-back.

(1) Suite (01:30 ET, same tip): VS_ENGINE=wasmtime bin/vs test -v 'test/vs/build_model_test\.vs$'
    PASS vs/build_model_test.vs (51 passed, 0 failed) · VS-TEST: files=1 pass=1 fail=0 walled=0 (load1 1.12).

(2) Records (01:33 ET, same tip): compiled toolchain/records.vs under wasmtime --dir /::/ from the tree root
    RECORDS-CHECK: definitions 18634 · stale 0 · doubled 0 · untagged 0 · unpriced 0 (exit 0, 71 s, load1 0.77, nice 19, box big-job lock held). The new namespaces carry no records (W0-B ruling).

(3) The 1 failing test at 9d74c5c5a4 was deftest label-parsing, testing "a name defaults to the package's last segment":
    FAIL: (= {:repo nil, :package "src/vs", :name "net", :label "//src/vs/net"} {:repo nil, :package "src/vs/net", :name "net", :label "//src/vs/net"})
    Cause: the test's expected literal, not parse-label. Bazel //p ≡ //p:<last segment of p>, so parse-label correctly returns :package "src/vs/net". Fix commit becf669238 (test/vs/build_model_test.vs:54). Nothing was loosened (still an exact = over all four keys). No producer code changed.

Branch: claude/bazel-w1-model @ becf6692388b1f91c5cc0a49d4f65d92ecb9b4cb (ls-remote read-back equal; fast-forward from 9d74c5c5a4).

## The failing test — provenance
Tree: claude/bazel-w1-model @ 9d74c5c5a4 (fresh single-branch clone, /workspace/bazel-vs-impl/lanes/model/work). Tools: wasmtime 45.0.1 (/home/box/.local/bin), bin/vs → scripts/vs-wasm-leg (VS_ENGINE=wasmtime), builder src/vs/kernel/wasm/valuescript.wasm at that tree. Fresh repro: build_model_test 50 passed, 1 failed (Toby's banked count, re-derived). The one failure (bin/vs run test/vs/build_model_test.vs):
  FAIL: (= {:repo nil, :package "src/vs", :name "net", :label "//src/vs/net"} {:repo nil, :package "src/vs/net", :name "net", :label "//src/vs/net"})
  in deftest label-parsing, testing "a name defaults to the package's last segment".

## Root cause and fix
The producer of the wrong value was the test's own expected literal, not parse-label. For //src/vs/net there is no ':', so the package is src/vs/net. Bazel's grammar says //p means //p:<last segment of p>, so the name is "net". parse-label returns exactly that, as its docstring says ("A missing :name defaults to the package's last segment"). The expected literal contradicted its own testing string: package "src/vs" has "vs" as its last segment, yet it expected name "net". Fixed in test/vs/build_model_test.vs:54 by expecting :package "src/vs/net". The assertion is still an exact = over all four keys; nothing was loosened or skipped. No producer code changed. The plan (§3.1) does not pin label package semantics; I chose Bazel's grammar.

Discriminator: Bazel label grammar plus the docstring of build-model/parse-label. vs.toolchain.build-gen only ever emits //<dir>:<ns> labels (explicit name), so no other consumer depends on the default-name case.

## Scope
Touched: test/vs/build_model_test.vs (one line). Not touched: vs-wasm-leg, the analyzer, the core, the kernel, the records format. No Bazel. The one >60 s leg was the records check (71 s, nice 19, load1 0.77). The job queue router was reported down. I note the leg here for the coordinator.
Base note: the branch descends from f739af1e (Wave 1 base), not db4f8f98; the difference is one docs-only commit (C7-STATUS.md). Not merged: landing is stream 1's.
