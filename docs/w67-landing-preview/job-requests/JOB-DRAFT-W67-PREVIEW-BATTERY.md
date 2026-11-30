# DRAFT — NOT FILED. Do not run, file or forward. Filing with Toby/J (or bilbo/frodo) waits on John's explicit approval.
# JOB REQUEST (draft) — the full gate battery on the WAVE 6 + 7 LANDING PREVIEW
# Lane: jolt-clj-body (W4-D), reassigned the W6+7 landing preview by the coordinator 2026-11-30 3:18 AM ET
#   (mailbox bazel-grok/jolt-clj-body 8006bbeb64: "file the full battery as a JOB"). The coordinator's word is not
#   John's approval; this stays a draft until John says to file it.
# Job id (proposed): W67-PREVIEW-BATTERY-1
# Venue: J, or bilbo/frodo if Toby routes it there (longest job of the lane). Not hatch, not a seat's box. No Bazel.
# Never write under /home/john/j or any protected J path (docker, rescued, load-bb, cohost-jank-aot, atom.broker,
# tatwd-*, d15/d23/d24, collation-*, clje-tally-verify, job-agent-runs, j-queue, /home/john/.local, ~/bn).
# Nothing is pushed by the job.

Tree: johnmn3/valuescript bazel-grok/jolt-clj-body-w67-preview, code tip bbe0f4480d81d36670f1fd8de0e631b5fb149d1a (below) =
  integration 9c8cd10153
  + merge claude/bazel-w6-prep @ 92521fffab
  + merge claude/bazel-w6-gate @ b65b5d38d1
  + merge claude/bazel-w7-gate @ b687ca58a0 (cohost amended JOB-W7G-1 tip)
  + regenerate at the producers (build-gen / build-starlark / build-proof --tree)
Later commits on the branch are docs only (receipts, this draft).

1. What runs — one bash shell, stdout+stderr to `$VA/w67-battery.log`:

```
set -uo pipefail
VA=${VA:-$HOME/workspace/bazel-vs-impl/lanes/venue-w67/battery-1}
case "$VA" in /home/john/j|/home/john/j/*) echo "VA-REFUSED $VA (protected J path)"; exit 3 ;; esac
mkdir -p "$VA" && cd "$VA"
SHA=bbe0f4480d81d36670f1fd8de0e631b5fb149d1a
rm -rf valuescript && git clone -q --filter=blob:none https://github.com/johnmn3/valuescript.git valuescript
git -C valuescript checkout -q "$SHA" && test "$(git -C valuescript rev-parse HEAD)" = "$SHA" || { echo "STAGE-FAIL"; exit 8; }
cd valuescript; E=$VA/evidence; rm -rf "$E"; mkdir -p "$E"
export VS_ENGINE=wasmtime VS_TEST_TIMEOUT=900
echo "LOAD-START $(cat /proc/loadavg) $(TZ=America/New_York date '+%F %I:%M:%S %p ET')"
# (1) the standing battery — gate-battery is mode 100644, call it with bash
S=$(date +%s); bash scripts/gate-battery > "$E/gate-battery.log" 2>&1; echo "BATTERY-EXIT $? $(( $(date +%s)-S ))s"
# (2) the full suite run (every test/ file; the box ran the 31 named suites only)
S=$(date +%s); bin/vs test -v -j 3 > "$E/suites-all.log" 2>&1; echo "SUITES-EXIT $? $(( $(date +%s)-S ))s"
# (3) gates from the clean checkout, absolute root; gate-battery leaves .work/ (gitignored wasm) — move it aside first
mv .work "$VA/work.aside" 2>/dev/null
W="wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --env PWD=$PWD --dir /::/"
for t in check-build-gen-fresh check-caps-drift check-build-lock records build-proof; do bin/vs compile toolchain/$t.vs -o "$VA/$t.wasm"; done
$W "$VA/check-build-gen-fresh.wasm" "$PWD" > "$E/gen-fresh.log" 2>&1; echo "GENFRESH-EXIT $?"
$W "$VA/check-caps-drift.wasm" "$PWD"      > "$E/caps-drift.log" 2>&1; echo "DRIFT-EXIT $?"
$W "$VA/check-build-lock.wasm" "$PWD"      > "$E/build-lock.log" 2>&1; echo "LOCK-EXIT $?"
$W "$VA/records.wasm" check records         > "$E/records.log" 2>&1; echo "RECORDS-EXIT $?"
$W "$VA/build-proof.wasm" --tree "$PWD" "$VA/proof.edn" > "$E/proof-tree.log" 2>&1; echo "TREE-EXIT $?"
cmp build/proof.edn "$VA/proof.edn" && echo "CENSUS-BYTE-EQUAL" || echo "CENSUS-DIFFERS"
echo "LOAD-END $(cat /proc/loadavg) $(TZ=America/New_York date '+%F %I:%M:%S %p ET')"
# OPTIONAL: build-proof --package test-fixtures/build/mini needs out/ staged (not in git), incl. the narrowed
#   python.narrowed.wasm sha256 aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf (W4-B lpy-narrow @
#   3ce74e7d8d from input 739110bc…). That input is NOT on J; ship it via Toby/CAS first, or skip (the box ran it: PACKAGED 8/8).
```

Needs: wasmtime 45.x on PATH, java/clojure for hosts/jvm suites, ~3 GB disk, ~1–2 core-hours. No network beyond the clone.
Outputs: $VA/w67-battery.log and $VA/evidence/* -> posted back to bazel-grok/jolt-clj-body UPDATES.md through Toby.
Why: the §4.1 standing gate for the W6+7 landing — the box ran only the quick checks and 31 named suites.
Known wall (pre-existing on integration 9c8cd10153, per w6-prep 136fe7427c): session_hook_test (build-gen
  unknown-override //:miniprobe) — expect WALLED, not a regression of this tree.

STILL A DRAFT: NOT FILED.
