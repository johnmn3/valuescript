# W6+7 landing preview — composition and comparison (2026-11-30, ET)

Branch: bazel-grok/jolt-clj-body-w67-preview (jolt-clj-body lane; reassigned by the coordinator 3:18 AM ET).
Not claude/bazel-w67-landing-preview: that ref does not exist on origin (ls-remote 3:29 AM and ~4:10 AM ET), so
there is nothing to diff against; this lane does not push claude/*.

## Composition (each its own merge commit)
| step | input | commit here | conflicts |
|---|---|---|---|
| base | integration 9c8cd10153 (the `integration` ref itself is absent on origin; SHA = claude/bazel-main-merge-preview) | 9c8cd10153 | — |
| 1 | claude/bazel-w6-prep @ 92521fffab (pinned; branch tip 136fe7427c adds only docs/w6-prep/runs/battery-92521fff.out) | 5fd3a97880 | none |
| 2 | claude/bazel-w6-gate @ b65b5d38d1 | 9848817d4d | none |
| 3 | claude/bazel-w7-gate @ b687ca58a0 (fresh fetch: tip unchanged) | 085855c652 | generated only: bazel/gen/gen.manifest, bazel/gen/keys.edn (held at ours) |
| regen | build-gen 548 · build-starlark 55 (stamp d562d0129e) · build-proof --tree 383/0 unknown | bbe0f4480d | — |

## Catch-up features from bazel-grok/jolt-clj-body-consolidate @ ec283908c2 — NOT in this preview
| feature | source | where it lives (absent here) |
|---|---|---|
| W4-D/W7-A consumer jar caps | bazel-grok/jolt-clj-body-w7 @ 198f514371 (bbcf2432cc) | src/vs/toolchain/build_model.vs, test/vs/jar_consumer_caps_test.vs, docs/w4d-drift-budgets/w7-caps/ |
| W6B-1 job file + BEP parser | claude/bazel-w6-host-dispatch @ a5b7f23ef3 | docs/bazel-lanes/w6-host-dispatch/{JOB-QUEUE.md,job-requests/W6B-1.md}, toolchain/w6b-parse-bep.vs |
| basilisp-grant producer fixes/receipts | claude/bazel-w4-basilisp-grant @ 5ae0e446e2 | test/vs/lpy_{grant,narrow,prove,determinism}_test.vs, build_tags_py_test.vs, docs/bazel-lanes/w4-basilisp/ |
| go-jank fixes | claude/bazel-w4c-go-jank @ 4f254cccd0 (e34ea028b4, 5339c11556) | test-fixtures/build/w4c/jank/src/w4c/over_import.jank (em-dash), bazel/rules_vs/jank/defs.bzl, sister/extensions.bzl, cas-standin jank manifest, rules_vs_w4c_static_test.vs |
| W3-C VS tagger | bazel-grok/compiled-hosts-rules-vs @ c034a04be0 | bazel/rules_vs/tools/rvs/*, bazel/rules_vs/test/*_test.vs, worker split |
| W4-D enforcer receipts | bazel-grok/jolt-clj-body-w6-enforcer @ e67dfc0fab | docs/w4d-drift-budgets/w6-enforcer/ (docs only; the enforcer 763c8892fb IS in via the W6 gate) |
In: W6 enforcer 763c8892fb, W7-A jar caps d466e2883d / f1664e8705 (via the W7 gate).
Tree diff preview -> consolidate: 103 files, +2775/-440 (git diff --stat bbe0f4480d ec283908c2).

## Coordinator 4:15 AM ET (mailbox 856dd2952d): "make it a WAVE 7 landing preview" — 9c8cd10153 + claude/bazel-w6-gate @ b65b5d38d1 + claude/bazel-w7-gate
This tree already is that: claude/bazel-w6-prep @ 92521fffab is an ancestor of the W6 gate (merged there at 5386e8327e),
and the tree after merge 2 (9848817d4d) is byte-identical to b65b5d38d1. No `integration` ref with Wave 6 exists on
origin yet (ls-remote ~4:20 AM ET), so the base stays 9c8cd10153. The coordinator asked for the name
claude/bazel-w7-landing-preview; this lane pushes only bazel-grok/jolt-clj-body*, so the tree is here, to be
retargeted by someone permitted to push claude/*.
