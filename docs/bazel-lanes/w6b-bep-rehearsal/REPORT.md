# W6-B host dispatch — W6B-1 box rehearsal (ds-lanes)

Branch `claude/bazel-w6b-bep-rehearsal`: claude/bazel-w6-prep @ dcfde2f2b1 + claude/bazel-w4-teavm-b @ 1128747c21 (merge
7fd7e2d687; generated-file conflicts resolved by regeneration) + the producer fix 36fa7643b5. Assignment: Coordinator
11:02 PM ET (bazel-grok/ds-lanes 7a6a7c419a), John t215u 22:59 ET. Bazel was not run on the box (John's standing rule);
the real Bazel build is the venue job JOB-W6B-1.md beside this file.

## What the rehearsal found (producer bugs, fixed at vs.build-dispatch with failing-first tests)
Read against build_event_stream.proto (bazel release-8.4.0) and Bazel's JSON writer (proto3 JsonFormat, defaults omitted):
1. A failed ActionExecuted / TargetComplete carries **no "success" key** → the old parser classed a failed action
   :building and ignored a failed target.
2. ActionExecuted.label is deprecated; the label is in id.actionCompleted → old notes had :label nil.
3. primaryOutput / stderr are **File messages** ({name uri pathPrefix}) → old install outputs were maps, logs empty.
4. There is no "strategy" field; cache hits show in strategyDetails[] (SpawnExec runner / cacheHit).
5. Successful actions are published only with **--build_event_publish_all_actions** → bazel-command now adds it;
   without it a cache-miss stream has no :building note and nothing installs.
6. A second build in the same output base executes nothing: the stream has only targetCompleted + namedSetOfFiles →
   now one :cached note whose outputs are the default output group (named sets resolved).
build_dispatch_test 122/0 (old code 104 pass / 18 fail on the six new deftests); the original toy fixtures stay green.

## The three fixture outcomes (Bazel 8-schema fixtures test/vs/fixtures/bep/bazel8/, driver toolchain/w6b-bep-notify.vs, box 00:08 ET)
| stream | notifications | REPL route (engine-routes → dispatch-action → install!) | verdict |
|---|---|---|---|
| miss.jsonl | :building ×3 (Javac, TeavmCompile, TeavmShimIndex), label //:mini_java_teavm | :host :built, 3 outputs (classes.wasm, shim, caps), 1 install | PASS expect :building |
| cached.jsonl | :cached ×1 "action cache (no action executed)" | :host :built, 3 outputs, 1 install | PASS expect :cached |
| failure.jsonl | :failed ×2 (TeavmCompile action + target; log carries the stderr path + failureDetail) | :host :failed "host Bazel dispatch failed", 0 installs | PASS expect :failed |
Negative control: failure.jsonl --expect building → FAIL, exit 1.

## Box verification at 36fa7643b5
Battery (the W6-prep 22 files + build_tags_java): 23 files, 1841 passed / 0 failed; check-build-gen-fresh PASS ×2;
check-key-table 530/530. vs.build-dispatch has no records (unharvested new namespace), so records are unchanged.

## Hand-off
eve-release (claude/bazel-w6-gate): merge 36fa7643b5 and use JOB-W6B-1.md's block as the W6-B leg. w6-gate.vs's W6-B
check "installed" (ends-with classes.wasm) holds on real streams only with this fix (outputs are now paths).
compiled-hosts (claude/bazel-w6-host-dispatch): the producer of build_dispatch.vs — merge 36fa7643b5; the filed W6B-1
argv needs --build_event_publish_all_actions.
