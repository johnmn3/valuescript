# JOB REQUEST — addressed to Toby
# Lane: WAVE 6 GATE (W6-A install+reload, live :lpy · W6-B host dispatch of a TeaVM action · W6-C in-guest actions) — seat eve-release
# Job id: W6-GATE (coordinator 2026-11-29 11:02 PM ET; W6-B content merged 11:30 PM ET; W4-B merged 11:59 PM ET)
# STATUS: FILED 2026-11-30 12:29 AM ET (supersedes the 2026-11-29 11:59 PM ET filing at 54be38a9). A receipt request; run it the
# moment Wave 4 lands. The lane does not wait on it.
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
- `LPY_PREFIX`: the CPython WASI prefix W4-B-1's re-file used (Lib/ + cross-build/wasm32-wasip1/python.wasm; canonical W3-D-2 digest `9a78637e…`). If it is absent, run `docs/bazel-lanes/w4-basilisp/venue-bazel.sh` from the gate tree first; it rebuilds one into `/tmp/w4b-lpy`.

**Both Bazel parts need `--build_event_publish_all_actions`.** Without it, Bazel's BEP carries no event for a successful action, so dispatch has nothing to install.

```
set -uo pipefail          # not -e: every part runs and reports; PASS is read from the lines in §5
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/w6-gate}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA (protected J path)"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
SHA=05d8214eca24d4455c263a66d0bf69161b394170        # johnmn3/valuescript claude/bazel-w6-gate (code tip: W6 + W4-A + W4-B + toolchain/w6-gate.vs)
FORK_SHA=0068983caef63043ecf2267944e05a2c00773754   # johnmn3/atom.broker lane-m/teavm-c1-j6-transferto (TeaVM runtime, as W4A-1)
echo "TOOLS bazel=$(bazel --version 2>/dev/null | head -1) java=$(java -version 2>&1 | head -1) wasmtime=$(wasmtime --version)"
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"

git clone -q --filter=blob:none https://github.com/johnmn3/valuescript.git gate
git -C gate checkout -q "$SHA" && test "$(git -C gate rev-parse HEAD)" = "$SHA" && echo "STAGED $SHA"
G=$VA/gate; cd "$G"; export VS_ENGINE=wasmtime VS_TEST_TIMEOUT=600; E=lanes/w6-gate/venue; mkdir -p "$E"
X=bazel/rules_vs/examples/miniature/expected

# --- 0. battery (receipt of the §5 box baseline) + freshness, key table, records ---
S=$(date +%s)
bin/vs test -v -j 4 '(lpy_prove|lpy_determinism|build_tags_py|w6b_teavm_rehearsal|build_tags_java|w6_lpy_rehearsal|w6_convergence|build_install|link_latency|build_dispatch|host_dispatch|cap|host_carriers|host_roots|host_bridge|host_feed|build_engine|repl_build|session_hook|build_gen|build_keys|build_cas|build_model|build_proof|build_starlark|build_starlark_fresh|bazel_parse_check|wave2_gate)_test' 2>&1 | tee "$E/battery.log"
echo "BATTERY-WALL-SEC $(( $(date +%s)-S ))"
bin/vs run toolchain/check-build-gen-fresh.vs 2>&1 | tail -2 | tee "$E/fresh.log"
bin/vs run toolchain/check-key-table.vs 2>&1 | tail -1 | tee "$E/keys.log"
bin/vs compile toolchain/records.vs -o "$VA/records.wasm" >/dev/null 2>&1
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ "$VA/records.wasm" check records 2>&1 | tail -1 | tee "$E/records.log"

# --- W6-C: in-guest route under grant; the grant-refusal fixture verbatim + host fallback; instance + startup world checks ---
bin/vs run toolchain/w6-gate.vs w6c 2>&1 | tee "$E/w6c.log"

# --- W6-A (1): the miniature's :lpy unit admitted, installed, reloaded under the official 5-name grant, :wait-crossing (DP-3) ---
bin/vs test -v w6_lpy_rehearsal_test 2>&1 | tee "$E/w6a-rehearsal.log"

# --- W6-B (1): teavm-driver's rehearsal — TeaVM action 4 direct vs through vs.build-dispatch in-guest; out-of-grant refusals ---
bin/vs test -v w6b_teavm_rehearsal_test 2>&1 | tee "$E/w6b-rehearsal.log"
bin/vs run bazel/rules_vs/tools/teavm_shim.vs toolchain/fixtures/teavm-timefiles.wasm //:mini_java_teavm \
  src/vs/toolchain/build_tags_java.edn "$E/direct.shim.edn" "$E/direct.caps.edn" 2>&1 | tee "$E/w6b-direct.log"   # cwd-relative: bin/vs preopens only the cwd
cmp "$E/direct.shim.edn" "$X/mini_java_teavm.teavm.shim.edn" && echo "DIRECT-EQUAL shim" || echo "DIRECT-DIFF shim"
cmp "$E/direct.caps.edn" "$X/mini_java_teavm.teavm.caps.edn" && echo "DIRECT-EQUAL caps" || echo "DIRECT-DIFF caps"

bin/vs run bazel/rules_vs/tools/key_harness.vs --check            # warm-up (W3C/W4A-1): vs-embed built before Bazel hashes the tree

# --- W6-A (2) LIVE: host Bazel builds basilisp_library //:mini_paths (W4-B) as a CACHE MISS; its BEP through engine B; the .lpy.leg
#     installed; the dependent left reload-pending (:wait-crossing) ---
if [ -z "${LPY_PREFIX:-}" ]; then echo "LPY-PREFIX-MISSING: set LPY_PREFIX as for W4-B-1 (or run docs/bazel-lanes/w4-basilisp/venue-bazel.sh), then rerun from here"; exit 4; fi
LPY_WASM=${LPY_WASM:-$LPY_PREFIX/cross-build/wasm32-wasip1/python.wasm}
LPY_WASM_DIGEST=$(sha256sum "$LPY_WASM" | cut -d' ' -f1); export LPY_PREFIX LPY_WASM LPY_WASM_DIGEST; echo "LPY_WASM_DIGEST $LPY_WASM_DIGEST"
cd "$G/bazel/rules_vs/examples/lpy-mini"
FA="--action_env=HOME --action_env=PATH --action_env=LPY_PREFIX --action_env=LPY_WASM --action_env=LPY_WASM_DIGEST --action_env=SOURCE_DATE_EPOCH=0 --action_env=PYTHONHASHSEED=0 --strategy=BasilispLibrary=standalone --output_groups=+lpy_keys,+lpy_units"
OA=$VA/ob-w6a; rm -rf "$OA"                                       # fresh output base => the action is a cache miss
S=$(date +%s)
bazel --output_base="$OA" build $FA --build_event_publish_all_actions --build_event_json_file="$G/$E/bep-w6a.json" //:mini_paths 2>&1 | tee "$G/$E/w6a-bazel.log"
echo "W6A-BAZEL-EXIT ${PIPESTATUS[0]} WALL-SEC $(( $(date +%s)-S ))"
BA=$(bazel --output_base="$OA" info $FA bazel-bin)
(cd "$BA" && sha256sum mini_paths.lpy.unit mini_paths.lpy.key.edn mini_paths.lpyjar/lpy/mini_paths.lpy.leg) | tee "$G/$E/w6a-sha256.txt"
echo "W6A-UNIT $(cat "$BA/mini_paths.lpy.unit")"
cd "$G" && bin/vs run toolchain/w6-gate.vs w6a "$E/bep-w6a.json" 2>&1 | tee "$E/w6a.log"

# --- W6-B (2) LIVE: host Bazel builds //:mini_java_teavm (W4-A) as a CACHE MISS; its BEP through engine B; classes.wasm installed ---
D=${TEAVM_RUNTIME_DIR:-$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/w4a-1/teavm-runtime}   # W4A-1's runtime dir (same FORK_SHA)
if test "$(ls "$D"/*.jar 2>/dev/null | wc -l)" -ge 20; then echo "TEAVM-RUNTIME $D"; else
  echo "TEAVM-RUNTIME-MISSING $D: run W4A-1 §1 'stage the TeaVM sister runtime' (lines 30-62, FORK_SHA above) with D=$D, then rerun from here"; exit 4; fi
cd "$G/bazel/rules_vs/examples/miniature"
FL="--repo_env=TEAVM_RUNTIME_DIR=$D --action_env=HOME --action_env=PATH --java_language_version=21 --tool_java_language_version=21 --java_runtime_version=remotejdk_21 --tool_java_runtime_version=remotejdk_21"
OB=$VA/ob-w6b; rm -rf "$OB"
S=$(date +%s)
bazel --output_base="$OB" build $FL --build_event_publish_all_actions --build_event_json_file="$G/$E/bep-w6b.json" //:mini_java_teavm 2>&1 | tee "$G/$E/w6b-bazel.log"
echo "W6B-BAZEL-EXIT ${PIPESTATUS[0]} WALL-SEC $(( $(date +%s)-S ))"
BB=$(bazel --output_base="$OB" info $FL bazel-bin)
(cd "$BB" && sha256sum mini_java_teavm.teavm/classes.wasm mini_java_teavm.teavm.shim.edn mini_java_teavm.teavm.caps.edn) | tee "$G/$E/w6b-sha256.txt"
cmp "$BB/mini_java_teavm.teavm.shim.edn" "$G/$X/mini_java_teavm.teavm.shim.edn" && echo "BAZEL-EQUAL shim" || echo "BAZEL-DIFF shim"
cmp "$BB/mini_java_teavm.teavm.caps.edn" "$G/$X/mini_java_teavm.teavm.caps.edn" && echo "BAZEL-EQUAL caps" || echo "BAZEL-DIFF caps"
cd "$G" && bin/vs run toolchain/w6-gate.vs w6b "$E/bep-w6b.json" 2>&1 | tee "$E/w6b.log"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
```

## 2. Staged from

- johnmn3/valuescript `claude/bazel-w6-gate` @ **05d8214eca24d4455c263a66d0bf69161b394170**, the code tip.
  - Verified 2026-11-30 12:07 AM ET: `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/bazel-w6-gate` returned `05d8214eca24d4455c263a66d0bf69161b394170`.
  - The tip carrying this filing is one docs-only commit above it (named in the mailbox); either one runs the same code.
- Chain, on top of b4c136eb (w6-prep dcfde2f2 + lpy rehearsal c7ba013a + the w6b lane note):
  - **56907f43:** adds `toolchain/w6-gate.vs`.
  - **2c46c009:** merges claude/bazel-w6b-teavm-rehearsal @ 2956c860879914614eff5387e3dca4c475eb50ec, the W6-B content. That brings in W4-A, claude/bazel-w4-teavm-b @ 1128747c215f92268707944b41f88ca2e87f2bfe.
  - **54be38a9:** the previous filing.
  - **1b2b329d81d75cc81faaa516ab2f7cc15e73ba8b:** merges claude/bazel-w4-basilisp @ **733f486577bcc624483bd38e9ecdbd9eafcb5fda** (W4-B: `basilisp_library`, `//:mini_paths`).
    - Integration claude/zealous-lamport-t99phl @ ae99ee3df7abb990b1cdf1fd6916c63868a435cf did not carry W4-B at 11:59 PM ET, so I merged the branch directly.
    - Conflicts were add/add only, in the lanes/sister-runtimes docs and stubs. I took W4-B's side: its W3-D pin 6d298591c7 is newer than the W4-A side's.
    - The generated files were regenerated by their generators (534 targets).
  - **05d8214e:** two things.
    - `w6-gate.vs w6a <bep>`, the W6-A live check.
    - `vs.build-dispatch` now reads Bazel's real BEP shape. The id's `actionCompleted.primaryOutput` string is read first, the payload's File `{name uri}` second, and the label comes from the id when the payload has none (build_event_stream.proto ActionExecuted field 6, ActionCompletedId). Before this, an actual Bazel stream would have recorded a File map as the installed output, and the `installed` check would have FAILed on J.
    - New fixtures `bazel8-{teavm,lpy}-miss.jsonl` and two new dispatch tests.
- johnmn3/atom.broker `lane-m/teavm-c1-j6-transferto` @ 0068983caef63043ecf2267944e05a2c00773754. Needed only if the W4A-1 runtime dir is absent on J.

The previous filing's "entry to add" (W6-A's host-Bazel `:lpy` rebuild) is now W6-A (2) above. No entries remain to add.

## 3. Needs

- Venue J, not hatch. 4 cores, 8 GB.
- Time:
  - battery: about 20–30 min at -j 4 (box: 925 s at -j 2, run without bigjob.lock because teavm-driver held it);
  - W6-A (2): seconds once LPY_PREFIX exists (W4-B-1 WALL-SEC 14);
  - W6-B (2): about 5–10 min fresh (the @vs tree glob hashes once per output base);
  - total: about 35–50 min.
- On PATH: git, bazelisk/Bazel 8 (W3-A staging), JDK 21 (javac + jar), wasmtime 45.x, gcc (vs-embed warm-up), sha256sum.
- Network at fetch time: rules_java and remotejdk_21, as for W4A-1. Nothing extra for lpy once the prefix exists.
- Bazel runs only in W6-A (2) and W6-B (2), on J.

## 4. Outputs

- The log `$VA/w6-gate.log`.
- Under `$VA/gate/lanes/w6-gate/venue/`: battery.log, fresh.log, keys.log, records.log, w6c.log, w6a-rehearsal.log, w6b-rehearsal.log, w6b-direct.log, bep-w6a.json, w6a-bazel.log, w6a-sha256.txt, w6a.log, bep-w6b.json, w6b-bazel.log, w6b-sha256.txt, w6b.log.
- Return them through Toby. If pushed, push only to `claude/bazel-w6-gate`, fast-forward, never force.

## 5. PASS (what counts) and the box baseline

The gate PASSes on J iff every row's PASS column holds.

| Part | PASS iff | Box baseline (2026-11-30, tree 05d8214e) |
|---|---|---|
| battery | `VS-TEST: files=28 pass=28 fail=0 walled=0` | `VS-TEST: files=28 pass=28 fail=0 walled=0`, 1978 passed / 0 failed, 925 s at -j 2 (runs/battery-05d8214e.out) |
| fresh | both `check-build-gen-fresh: PASS` lines | PASS · PASS |
| keys | `check-key-table: PASS  generator = engine B 534/534` | 534/534 PASS |
| records | `RECORDS-CHECK: definitions 18634 · stale 0 · doubled 0` | 18634 · stale 0 · doubled 0 |
| W6-C | `W6-C GATE PASS`, all 5 lines PASS: in-guest-under-grant, grant-refusal-verbatim, host-fallback, instance-start-world-check, startup-check-world | W6-C GATE PASS, 5/5, rc 0 (runs/w6c-05d8214e.out) |
| W6-A (1) | `PASS    vs/w6_lpy_rehearsal_test.vs  (39 passed, 0 failed)` | 39 passed, 0 failed |
| W6-A (2) | `W6A-BAZEL-EXIT 0`; `W6-A GATE PASS` with all 4 lines PASS: dispatched-via-host (`//:mini_paths`, tier 3, built), bep-notifications, installed (`…mini_paths.lpyjar/lpy/mini_paths.lpy.leg`), dependent-reload-pending (`[:app]`, `:wait-crossing`) | box cannot run Bazel: W6-A GATE PASS 4/4, rc 0, over the Bazel 8-shaped fixture test/vs/fixtures/bep/bazel8-lpy-miss.jsonl (runs/w6a-fixture-05d8214e.out); a TeaVM BEP fed to w6a FAILs (negative control) |
| W6-B (1) | `PASS    vs/w6b_teavm_rehearsal_test.vs  (29 passed, 0 failed)`; `DIRECT-EQUAL shim`, `DIRECT-EQUAL caps` | 29 passed, 0 failed; DIRECT-EQUAL shim + caps (runs/w6b-direct-2c46c009.out; the action is unchanged since) |
| W6-B (2) | `W6B-BAZEL-EXIT 0`; `BAZEL-EQUAL shim`, `BAZEL-EQUAL caps`; `W6-B GATE PASS` with all 4 lines PASS: dispatched-via-host, bep-notifications, installed (`…classes.wasm`), dependent-reload-pending | box cannot run Bazel: W6-B GATE PASS 4/4, rc 0, over bazel8-teavm-miss.jsonl and cache-miss.jsonl (runs/w6b-fixture-05d8214e.out) |

- The grant-refusal line must carry the §3.6 text verbatim:
  `this action can't run in-guest: its tool needs wasi:sockets, session grant has none — dispatching to host Bazel`
- On J, both bep-notifications lines must include `:building`, because the output bases are fresh. `:cached` alone means it was not a cache miss.
- W6-A (2) reference: W4-B-1 measured unit `0b9603ff826219f40852ec4e55ab5fac6ba4a0bbecc10f9b8a394e0076b92da6` on J, with pyc digests `116a2be9…` / `d39d5650…`.
  - Record `W6A-UNIT` as it is. A different unit under a different python.wasm is not a FAIL (W4-B-1 rule).
- W6-B (2): Bazel's javac is not the box's, so classes.wasm may differ from `toolchain/fixtures/teavm-timefiles.wasm` (box: 122,848 B, `da4e62f8…`). That is not a FAIL (W4A-1 rule).
  - shim and caps must be equal: shim `46f3087f5c8c130ea255b23eb66cbf00be25bb645ea1d6ef073306453e6efb99`, caps `7ea8a0ac1d4feace99ac106e30000947f649f5ce82e26f03df406735729465cd`.

## 6. Receipt fields (J fills these; do not copy the box numbers)

- STAGED / LOAD-START / LOAD-END:
- VS-TEST line / BATTERY-WALL-SEC:
- fresh ×2 / key table / RECORDS-CHECK:
- W6-C lines ×5 + GATE:
- W6-A (1) PASS line:
- LPY_WASM_DIGEST / W6A-BAZEL-EXIT / WALL-SEC / W6A-UNIT / w6a-sha256.txt:
- W6-A lines ×4 + GATE:
- W6-B (1) PASS line / DIRECT-EQUAL ×2:
- W6B-BAZEL-EXIT / WALL-SEC / w6b-sha256.txt / BAZEL-EQUAL ×2:
- W6-B lines ×4 + GATE:
