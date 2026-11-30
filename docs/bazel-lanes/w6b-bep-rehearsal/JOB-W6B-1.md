# JOB REQUEST W6B-1 — W6-B host dispatch: a real Bazel build of the miniature's TeaVM target, BEP → session notifications

Filed by ds-lanes, 2026-11-29 00:08 ET (Coordinator reply 11:02 PM ET 2026-11-29 on bazel-grok/ds-lanes @ 7a6a7c419a: "W6-B host
dispatch drafted JOB W6B-1 … Rehearse it … a real Bazel build of the miniature whose BEP stream drives the session
notifications {:building :cached :failed}. Post the three fixture outcomes and hand the command to eve-release for the
W6 gate job"; John t215u 22:59 ET). Companion to compiled-hosts' filed W6B-1 (claude/bazel-w6-host-dispatch @ a5b7f23ef3, w6b-parse-bep): that filing's argv lacks --build_event_publish_all_actions and its parser is the pre-fix one, so on real Bazel 8 output its miss run surfaces no :building, its cached run no :cached, and the installed paths are File maps — run THIS block, or that one after merging 36fa7643b5 and adding the flag.
Receipt request only. Bazel never runs on the ds-lanes box (John's standing rule), so the "real Bazel build" half is this
venue job; the box rehearsal is the driver over Bazel 8-schema streams (REPORT.md beside this file).
VENUE: J, bilbo or frodo, whichever runs first (John t212u/t213u: the longest jobs go there). For eve-release: this block
is the W6-B leg of the single W6 gate job (claude/bazel-w6-gate); paste it as-is with <R> = that job's checkout if the
gate branch has merged 36fa7643b5 (or run it from this pin).

Gate (IMPL-PLAN §5 W6-B): "A cache-missing TeaVM action dispatched from the REPL completes via host Bazel and installs;
BEP events surface as session notifications."

1. **What runs** (one shell, logged to `$VA/w6b-1.log`; Bazel 8 via Bazelisk; JDK 21, wasmtime 45.0.1, gcc on PATH)
   ```
   set -uo pipefail
   VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/w6b-1}
   case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA (protected J path)"; exit 3 ;; esac
   mkdir -p "$VA" && cd "$VA"
   SHA=36fa7643b50d2b154c06026a16abbd1c4eef5446     # johnmn3/valuescript claude/bazel-w6b-bep-rehearsal
   git clone -q --filter=blob:none https://github.com/johnmn3/valuescript.git valuescript
   git -C valuescript checkout -q "$SHA" && test "$(git -C valuescript rev-parse HEAD)" = "$SHA"
   R=$VA/valuescript
   # TeaVM sister runtime: reuse W4A-1's staged dir if present (its three pinned jars are checked by the
   # @teavm_runtime extension anyway), else stage it with W4A-1's block "stage the TeaVM sister runtime" verbatim
   # (lanes/teavm-rule/job-requests/W4A-1.md in <R>, the fork at 0068983caef63043ecf2267944e05a2c00773754).
   D=${D:-$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/w4a-1/teavm-runtime}
   test -d "$D" && ls "$D" | wc -l && (cd "$D" && sha256sum core-0.14.1-c1.jar classlib-0.14.1-c1.jar tools-core-0.14.1-c1.jar)
   cd "$R" && export VS_ENGINE=wasmtime && E=bazel/rules_vs/docs/evidence/venue-w6b && mkdir -p "$E"
   bin/vs run bazel/rules_vs/tools/key_harness.vs --check      # warm-up before Bazel hashes the tree
   cd "$R/bazel/rules_vs/examples/miniature"
   FL="--repo_env=TEAVM_RUNTIME_DIR=$D --action_env=HOME --action_env=PATH --java_language_version=21 --tool_java_language_version=21 --java_runtime_version=remotejdk_21 --tool_java_runtime_version=remotejdk_21"
   OB=$VA/ob; rm -rf "$OB"
   # the argv vs.build-dispatch/bazel-command builds (W6B-ARGV in each driver log), plus W4A-1's flags
   B="--build_event_publish_all_actions --color=no"
   # (1) cache miss: fresh output base
   bazel --output_base="$OB" build --build_event_json_file="$R/$E/bep-miss.json" $B $FL //:mini_java_teavm > "$R/$E/build-miss.log" 2>&1; echo "exit $?" >> "$R/$E/build-miss.log"
   # (2) same output base again: every action hits the action cache, none executes
   bazel --output_base="$OB" build --build_event_json_file="$R/$E/bep-cached.json" $B $FL //:mini_java_teavm > "$R/$E/build-cached.log" 2>&1; echo "exit $?" >> "$R/$E/build-cached.log"
   # (3) a real failure: break the Java source, build, restore (git checkout; nothing is committed)
   J=$R/test-fixtures/build/mini/java/mini/TimeFiles.java; test -f "$J" || J=$(readlink -f java)/mini/TimeFiles.java
   printf '\nclass Broken { int x = ; }\n' >> "$J"
   bazel --output_base="$OB" build --build_event_json_file="$R/$E/bep-failure.json" $B $FL //:mini_java_teavm > "$R/$E/build-failure.log" 2>&1; echo "exit $?" >> "$R/$E/build-failure.log"
   git -C "$R" checkout -- "$J" && git -C "$R" status --porcelain -- "$J" | wc -l     # expect 0
   bazel --output_base="$OB" shutdown
   # drive each stream through vs.build-dispatch (dispatch-plan + the REPL route engine-routes → dispatch-action → install!)
   cd "$R"
   for x in miss:building cached:cached failure:failed; do
     bin/vs run toolchain/w6b-bep-notify.vs "$E/bep-${x%%:*}.json" --label //:mini_java_teavm --expect "${x#*:}" \
       --out "$E/notes-${x%%:*}.edn" 2>&1 | tee "$E/notify-${x%%:*}.log"
   done
   sha256sum "$E"/bep-*.json > "$E/SHA256SUMS"
   ```
2. **Staged from**: johnmn3/valuescript, `claude/bazel-w6b-bep-rehearsal` @ `36fa7643b50d2b154c06026a16abbd1c4eef5446` (ls-remote verified at filing):
   claude/bazel-w6-prep @ dcfde2f2b1 + claude/bazel-w4-teavm-b @ 1128747c21 (W4-A, W4A-1 venue PASS) + the BEP fixes.
3. **Needs**: as W4A-1 (Bazel 8, JDK 21, rules_java/remotejdk_21 at fetch, the TeaVM runtime dir); one output base;
   ~15–25 min cold (the @vs tree hash + TeaVM compile), the cached and failure builds are seconds.
4. **Outputs** under `<R>/bazel/rules_vs/docs/evidence/venue-w6b/`: bep-{miss,cached,failure}.json, build-*.log,
   notify-*.log, notes-*.edn, SHA256SUMS. Return through the receipt; if pushed, only to `claude/bazel-w6b-bep-rehearsal`.
5. **Expected** (box rehearsal over Bazel 8-schema streams, 36fa7643b5):
   - notify-miss.log: `W6B-NOTE :building //:mini_java_teavm TeavmCompile …` (plus Javac / TeavmShimIndex),
     `W6B-ROUTE :host outcome :built … installer-calls 1`, `W6B-INSTALL {:label "//:mini_java_teavm", :outputs [".../mini_java_teavm.teavm/classes.wasm" ".../mini_java_teavm.teavm.shim.edn" ".../mini_java_teavm.teavm.caps.edn"] …}`,
     `w6b-bep-notify: PASS //:mini_java_teavm expect :building`.
   - notify-cached.log: `W6B-NOTE :cached //:mini_java_teavm - "action cache (no action executed)"`, one install,
     `PASS … expect :cached`.
   - notify-failure.log: `W6B-NOTE :failed //:mini_java_teavm Javac …` (the broken source fails javac before TeaVM),
     `W6B-ROUTE :host outcome :failed … installer-calls 0 · host Bazel dispatch failed: //:mini_java_teavm`,
     `PASS … expect :failed`.
   A FAIL line is a measurement: the stream's shape differs from the parser's reading of build_event_stream.proto —
   keep the bep-*.json, it is the fixture the producer fix needs.
6. **Receipt fields**: Bazel version; exit of each build; the three verdict lines; W6B-ROUTE lines; SHA256SUMS.
