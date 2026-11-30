# JOB REQUEST — addressed to Toby
# Lane: compiled-hosts — close-out item 14, the full gate battery on the integration tip
# Job id: ITEM14-GATE-BATTERY
# STATUS: FILED 2026-11-30 9:16 AM ET. This is a receipt request; the lane does not wait on it.
# Format: toby/bazel-plan docs/bazel-plan/JOB-QUEUE.md. One heavy leg.
# Venue: J, or bilbo/frodo if Toby routes it there (longest job of the lane). Not hatch, not the box. No Bazel.
# Coordinator 2026-11-30 9:20 AM ET: write ONE JOB REQUEST for J on 3bfc095ecd (records check, every
#         suite, build-lock verify, check-caps-drift, check-build-lock), exact commands and the full sha.
#         RE-PIN this job to Toby's integration tip after Wave 7 lands (Wave 7 has not landed at filing;
#         landing previews are in flight on claude/bazel-w7-landing-preview3).
# Never write under /home/john/j or any protected J path (docker, rescued, atom.broker, tatwd-*, collation-*,
#         job-agent-runs, j-queue, /home/john/.local, ~/bn). Every clone is FRESH, in the venue area.
# Nothing is pushed or landed by this job.

1. What runs — on the venue, the block below in one shell, stdout+stderr logged to `$VA/item14-battery.log`.
   `set -uo pipefail` (not `-e`): every part runs and reports; PASS is read from the EXIT lines. `VA` is the
   lane venue area: ~/workspace/bazel-vs-impl/lanes/venue-bazel/item14-battery.

```
set -uo pipefail
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue-bazel/item14-battery}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA (protected J path)"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
# claude/zealous-lamport-t99phl @ 3bfc095ecd — Waves 0–6 plus the perf landing. Re-pin after Wave 7 lands.
SHA=3bfc095ecd414e0f658367a8ec2f037c592c676c
echo "TOOLS wasmtime=$(wasmtime --version) java=$(java -version 2>&1 | head -1) node=$(node --version 2>/dev/null)"
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"

rm -rf valuescript
git clone -q --filter=blob:none https://github.com/johnmn3/valuescript.git valuescript
git -C valuescript checkout -q "$SHA" && test "$(git -C valuescript rev-parse HEAD)" = "$SHA" || { echo "STAGE-FAIL"; exit 8; }
echo "STAGED $SHA"
cd valuescript
E=$VA/evidence; rm -rf "$E"; mkdir -p "$E"
export VS_ENGINE=wasmtime VS_TEST_TIMEOUT=900

# (1) records check — expect RECORDS-CHECK: stale 0 · doubled 0, exit 0
S=$(date +%s)
bin/vs compile toolchain/records.vs -o "$VA/records.wasm"
W="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/"
$W "$VA/records.wasm" check records > "$E/records.log" 2>&1
echo "RECORDS-EXIT $? $(( $(date +%s)-S ))s"
tail -n 5 "$E/records.log"

# (2) every suite — bin/vs test is tree-at-guest-root (--dir $PWD::/). Default suite plus the two legs.
S=$(date +%s)
bin/vs test -v > "$E/suites-all.log" 2>&1
echo "SUITES-EXIT $? $(( $(date +%s)-S ))s"
rg -n '^VS-TEST:' "$E/suites-all.log" || tail -n 20 "$E/suites-all.log"

# (3) build-lock verify — root bazel.lock.edn (toolchain/build-lock.vs verify)
S=$(date +%s)
bin/vs compile toolchain/build-lock.vs -o "$VA/build-lock.wasm"
$W "$VA/build-lock.wasm" verify "$PWD" > "$E/build-lock-verify.log" 2>&1
echo "LOCK-VERIFY-EXIT $? $(( $(date +%s)-S ))s"
tail -n 10 "$E/build-lock-verify.log"

# (4) check-caps-drift — tree mode
S=$(date +%s)
bin/vs compile toolchain/check-caps-drift.vs -o "$VA/check-caps-drift.wasm"
$W "$VA/check-caps-drift.wasm" "$PWD" > "$E/caps-drift.log" 2>&1
echo "DRIFT-EXIT $? $(( $(date +%s)-S ))s"
tail -n 10 "$E/caps-drift.log"

# (5) check-build-lock — tree mode, every bazel.lock.edn
S=$(date +%s)
bin/vs compile toolchain/check-build-lock.vs -o "$VA/check-build-lock.wasm"
$W "$VA/check-build-lock.wasm" "$PWD" > "$E/check-build-lock.log" 2>&1
echo "LOCK-CHECK-EXIT $? $(( $(date +%s)-S ))s"
tail -n 10 "$E/check-build-lock.log"

# Standing freshness gate (close-out item 14 historically includes it; not a substitute for (1)–(5))
S=$(date +%s)
bin/vs compile toolchain/check-build-gen-fresh.vs -o "$VA/check-build-gen-fresh.wasm"
$W "$VA/check-build-gen-fresh.wasm" "$PWD" > "$E/gen-fresh.log" 2>&1
echo "GENFRESH-EXIT $? $(( $(date +%s)-S ))s"
tail -n 10 "$E/gen-fresh.log"

# Standing scripts/gate-battery (mode 100644 on this tree — call with bash). Pre-existing script.
S=$(date +%s)
bash scripts/gate-battery > "$E/gate-battery.log" 2>&1
echo "BATTERY-EXIT $? $(( $(date +%s)-S ))s"
rg -n '^RESULT:' "$E/gate-battery.log" || tail -n 20 "$E/gate-battery.log"

echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET')"
```

   Named EXIT lines (the score):
   - RECORDS-EXIT 0 with `stale 0 · doubled 0`
   - SUITES-EXIT 0 with `VS-TEST: … fail=0` (see known wall below)
   - LOCK-VERIFY-EXIT 0
   - DRIFT-EXIT 0 (GREEN)
   - LOCK-CHECK-EXIT 0 (GREEN)
   - GENFRESH-EXIT 0 (PASS both halves)
   - BATTERY-EXIT 0 (`RESULT: GREEN`)

   Known wall, pre-existing on integration 9c8cd10153 / 3bfc095ecd (w6-prep 136fe7427c, W6 landing signal):
   `session_hook_test` (build-gen unknown-override //:miniprobe) — expect WALLED, not a regression of this tip.
   If that is the only suite wall, say so on the SUITES line and do not treat it as a new defect.

2. Staged from:
   - johnmn3/valuescript, branch `claude/zealous-lamport-t99phl`, sha
     `3bfc095ecd414e0f658367a8ec2f037c592c676c`.
     Verified 2026-11-30 9:14 AM ET:
     `git ls-remote https://github.com/johnmn3/valuescript.git refs/heads/claude/zealous-lamport-t99phl`
     → `3bfc095ecd414e0f658367a8ec2f037c592c676c`.
     (Waves 0–6 plus the perf landing: par-seed and mapcat C11.)
   - The filing commit that adds this file lives on `claude/bazel-item14-battery`, a descendant of that sha
     (docs only). The venue stages the integration sha above, not the filing commit, unless Toby prefers the
     filing tip (same tree for these checks).
   - After Wave 7 lands on integration, RE-PIN: replace SHA with Toby's new integration tip (ls-remote again)
     and re-file. Do not run this pin in place of that re-file once Wave 7 is on integration.

3. Needs: venue J, or bilbo/frodo; not hatch; not a seat's box. 4 cores, ~8 GB, about 1–2 core-hours
   (full `bin/vs test` plus five compiled tools). On PATH: git, wasmtime 45.0.1, gcc (vs-embed if bin/vs
   warms it), JDK (hosts/jvm suites), node. wabt optional (scripts/gate-battery gates 7–8). No Bazel.
   Network at clone time only.

4. Outputs: `$VA/item14-battery.log` and `$VA/evidence/` (records.log, suites-all.log, build-lock-verify.log,
   caps-drift.log, check-build-lock.log, gen-fresh.log, gate-battery.log). Post the *-EXIT lines and the
   VS-TEST / RECORDS-CHECK / RESULT summaries to the compiled-hosts mailbox through Toby. Nothing is
   committed back from the venue.

This filing is close-out item 14 on the current integration tip. It is not a Wave 6+7 landing preview
(that preview was reassigned to jolt-clj-body at 3:18 AM ET and run on bazel-grok/jolt-clj-body-w67-preview).
Land nothing from this job.
