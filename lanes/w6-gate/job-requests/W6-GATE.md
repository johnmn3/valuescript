# JOB REQUEST — addressed to Toby
# Lane: WAVE 6 GATE (W6-A install+reload · W6-B host dispatch of a TeaVM action · W6-C in-guest actions) — seat eve-release
# Job id: W6-GATE (coordinator 2026-11-29 11:02 PM ET; W6-B content merged per coordinator 11:30 PM ET)
# STATUS: FILED 2026-11-29 11:58 PM ET. A receipt request; run it the moment Wave 4 lands. The lane does not wait on it.
# Format: toby/bazel-plan docs/bazel-plan/JOB-QUEUE.md (modelled on lanes/teavm-rule/job-requests/W4A-1.md).
# One heavy leg (four parts, one shell). Run on J (not hatch, not the box). Never write under /home/john/j or any
# protected J path (docker, rescued, atom.broker, tatwd-*, collation-*, job-agent-runs, j-queue, /home/john/.local,
# ~/bn). Every clone is FRESH, in the venue area.

## 1. What runs

On J, run the block below in one shell, with stdout+stderr going to `$VA/w6-gate.log`. `VA` follows the W4A-1 precedent. The gate tree is self-contained: the merge carries the W4-A miniature (`//:mini_java_teavm`, `vs.tree(path = "../../../..")`), so no second valuescript clone is needed.

```
set -uo pipefail          # not -e: every part runs and reports; PASS is read from the lines in §5
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/w6-gate}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA (protected J path)"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
SHA=2c46c0093a44713806da2771e366839218550eb9        # johnmn3/valuescript claude/bazel-w6-gate (gate merge; contains toolchain/w6-gate.vs)
FORK_SHA=0068983caef63043ecf2267944e05a2c00773754   # johnmn3/atom.broker lane-m/teavm-c1-j6-transferto (TeaVM runtime, as W4A-1)
echo "TOOLS bazel=$(bazel --version 2>/dev/null | head -1) java=$(java -version 2>&1 | head -1) wasmtime=$(wasmtime --version)"
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"

git clone -q --filter=blob:none https://github.com/johnmn3/valuescript.git gate
git -C gate checkout -q "$SHA" && test "$(git -C gate rev-parse HEAD)" = "$SHA" && echo "STAGED $SHA"
G=$VA/gate; cd "$G"; export VS_ENGINE=wasmtime VS_TEST_TIMEOUT=600; E=lanes/w6-gate/venue; mkdir -p "$E"

# --- 0. battery (receipt of the §5 box baseline) + freshness, key table, records ---
S=$(date +%s)
bin/vs test -v -j 4 '(w6b_teavm_rehearsal|build_tags_java|w6_lpy_rehearsal|w6_convergence|build_install|link_latency|build_dispatch|host_dispatch|cap|host_carriers|host_roots|host_bridge|host_feed|build_engine|repl_build|session_hook|build_gen|build_keys|build_cas|build_model|build_proof|build_starlark|build_starlark_fresh|bazel_parse_check|wave2_gate)_test' 2>&1 | tee "$E/battery.log"
echo "BATTERY-WALL-SEC $(( $(date +%s)-S ))"
bin/vs run toolchain/check-build-gen-fresh.vs 2>&1 | tail -2 | tee "$E/fresh.log"
bin/vs run toolchain/check-key-table.vs 2>&1 | tail -1 | tee "$E/keys.log"
bin/vs compile toolchain/records.vs -o "$VA/records.wasm" >/dev/null 2>&1
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ "$VA/records.wasm" check records 2>&1 | tail -1 | tee "$E/records.log"

# --- W6-A: the miniature's :lpy unit admitted, installed, reloaded under the official 5-name grant, :wait-crossing (DP-3) ---
bin/vs test -v w6_lpy_rehearsal_test 2>&1 | tee "$E/w6a.log"

# --- W6-C: in-guest route under grant; the grant-refusal fixture verbatim + host fallback; instance + startup world checks ---
bin/vs run toolchain/w6-gate.vs w6c 2>&1 | tee "$E/w6c.log"

# --- W6-B (1): teavm-driver's rehearsal — TeaVM action 4 direct vs through vs.build-dispatch in-guest; out-of-grant refusals ---
bin/vs test -v w6b_teavm_rehearsal_test 2>&1 | tee "$E/w6b-rehearsal.log"
bin/vs run bazel/rules_vs/tools/teavm_shim.vs toolchain/fixtures/teavm-timefiles.wasm //:mini_java_teavm \
  src/vs/toolchain/build_tags_java.edn "$E/direct.shim.edn" "$E/direct.caps.edn" 2>&1 | tee "$E/w6b-direct.log"   # cwd-relative: bin/vs preopens only the cwd
X=bazel/rules_vs/examples/miniature/expected
cmp "$E/direct.shim.edn" "$X/mini_java_teavm.teavm.shim.edn" && echo "DIRECT-EQUAL shim" || echo "DIRECT-DIFF shim"
cmp "$E/direct.caps.edn" "$X/mini_java_teavm.teavm.caps.edn" && echo "DIRECT-EQUAL caps" || echo "DIRECT-DIFF caps"

# --- W6-B (2): the live gate — a CACHE-MISSING TeaVM action built by HOST BAZEL; its BEP dispatched through engine B, installed ---
D=${TEAVM_RUNTIME_DIR:-$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/w4a-1/teavm-runtime}   # W4A-1's runtime dir (same FORK_SHA)
if test "$(ls "$D"/*.jar 2>/dev/null | wc -l)" -ge 20; then echo "TEAVM-RUNTIME $D"; else
  echo "TEAVM-RUNTIME-MISSING $D: run W4A-1 §1 'stage the TeaVM sister runtime' (lines 30-62, FORK_SHA above) with D=$D, then rerun from here"; exit 4; fi
bin/vs run bazel/rules_vs/tools/key_harness.vs --check            # warm-up (W3C/W4A-1): vs-embed built before Bazel hashes the tree
cd "$G/bazel/rules_vs/examples/miniature"
FL="--repo_env=TEAVM_RUNTIME_DIR=$D --action_env=HOME --action_env=PATH --java_language_version=21 --tool_java_language_version=21 --java_runtime_version=remotejdk_21 --tool_java_runtime_version=remotejdk_21"
OB=$VA/ob-w6b; rm -rf "$OB"                                       # fresh output base => the action is a cache miss
S=$(date +%s)
bazel --output_base="$OB" build $FL --build_event_json_file="$G/$E/bep-w6b.json" //:mini_java_teavm 2>&1 | tee "$G/$E/w6b-bazel.log"
echo "W6B-BAZEL-EXIT ${PIPESTATUS[0]} WALL-SEC $(( $(date +%s)-S ))"
BB=$(bazel --output_base="$OB" info $FL bazel-bin)
(cd "$BB" && sha256sum mini_java_teavm.teavm/classes.wasm mini_java_teavm.teavm.shim.edn mini_java_teavm.teavm.caps.edn) | tee "$G/$E/w6b-sha256.txt"
cmp "$BB/mini_java_teavm.teavm.shim.edn" "$G/$X/mini_java_teavm.teavm.shim.edn" && echo "BAZEL-EQUAL shim" || echo "BAZEL-DIFF shim"
cmp "$BB/mini_java_teavm.teavm.caps.edn" "$G/$X/mini_java_teavm.teavm.caps.edn" && echo "BAZEL-EQUAL caps" || echo "BAZEL-DIFF caps"
cd "$G" && bin/vs run toolchain/w6-gate.vs w6b "$E/bep-w6b.json" 2>&1 | tee "$E/w6b.log"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
```

## 2. Staged from

- johnmn3/valuescript `claude/bazel-w6-gate` @ **2c46c0093a44713806da2771e366839218550eb9**. Verified 2026-11-29 11:31 PM ET:
  `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/bazel-w6-gate` returned `2c46c0093a44713806da2771e366839218550eb9`.
  The tip carrying this filing is one docs-only commit above it (named in the mailbox); either one runs the same code.
  - b4c136eb1e4673322dd1da3926afd8c5ebb3862c merges:
    - claude/bazel-w6-prep @ dcfde2f2b1d98f8f49dfcaa8acfa11c1fbb7e9cc (W6 converged, build-guest folded into build-dispatch; 1772/0);
    - claude/bazel-w6-lpy-rehearsal @ c7ba013a441cc76d67436ed852d1f74c232a047c (W6-A, 1brc);
    - claude/bazel-w6b-teavm-rehearsal @ 559e9d4e252ffec096b79467488a41f3cb2c4ceb (lane note).
  - 56907f4397f87e7ae9712893e32b9e7dc007fed4 adds `toolchain/w6-gate.vs` and the b4c136eb box runs.
  - 2c46c0093a44713806da2771e366839218550eb9 merges claude/bazel-w6b-teavm-rehearsal @ **2956c860879914614eff5387e3dca4c475eb50ec**, the W6-B content commit, in place of the lane note.
    - It includes 3c1923c1cd06e0c7cdd663776070b8c8795b124c, the merge of cohost's claude/bazel-w4-teavm-b @ 1128747c215f92268707944b41f88ca2e87f2bfe.
    - The only conflict was in the generated bazel/gen; it was resolved at the producer: build-gen gives 531 targets, build-starlark gives 55 files.
- johnmn3/atom.broker `lane-m/teavm-c1-j6-transferto` @ 0068983caef63043ecf2267944e05a2c00773754. Needed only if the W4A-1 runtime dir is absent on J.

**Entry to add (not a reason to wait):**
- **W6-A host-Bazel :lpy rebuild.** No `basilisp_library` target for the miniature's `mini.paths` exists in this tree.
  - The rule's branch is claude/bazel-w4-basilisp @ 733f486577bcc624483bd38e9ecdbd9eafcb5fda.
  - When Wave 4 lands with that target, add a W6-A (2) part that mirrors W6-B (2): `bazel build --build_event_json_file=… //:<mini py target>` in a fresh output base, then `bin/vs run toolchain/w6-gate.vs w6b <bep>` over its BEP, with unit `mini.paths`.
  - Until then, W6-A is 1brc's VS-side rehearsal: admit, install and `:wait-crossing` reload of the `:lpy` unit, the action-log proof, and out-of-grant imports refused by name. The Basilisp runtime pin aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf is asserted; the live-blob prove is skipped off the box path.

## 3. Needs

- Venue J, not hatch. 4 cores, 8 GB.
- Time:
  - battery: about 15–25 min at -j 4 (box: 930 s at -j 2, run without bigjob.lock because teavm-driver held it);
  - W6-B (2) fresh Bazel build: about 5–10 min (the @vs tree glob hashes once per output base; W4A-1 precedent);
  - total: about 30–45 min.
- On PATH: git, bazelisk/Bazel 8 (W3-A staging), JDK 21 (javac + jar), wasmtime 45.0.1, gcc (vs-embed warm-up).
- Network at fetch time: rules_java and remotejdk_21, as for W4A-1.
- Bazel runs only in W6-B (2), on J.

## 4. Outputs

- The log `$VA/w6-gate.log`.
- Under `$VA/gate/lanes/w6-gate/venue/`: battery.log, fresh.log, keys.log, records.log, w6a.log, w6c.log, w6b-rehearsal.log, w6b-direct.log, bep-w6b.json, w6b-bazel.log, w6b-sha256.txt, w6b.log.
- Return them through Toby. If pushed, push only to `claude/bazel-w6-gate`, fast-forward, never force.

## 5. PASS (what counts) and the box baseline

The gate PASSes on J iff every row's PASS column holds.

| Part | PASS iff | Box baseline (2026-11-29, tree 2c46c009) |
|---|---|---|
| battery | `VS-TEST: files=25 pass=25 fail=0 walled=0` | `VS-TEST: files=25 pass=25 fail=0 walled=0`, 1885 passed / 0 failed, 930 s at -j 2 (runs/battery-2c46c009.out) |
| fresh | both `check-build-gen-fresh: PASS` lines | PASS · PASS |
| keys | `check-key-table: PASS  generator = engine B 531/531` | 531/531 PASS |
| records | `RECORDS-CHECK: definitions 18634 · stale 0 · doubled 0` | 18634 · stale 0 · doubled 0 |
| W6-A | `PASS    vs/w6_lpy_rehearsal_test.vs  (39 passed, 0 failed)` | 39 passed, 0 failed |
| W6-C | `W6-C GATE PASS`, all 5 lines PASS: in-guest-under-grant, grant-refusal-verbatim, host-fallback, instance-start-world-check, startup-check-world | W6-C GATE PASS, 5/5, rc 0 (runs/w6c-2c46c009.out) |
| W6-B (1) | `PASS    vs/w6b_teavm_rehearsal_test.vs  (29 passed, 0 failed)`; `DIRECT-EQUAL shim`, `DIRECT-EQUAL caps` | 29 passed, 0 failed; DIRECT-EQUAL shim + caps (46f3087f… / 7ea8a0ac…) (runs/w6b-direct-2c46c009.out) |
| W6-B (2) | `W6B-BAZEL-EXIT 0`; `BAZEL-EQUAL shim`, `BAZEL-EQUAL caps`; `W6-B GATE PASS` with all 4 lines PASS: dispatched-via-host, bep-notifications, installed, dependent-reload-pending | box cannot run Bazel: W6-B GATE PASS 4/4, rc 0, over the checked-in BEP fixture test/vs/fixtures/bep/cache-miss.jsonl (runs/w6b-fixture-2c46c009.out); on J the BEP is the real build's |

- The grant-refusal line must carry the §3.6 text verbatim:
  `this action can't run in-guest: its tool needs wasi:sockets, session grant has none — dispatching to host Bazel`
- On J, bep-notifications must include `:building`, because the output base is fresh. `:cached` alone means it was not a cache miss.
- Bazel's javac is not the box's, so classes.wasm may differ from `toolchain/fixtures/teavm-timefiles.wasm`. Record its sha256; it is not a FAIL (W4A-1 rule). shim and caps are derived from the import table and must be equal.
- Expected digests: shim `46f3087f5c8c130ea255b23eb66cbf00be25bb645ea1d6ef073306453e6efb99`, caps `7ea8a0ac1d4feace99ac106e30000947f649f5ce82e26f03df406735729465cd`. The box's TeaVM classes.wasm is 122,848 B, `da4e62f8de42aca49fd49aec2aa7e484f3e1e979ba196dbbac082f9a9270f822`.

## 6. Receipt fields (J fills these; do not copy the box numbers)

- STAGED / LOAD-START / LOAD-END:
- VS-TEST line / BATTERY-WALL-SEC:
- fresh ×2 / key table / RECORDS-CHECK:
- W6-A PASS line:
- W6-C lines ×5 + GATE:
- W6-B (1) PASS line / DIRECT-EQUAL ×2:
- W6B-BAZEL-EXIT / WALL-SEC / w6b-sha256.txt / BAZEL-EQUAL ×2:
- W6-B lines ×4 + GATE:
