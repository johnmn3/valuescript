# JOB REQUEST — addressed to Toby
# Lane: WAVE 6 GATE (W6-A install+reload, live :lpy · W6-B host dispatch of a TeaVM action · W6-C in-guest actions) — seat eve-release
# Job id: W6-GATE (coordinator 2026-11-29 11:02 PM ET; W6-B content 11:30 PM; W4-B 11:59 PM; ONE check-world! on landed Wave 4, 2026-11-30 12:32 AM ET; real-BEP producer pass 1:29 AM; W6 enforcer 1:43 AM; W6-A (2) re-file + runner fix 4:15/4:41 AM)
# STATUS: RE-FILED 2026-11-30 5:01 AM ET (supersedes the 2:45 AM ET filing at b65b5d38: W6-A (2) on the narrowed python.wasm abf6f368…, gate runner fails failed builds). Re-run W6-A (2); W6-B (2) too if the lane wants the runner fix on it. Wave 4 has LANDED (integration 9c8cd10153); run it now.
# The lane does not wait on it.
# Format: toby/bazel-plan docs/bazel-plan/JOB-QUEUE.md (modelled on lanes/teavm-rule/job-requests/W4A-1.md).
# One heavy leg (five parts, one shell). Run on J (not hatch, not the box). Never write under /home/john/j or any
# protected J path (docker, rescued, atom.broker, tatwd-*, collation-*, job-agent-runs, j-queue, /home/john/.local,
# ~/bn). Every clone is FRESH, in the venue area.

## 1. What runs

On J, run the block below in one shell, with stdout+stderr going to `$VA/w6-gate.log`. The gate tree is self-contained. It carries:
- the W4-A miniature (`examples/miniature`, `//:mini_java_teavm`);
- the W4-B workspace (`examples/lpy-mini`, `basilisp_library //:mini_paths`).

Both point `rules_vs` / `@vs` at this checkout, so no second clone is needed.

Prerequisites on J, both already staged for W4A-1 and W4-B-1:
- The TeaVM runtime dir: W4A-1's `$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/w4a-1/teavm-runtime`, at FORK_SHA.
- `LPY_PREFIX`: the CPython WASI prefix W4-B-1's re-file used (Lib/ + cross-build/wasm32-wasip1/python.wasm; canonical W3-D-2 digest `9a78637e…`); W6-A (2) narrows it to W4-B-3's `abf6f368…` before building (python3 + the in-tree `lpy-narrow` tool). If it is absent, run `docs/bazel-lanes/w4-basilisp/venue-bazel.sh` from the gate tree first; it rebuilds one into `/tmp/w4b-lpy`.

**Both Bazel parts need `--build_event_publish_all_actions`.** Without it, Bazel's BEP carries no event for a successful action, so dispatch has nothing to install.

```
set -uo pipefail          # not -e: every part runs and reports; PASS is read from the lines in §5
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/w6-gate}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA (protected J path)"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
SHA=903329008fc7e8c04b920bb6e092d750a0b421a3        # johnmn3/valuescript claude/bazel-w6-gate (code tip: landed Wave 4 9c8cd101 + w6-prep 92521fff + W6-B e3f90505 + W6 enforcer 763c8892 + gate runner fix f861bd72, regenerated 90332900)
FORK_SHA=0068983caef63043ecf2267944e05a2c00773754   # johnmn3/atom.broker lane-m/teavm-c1-j6-transferto (TeaVM runtime, as W4A-1)
echo "TOOLS bazel=$(bazel --version 2>/dev/null | head -1) java=$(java -version 2>&1 | head -1) wasmtime=$(wasmtime --version)"
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"

git clone -q --filter=blob:none https://github.com/johnmn3/valuescript.git gate
git -C gate checkout -q "$SHA" && test "$(git -C gate rev-parse HEAD)" = "$SHA" && echo "STAGED $SHA"
G=$VA/gate; cd "$G"; export VS_ENGINE=wasmtime VS_TEST_TIMEOUT=600; E=lanes/w6-gate/venue; mkdir -p "$E"
X=bazel/rules_vs/examples/miniature/expected

# --- 0. battery (receipt of the §5 box baseline) + freshness, key table, caps drift, build-proof, build-lock, records ---
S=$(date +%s)
bin/vs test -v -j 4 '(build_drift|build_jank|build_tags_go|build_twice|conformance|caps_ctor_gate|glj_grant|host_carrier_error_shape|host_check_world|host_error_shape|host_lower_carriers|host_lower|lpy_grant|lpy_narrow|lpy_w6_enforcer|rules_vs_w4c_static|lpy_prove|lpy_determinism|build_tags_py|w6b_teavm_rehearsal|build_tags_java|w6_lpy_rehearsal|w6_convergence|build_install|link_latency|build_dispatch|host_dispatch|cap|host_carriers|host_roots|host_bridge|host_feed|build_engine|repl_build|session_hook|build_gen|build_keys|build_cas|build_model|build_proof|build_starlark|build_starlark_fresh|bazel_parse_check|wave2_gate)_test' 2>&1 | tee "$E/battery.log"
echo "BATTERY-WALL-SEC $(( $(date +%s)-S ))"
bin/vs run toolchain/check-build-gen-fresh.vs 2>&1 | tail -2 | tee "$E/fresh.log"
bin/vs run toolchain/check-key-table.vs 2>&1 | tail -1 | tee "$E/keys.log"
bin/vs run toolchain/check-caps-drift.vs / 2>&1 | tail -1 | tee "$E/caps-drift.log"         # guest root '/' = the gate tree (bin/vs preopens the cwd at /)
bin/vs run toolchain/check-caps-drift.vs --root /test-fixtures/build/mini 2>&1 | tail -1 | tee "$E/caps-drift-mini.log"   # the miniature's 8 legs incl. //:mini_paths :lpy (enforced)
bin/vs run toolchain/build-proof.vs --tree / /build/proof.edn 2>&1 | tail -1 | tee "$E/build-proof.log"; git status --short build/proof.edn | tee -a "$E/build-proof.log"   # empty status = regenerates identical
bin/vs run toolchain/build-lock.vs verify /test-fixtures/build/mini 2>&1 | tail -1 | tee "$E/build-lock.log"
bin/vs run toolchain/check-build-lock.vs / 2>&1 | tail -3 | tee "$E/check-build-lock.log"
bin/vs run toolchain/check-build-lock.vs /test-fixtures/build/mini 2>&1 | tail -2 | tee -a "$E/check-build-lock.log"
bin/vs compile toolchain/records.vs -o "$VA/records.wasm" >/dev/null 2>&1
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ "$VA/records.wasm" check records 2>&1 | tail -1 | tee "$E/records.log"

# --- W6-C: in-guest route under grant; the grant-refusal fixture verbatim + host fallback; instance + startup world checks ---
bin/vs run toolchain/w6-gate.vs w6c 2>&1 | tee "$E/w6c.log"

# --- W6-A (1): the miniature's :lpy unit admitted, installed, reloaded under the official 5-name grant, :wait-crossing (DP-3) ---
bin/vs test -v w6_lpy_rehearsal_test 2>&1 | tee "$E/w6a-rehearsal.log"
bin/vs test -v lpy_w6_enforcer_test 2>&1 | tee "$E/w6a-enforcer.log"   # jolt-clj-body 763c8892: //:mini_paths :lpy :grant :enforced true (W6 check-world! + narrowed python.wasm aa68165b)

# --- W6-B (1): teavm-driver's rehearsal — TeaVM action 4 direct vs through vs.build-dispatch in-guest; out-of-grant refusals ---
bin/vs test -v w6b_teavm_rehearsal_test 2>&1 | tee "$E/w6b-rehearsal.log"
bin/vs run bazel/rules_vs/tools/teavm_shim.vs toolchain/fixtures/teavm-timefiles.wasm //:mini_java_teavm \
  src/vs/toolchain/build_tags_java.edn "$E/direct.shim.edn" "$E/direct.caps.edn" 2>&1 | tee "$E/w6b-direct.log"   # cwd-relative: bin/vs preopens only the cwd
cmp "$E/direct.shim.edn" "$X/mini_java_teavm.teavm.shim.edn" && echo "DIRECT-EQUAL shim" || echo "DIRECT-DIFF shim"
cmp "$E/direct.caps.edn" "$X/mini_java_teavm.teavm.caps.edn" && echo "DIRECT-EQUAL caps" || echo "DIRECT-DIFF caps"

bin/vs run bazel/rules_vs/tools/key_harness.vs --check            # warm-up (W3C/W4A-1): vs-embed built before Bazel hashes the tree

# --- W6-A (2) LIVE: host Bazel builds basilisp_library //:mini_paths (W4-B) as a CACHE MISS; its BEP through engine B; the .lpy.leg
#     installed; the dependent left reload-pending (:wait-crossing) ---
# RE-FILED 2026-11-30 (landing-lane HOLD 4:15 AM ET): the action input is the NARROWED python.wasm of W4-B-3, never the canonical
# blob. Canonical 9a78637e… + the grant patch stubs environ_* and traps in __wasm_call_ctors (J, exit 1). W4-B-3 (Toby's venue
# receipt 2026-11-29 9:45 PM ET, record lanes/venue-bazel/W4B3-REPORT.md on J): narrow_python_wasm.py on canonical
# 9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7 → abf6f368e9909948eabcaf7a08384c43734ed80c7ab1e6d02040b117645b69e1,
# 7,087,551 B, two builds equal, 28 preview1 imports, no environ_*/args_*; "grant-patched 0 imports", exit 0, unit 0b9603ff….
if [ -z "${LPY_PREFIX:-}" ]; then echo "LPY-PREFIX-MISSING: set LPY_PREFIX to the canonical CPython WASI prefix as for W4-B-1/W4-B-3 (or run docs/bazel-lanes/w4-basilisp/venue-bazel.sh), then rerun from here"; exit 4; fi
CANON_WASM=$LPY_PREFIX/cross-build/wasm32-wasip1/python.wasm
NARROW_SHA=abf6f368e9909948eabcaf7a08384c43734ed80c7ab1e6d02040b117645b69e1
NP=${LPY_NARROW_PREFIX:-$VA/lpy-narrow-prefix}             # W4-B-3's narrowed prefix if J kept it; else built here, outside the gate tree
if [ "$(sha256sum "$NP/cross-build/wasm32-wasip1/python.wasm" 2>/dev/null | cut -d' ' -f1)" != "$NARROW_SHA" ]; then
  echo "LPY-CANONICAL-DIGEST $(sha256sum "$CANON_WASM" | cut -d' ' -f1)"     # W4-B-3 input: 9a78637ec7cc…7752e7
  rm -rf "$NP" && mkdir -p "$NP" && cp -a "$LPY_PREFIX/." "$NP/" && rm -f "$NP/cross-build/wasm32-wasip1/python.wasm"   # a real copy: a WASI preopen refuses symlinks that leave it
  python3 "$G/bazel/rules_vs/tools/lpy-narrow/narrow_python_wasm.py" "$CANON_WASM" "$NP/cross-build/wasm32-wasip1/python.wasm"
fi
LPY_PREFIX=$NP; LPY_WASM=$NP/cross-build/wasm32-wasip1/python.wasm
LPY_WASM_DIGEST=$(sha256sum "$LPY_WASM" | cut -d' ' -f1); export LPY_PREFIX LPY_WASM LPY_WASM_DIGEST; echo "LPY_WASM_DIGEST $LPY_WASM_DIGEST"
if [ "$LPY_WASM_DIGEST" != "$NARROW_SHA" ]; then echo "LPY-NARROW-DIGEST-MISMATCH got $LPY_WASM_DIGEST want $NARROW_SHA (W4-B-3): not running W6-A (2)"; exit 4; fi
cd "$G/bazel/rules_vs/examples/lpy-mini"
FA="--action_env=HOME --action_env=PATH --action_env=LPY_PREFIX --action_env=LPY_WASM --action_env=LPY_WASM_DIGEST --action_env=SOURCE_DATE_EPOCH=0 --action_env=PYTHONHASHSEED=0 --strategy=BasilispLibrary=standalone --output_groups=+lpy_keys,+lpy_units"
OA=$VA/ob-w6a; rm -rf "$OA"                                       # fresh output base => the action is a cache miss
S=$(date +%s)
bazel --output_base="$OA" build $FA --build_event_publish_all_actions --build_event_json_file="$G/$E/bep-w6a.json" //:mini_paths 2>&1 | tee "$G/$E/w6a-bazel.log"
W6A_EXIT=${PIPESTATUS[0]}; echo "W6A-BAZEL-EXIT $W6A_EXIT WALL-SEC $(( $(date +%s)-S ))"; grep -h 'grant-patched' "$G/$E/w6a-bazel.log" | tail -1
BA=$(bazel --output_base="$OA" info $FA bazel-bin)
(cd "$BA" && sha256sum mini_paths.lpy.unit mini_paths.lpy.key.edn mini_paths.lpyjar/lpy/mini_paths.lpy.leg) | tee "$G/$E/w6a-sha256.txt"
echo "W6A-UNIT $(cat "$BA/mini_paths.lpy.unit")"
cd "$G" && bin/vs run toolchain/w6-gate.vs w6a "$E/bep-w6a.json" "$W6A_EXIT" 2>&1 | tee "$E/w6a.log"   # the recorded exit: nonzero => every row FAIL

# --- W6-B (2) LIVE: host Bazel builds //:mini_java_teavm (W4-A) as a CACHE MISS; its BEP through engine B; classes.wasm installed ---
D=${TEAVM_RUNTIME_DIR:-$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/w4a-1/teavm-runtime}   # W4A-1's runtime dir (same FORK_SHA)
if test "$(ls "$D"/*.jar 2>/dev/null | wc -l)" -ge 20; then echo "TEAVM-RUNTIME $D"; else
  echo "TEAVM-RUNTIME-MISSING $D: run W4A-1 §1 'stage the TeaVM sister runtime' (lines 30-62, FORK_SHA above) with D=$D, then rerun from here"; exit 4; fi
cd "$G/bazel/rules_vs/examples/miniature"
FL="--repo_env=TEAVM_RUNTIME_DIR=$D --action_env=HOME --action_env=PATH --java_language_version=21 --tool_java_language_version=21 --java_runtime_version=remotejdk_21 --tool_java_runtime_version=remotejdk_21"
OB=$VA/ob-w6b; rm -rf "$OB"
S=$(date +%s)
bazel --output_base="$OB" build $FL --build_event_publish_all_actions --build_event_json_file="$G/$E/bep-w6b.json" //:mini_java_teavm 2>&1 | tee "$G/$E/w6b-bazel.log"
W6B_EXIT=${PIPESTATUS[0]}; echo "W6B-BAZEL-EXIT $W6B_EXIT WALL-SEC $(( $(date +%s)-S ))"
BB=$(bazel --output_base="$OB" info $FL bazel-bin)
(cd "$BB" && sha256sum mini_java_teavm.teavm/classes.wasm mini_java_teavm.teavm.shim.edn mini_java_teavm.teavm.caps.edn) | tee "$G/$E/w6b-sha256.txt"
cmp "$BB/mini_java_teavm.teavm.shim.edn" "$G/$X/mini_java_teavm.teavm.shim.edn" && echo "BAZEL-EQUAL shim" || echo "BAZEL-DIFF shim"
cmp "$BB/mini_java_teavm.teavm.caps.edn" "$G/$X/mini_java_teavm.teavm.caps.edn" && echo "BAZEL-EQUAL caps" || echo "BAZEL-DIFF caps"
cd "$G" && bin/vs run toolchain/w6-gate.vs w6b "$E/bep-w6b.json" "$W6B_EXIT" 2>&1 | tee "$E/w6b.log"   # the recorded exit: nonzero => every row FAIL
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
```

## 2. Staged from

- johnmn3/valuescript `claude/bazel-w6-gate` @ **903329008fc7e8c04b920bb6e092d750a0b421a3**, the code tip.
  - Verified 2026-11-30 4:59 AM ET: `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/bazel-w6-gate` returned `903329008fc7e8c04b920bb6e092d750a0b421a3`.
  - It is 6e7fb3cc (the 2:45 AM filing's code tip, which Toby ran on J at 3:58 AM ET) plus docs/logs commits plus **f861bd72**, the gate runner fix below, and 90332900 (bazel/gen regenerated for it: 543 targets, gen-fresh PASS). It contains integration claude/zealous-lamport-t99phl @ 9c8cd101530a7775335d9b72e726eb58833d9148 (Wave 4 landed), the prep pin claude/bazel-w6-prep @ **92521fffab2ea8bfee365e341eea0d97dd36897a**, and jolt-clj-body's W6 enforcer @ 763c8892fb03c6f5037ab41a86df1f5e3162a05f.
  - The tip carrying this filing is one docs-only commit above it (named in the mailbox); either one runs the same code.
- **RE-FILE (landing lane HOLD, 2026-11-30 4:15 AM ET; Toby 4:41 AM ET: the re-file is this producer's).** J's W6-A (2) gave `W6A-BAZEL-EXIT 1`: the canonical python.wasm with the grant patch stubbed environ and trapped in `__wasm_call_ctors`. Only W6-A (2)'s action input changes: it is now the **narrowed** python.wasm of W4-B-3 (Toby's venue receipt 2026-11-29 9:45 PM ET, record `lanes/venue-bazel/W4B3-REPORT.md` on J): `narrow_python_wasm.py` (in this tree at `bazel/rules_vs/tools/lpy-narrow/`) on the canonical `9a78637ec7cc6b83d362c071b68c9b6dc3ffcded0886a4d591909c2f9b7752e7` gives **`abf6f368e9909948eabcaf7a08384c43734ed80c7ab1e6d02040b117645b69e1`**, 7,087,551 B, two builds equal, 28 preview1 imports, no `environ_*`/`args_*`. §1 builds that prefix at `$VA/lpy-narrow-prefix` (or uses `LPY_NARROW_PREFIX` if W4-B-3's is kept), refuses to run on any other digest (`LPY-NARROW-DIGEST-MISMATCH`), and exports it as `LPY_PREFIX`/`LPY_WASM`/`LPY_WASM_DIGEST` exactly as W4-B-3's run line does. Expected (W4-B-3): `grant-patched 0 imports`, exit 0, unit `0b9603ff…`. The 5-name grant is not widened; everything else is as filed.
- **Gate runner fix f861bd72 (the HOLD's secondary defect: the tool printed `:outcome :built` over a `BUILD_FAILURE` stream).** Bazel's BEP JSON omits proto3 defaults, so a failed action or target has no `"success"` key; vs.build-dispatch read that as success and never consulted buildFinished.
  - vs.build-dispatch: an action or target completion is `:failed` unless `success` is true; new `build-finished` and `bep-verdict`; `dispatch-plan` fails and installs nothing on a non-SUCCESS buildFinished.
  - `w6-gate.vs w6a|w6b <bep> [bazel-exit]`: a new first row `build-succeeded`; a nonzero recorded exit, a missing or non-SUCCESS buildFinished, or any failed action/target makes every row of the leg FAIL with the reason. §1 now passes `$W6A_EXIT` / `$W6B_EXIT`.
  - Regression fixtures `real-lpy-build-failure.jsonl` (the J shape) and `real-lpy-finished-failure.jsonl`, plus 6 tests including the exit-1 case: build_dispatch 157/0.
- **Toby's 1:24 AM ET W6-B venue FAIL (two real-BEP defects), fixed at the producer on w6-prep 92521fff:**
  - `vs.build-dispatch/bazel-command` now passes `--build_event_publish_all_actions=true` (successful actions are otherwise absent from the BEP).
  - `outputs-of` goes through the new public `output-path`: a File `{"uri" "file://…"}` (ActionExecuted.primary_output, field 6; real streams carry uri only) becomes a path string; the action label falls back to `actionCompleted.label`.
  - Tests with REAL-BEP-shape fixtures `test/vs/fixtures/bep/real-{teavm,lpy}-miss.jsonl` (uri-only Files, namedSetOfFiles, importantOutput): `bazel-command-publishes-all-actions`, `output-path-normalizes-file-uris`, `dispatch-plan-real-bep-teavm`, `dispatch-plan-real-bep-lpy`. The old fixture tests are kept; the gate's two bazel8 BEP-shape tests now expect the normalized uri path (`/ob/execroot/_main/bazel-out/…`). build_dispatch 129/0 on the gate tree.
  - Consequence for §5: the `installed` lines now print absolute execroot paths; PASS still matches on the `…classes.wasm` / `…mini_paths.lpy.leg` suffix.
- **W6 enforcer (jolt-clj-body, coordinator 1:43 AM ET).** 763c8892fb is cut from 9c8cd10153 and merges w6-prep c7a125b1. It sets `//:mini_paths :lpy :grant :enforced true`, naming `vs.host/check-world! [required grant served-ops]` beside W4-B's narrowed python.wasm aa68165b, and adds `lpy_w6_enforcer_test` (15/0).
  - It relies on the check-world! signature as of c7a125b1. The gate's host.vs is still exactly that (prep 92521fff touched only build_dispatch), so its callers and its test pass unchanged; nothing was weakened.
  - 1brc's lpy rehearsal c7ba013a is in the tree (via b4c136eb), so the real :lpy spawn path runs end to end (w6_lpy_rehearsal 39/0).
  - Its tip e67dfc0fab adds only receipts and is not merged. Its `build-proof --package test-fixtures/build/mini` line (PACKAGED 8/8) needs the built miniature modules under the gitignored `test-fixtures/build/mini/out/`, which no fresh clone has; it is therefore not a gate row. On a fresh tree it stops at `build-proof: FAIL cannot read module out/w4c/jank_src_hello.wasm`. The committed caps.proof.edn, `build-lock verify`, `check-build-lock` and `check-caps-drift --root` rows cover the enforcer's recorded proof.
- **ONE `vs.host/check-world!`.** Coordinator 12:32 AM ET; jolt-clj-body DEFECT 2026-11-29 11:30 PM ET.
  - The clash: W6's 2d54f7e0 had changed `check-world!` to `(required served-ops)`, while compiled-hosts aeaa075888 (Wave 4) takes `(required grant served-ops)`.
  - Reconciled at the producer on `claude/bazel-w6-prep`. Wave 4's explicit-grant API is canonical: `(check-world! required)`, `(required grant)`, `(required grant served-ops)`.
  - W6's `grant-ops`, `announce` and `launch-env` (VS_HOST_OPS derived from the grant) are kept.
  - The no-grant announcement check is now a separately named helper, `check-announced!`, not a second arity.
  - `startup!` routes Roots to `check-world!` and no Roots to `check-announced!`.
  - `w6_convergence_test` calls the one API. Its 32 assertions are kept, and 7 new `startup!` assertions make 39.
  - glj_grant (31/0) and host_check_world (22/0) run unchanged.
- Chain:
  - claude/bazel-w6-prep:
    - **82652ccf** merges claude/bazel-w4-drift-tree @ df6ca1c974. That brings landing-preview 171dac67b1 and aeaa075888, plus the host.vs reconciliation.
    - **6c4e0927** merges claude/bazel-w4-runtime-grant @ e6f331f33e. Regenerated: build-gen 542, build-starlark 55, build-proof --tree 377 · 0 unknown.
    - **c7a125b1** adds the key-suite runs.
    - **2893454ed131243a323ab94dfbdb193f3998e975** merges integration 9c8cd10153. Relative to c7a125b1 it adds only two landing-preview docs, and the generated files regenerate identical.
    - **92521fffab2ea8bfee365e341eea0d97dd36897a**: the two real-BEP fixes plus the real-BEP-shape fixtures and 4 tests (build_dispatch 119/0 on prep); regenerated 542 targets, gen-fresh PASS.
  - claude/bazel-w6-gate:
    - bcf45355, the previous filing, then **ae76bb98** merges w6-prep c7a125b1 (`w6-gate.vs` startup-check-world calls `check-announced!`).
    - **46d5a9f7** merges w6-prep 2893454e. 543 targets, stamp db19cf0c.
    - **3678c898** folds teavm-driver's claude/bazel-w6b-teavm-rehearsal @ e3f9050511c584d1d592d524d2c334211ea94b48 (PREP-STATUS result and run logs). It is docs/logs only, so the code tree equals 46d5a9f7 and the box baseline in §5 applies; freshness was re-run on 3678c898 and PASSes both halves.
    - **5386e832** merges w6-prep 92521fff (takes prep's outputs-of; the bazel8 tests expect the uri path). 543 targets, gen-fresh PASS, build_dispatch 129/0.
    - **6e7fb3cc** merges jolt-clj-body's W6 enforcer 763c8892fb (caps.modules/caps.proof for //:mini_paths, lpy_w6_enforcer_test). Regenerated: 543 targets, gen-fresh PASS; build-proof --tree identical.
  - Earlier on the gate:
    - b4c136eb: w6-prep dcfde2f2, the lpy rehearsal c7ba013a and the w6b lane note.
    - 2c46c009: W6-B content 2956c860879914614eff5387e3dca4c475eb50ec.
    - 1b2b329d: W4-B claude/bazel-w4-basilisp @ 733f486577bcc624483bd38e9ecdbd9eafcb5fda.
    - 05d8214e: `w6-gate.vs w6a`, plus the Bazel 8 BEP shape in vs.build-dispatch.
- claude/bazel-cap-p1 is at 3f87217af51e07c49065b290b430b9ba38c7e4fa, ls-remote 1:50 AM ET. That is no new pin since the DEFECT; it is already contained via integration and carries aeaa0758's signature.
- johnmn3/atom.broker `lane-m/teavm-c1-j6-transferto` @ 0068983caef63043ecf2267944e05a2c00773754. Needed only if the W4A-1 runtime dir is absent on J.

No entries remain to add.

## 3. Needs

- Venue J, not hatch. 4 cores, 8 GB.
- Time:
  - battery (44 files): about 30–40 min at -j 4 (box: 1886 s at -j 2, run without bigjob.lock because teavm-driver held it);
  - W6-A (2): seconds once LPY_PREFIX exists (W4-B-1 WALL-SEC 14);
  - W6-B (2): about 5–10 min fresh (the @vs tree glob hashes once per output base);
  - total: about 35–50 min.
- On PATH: git, bazelisk/Bazel 8 (W3-A staging), JDK 21 (javac + jar), wasmtime 45.x, gcc (vs-embed warm-up), sha256sum.
- Network at fetch time: rules_java and remotejdk_21, as for W4A-1. Nothing extra for lpy once the prefix exists.
- Bazel runs only in W6-A (2) and W6-B (2), on J.

## 4. Outputs

- The log `$VA/w6-gate.log`.
- Under `$VA/gate/lanes/w6-gate/venue/`: battery.log, fresh.log, keys.log, caps-drift.log, caps-drift-mini.log, build-proof.log, build-lock.log, check-build-lock.log, records.log, w6c.log, w6a-rehearsal.log, w6a-enforcer.log, w6b-rehearsal.log, w6b-direct.log, bep-w6a.json, w6a-bazel.log, w6a-sha256.txt, w6a.log, bep-w6b.json, w6b-bazel.log, w6b-sha256.txt, w6b.log.
- Return them through Toby. If pushed, push only to `claude/bazel-w6-gate`, fast-forward, never force.

## 5. PASS (what counts) and the box baseline

The gate PASSes on J iff every row's PASS column holds.

| Part | PASS iff | Box baseline (2026-11-30, code tree 6e7fb3cc; the W6-A/W6-B rows re-run on the runner fix f861bd72; full battery + checks on 90332900 running at filing, logged on this branch when done) |
|---|---|---|
| battery | `VS-TEST: files=44 pass=44 fail=0 walled=0`, including glj_grant 31/0, host_check_world 22/0, w6_convergence 39/0 | `VS-TEST: files=44 pass=43 fail=0 walled=1`, 2705 passed / 0 failed; glj_grant 31/0, host_check_world 22/0, w6_convergence 39/0, build_dispatch 129/0, lpy_w6_enforcer 15/0; the one wall is session_hook (known, pre-existing on integration — see below) |
| fresh | both `check-build-gen-fresh: PASS` lines | PASS ×2 |
| keys | `check-key-table: PASS  generator = engine B 543/543` | `check-key-table: PASS  generator = engine B 543/543` |
| caps drift | `check-caps-drift: GREEN /: 373 wasm artifacts, all with a proven set on file …` | GREEN /: 373 wasm artifacts · 2 caps roots, 9 legs (8 manifest-only), drift holds |
| records | `RECORDS-CHECK: definitions 18634 · stale 0 · doubled 0` | definitions 18634 · stale 0 · doubled 0 |
| caps drift (mini) | `check-caps-drift: GREEN /test-fixtures/build/mini: 8 legs …, drift holds, every proven set on file` | GREEN /test-fixtures/build/mini: 8 legs (8 manifest-only) |
| build-proof | `build-proof: 377 artifacts · … · 0 unknown`, and `git status --short build/proof.edn` empty | 377 artifacts · 3906 imports · 0 unknown · 23 refused; regenerates identical |
| build-lock | `build-lock: PASS /test-fixtures/build/mini/bazel.lock.edn`; `check-build-lock: GREEN /: 2 lockfiles verify`; `check-build-lock: GREEN /test-fixtures/build/mini: 1 lockfiles verify` | build-lock PASS; check-build-lock GREEN / (2 lockfiles) and GREEN mini (1) |
| W6 enforcer | `PASS    vs/lpy_w6_enforcer_test.vs  (15 passed, 0 failed)` | 15/0 |
| W6-C | `W6-C GATE PASS`, all 5 lines PASS: in-guest-under-grant, grant-refusal-verbatim, host-fallback, instance-start-world-check, startup-check-world | W6-C GATE PASS, 5/5 |
| W6-A (1) | `PASS    vs/w6_lpy_rehearsal_test.vs  (39 passed, 0 failed)` | 39/0 |
| W6-A (2) | `LPY_WASM_DIGEST abf6f368e9909948eabcaf7a08384c43734ed80c7ab1e6d02040b117645b69e1`; `W6A-BAZEL-EXIT 0`; `W6-A GATE PASS` with all 5 lines PASS: build-succeeded (`buildFinished SUCCESS, recorded exit 0`), dispatched-via-host (`//:mini_paths`, tier 3, built), bep-notifications, installed (`…mini_paths.lpyjar/lpy/mini_paths.lpy.leg`), dependent-reload-pending (`[:app]`, `:wait-crossing`) | (box: no Bazel; f861bd72, lanes/w6-gate/runs/w6a-runner-fix.out) `w6-gate.vs w6a`: GATE PASS 5/5 over real-lpy-miss.jsonl and bazel8-lpy-miss.jsonl (and with recorded exit 0); GATE FAIL, every row, over real-lpy-build-failure.jsonl and real-lpy-finished-failure.jsonl (`buildFinished BUILD_FAILURE (exit code 1)`) and over real-lpy-miss.jsonl with recorded exit 1 (`recorded Bazel exit 1 (must be 0)`) |
| W6-B (1) | `PASS    vs/w6b_teavm_rehearsal_test.vs  (29 passed, 0 failed)`; `DIRECT-EQUAL shim`, `DIRECT-EQUAL caps` | 29/0; DIRECT-EQUAL shim, DIRECT-EQUAL caps |
| W6-B (2) | `W6B-BAZEL-EXIT 0`; `BAZEL-EQUAL shim`, `BAZEL-EQUAL caps`; `W6-B GATE PASS` with all 5 lines PASS: build-succeeded, dispatched-via-host, bep-notifications, installed (`…classes.wasm`), dependent-reload-pending | (box: no Bazel; f861bd72, lanes/w6-gate/runs/w6b-runner-fix.out) `w6-gate.vs w6b`: GATE PASS 5/5 over real-teavm-miss.jsonl, bazel8-teavm-miss.jsonl and cache-miss.jsonl; GATE FAIL, every row, over failure.jsonl and over real-teavm-miss.jsonl with recorded exit 1 |

**Known, not ours: `session_hook_test` WALLS on the box** at this tip and, identically, on pristine integration 9c8cd101530a7775335d9b72e726eb58833d9148 (scratch worktree, 2026-11-30 ~2:40 AM ET): `build-gen: override names a target the generator cannot see: //:miniprobe` (`:build-gen/unknown-override`). Its `project-labels "/test-fixtures/build/mini"` runs build-gen over the miniature, whose bazel.vs.edn (Wave 4 landing, W4-C 062d336d/ff6c7ec1) overrides `//:miniprobe` (a `glojure_program` under go/cmd/miniprobe) that the vs generator does not see. It PASSed 32/0 on 05d8214e and earlier, before Wave 4 landed. Neither prep 92521fff nor the enforcer touches that file or session_hook. The battery row's criterion is unchanged (44/44); the coordinator rules on this wall. Repro: `cd <tree> && VS_ENGINE=wasmtime VS_TEST_TIMEOUT=600 bin/vs test -v session_hook_test`.

- The grant-refusal line must carry the §3.6 text verbatim:
  `this action can't run in-guest: its tool needs wasi:sockets, session grant has none — dispatching to host Bazel`
- On J, both bep-notifications lines must include `:building`, because the output bases are fresh. `:cached` alone means it was not a cache miss.
- W6-A (2) reference: W4-B-3 measured unit `0b9603ff826219f40852ec4e55ab5fac6ba4a0bbecc10f9b8a394e0076b92da6` on J with this narrowed python.wasm (abf6f368…, "grant-patched 0 imports"), pyc digests `116a2be9…` / `d39d5650…` (= W4-B-1's).
  - Record `W6A-UNIT` as it is; with abf6f368… it is expected to equal 0b9603ff…. The W6-A (2) PASS iff is the row above (exit 0 and GATE PASS); a nonzero exit fails the row and, since f861bd72, every w6a line too.
- W6-B (2): Bazel's javac is not the box's, so classes.wasm may differ from `toolchain/fixtures/teavm-timefiles.wasm` (box: 122,848 B, `da4e62f8…`). That is not a FAIL (W4A-1 rule).
  - shim and caps must be equal: shim `46f3087f5c8c130ea255b23eb66cbf00be25bb645ea1d6ef073306453e6efb99`, caps `7ea8a0ac1d4feace99ac106e30000947f649f5ce82e26f03df406735729465cd`.

## 6. Receipt fields (J fills these; do not copy the box numbers)

- STAGED / LOAD-START / LOAD-END:
- VS-TEST line / BATTERY-WALL-SEC:
- fresh ×2 / key table / caps drift ×2 / build-proof / build-lock + check-build-lock ×2 / RECORDS-CHECK:
- W6-C lines ×5 + GATE:
- W6-A (1) PASS line / W6 enforcer PASS line:
- LPY-CANONICAL-DIGEST (if narrowed here) / LPY_WASM_DIGEST (= abf6f368…) / W6A-BAZEL-EXIT / grant-patched line / WALL-SEC / W6A-UNIT / w6a-sha256.txt:
- W6-A lines ×5 + GATE:
- W6-B (1) PASS line / DIRECT-EQUAL ×2:
- W6B-BAZEL-EXIT / WALL-SEC / w6b-sha256.txt / BAZEL-EQUAL ×2:
- W6-B lines ×5 + GATE:
