#!/usr/bin/env bash
# runall.sh <batch> — the measurements of this unit, by batch. ONE batch holds the lane's lock (it is started through
# lane-tools/bench.sh by runall-driver.sh) and runs its jobs up to PAR at a time, each into its own log under the
# scratch logs directory, framed like bench.sh frames one (### START / ### END rc=). A job whose log already ends is
# skipped, so a batch can be started again after a stop. None of these is a timing measurement: the `wall=` a probe
# prints is indicative only (jobs of one batch share the box with each other, and with nobody else).
set -uo pipefail
T=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/tools
P=/home/user/valuescript/docs/vs-flat-analysis/spikes/eve-pin/probes
L=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-pin/logs
PIN=/home/user/eve-0932-pin
PUB=/home/user/eve
SHIM="$P/shim-eve-host"
TYPES=/home/user/valuescript/test-kernels/types/cljc
SES="VS_CLI_HOST=embed VS_CLI_COMPILE=session"
mkdir -p "$L"
et() { TZ=America/New_York date '+%Y-%m-%d %H:%M:%S ET'; }
# job <log-name> [NAME=value ...] -- <command...>   (a value may hold spaces: each assignment is one word)
job() {
  local log="$L/$1.log"; shift
  local assign=()
  while [ $# -gt 0 ] && [ "$1" != -- ]; do assign+=("$1"); shift; done
  shift
  if [ -f "$log" ] && grep -q '^### .* END rc=' "$log"; then echo "skip $(basename "$log") (done)"; return 0; fi
  { echo "### $(et) START: ${assign[*]:+[${assign[*]}] }$*"; } > "$log"
  env "${assign[@]}" "$@" >> "$log" 2>&1
  local rc=$?
  echo "### $(et) END rc=$rc" >> "$log"
  echo "done $(basename "$log") rc=$rc"
}
PAR="${PAR:-3}"
pool() { while [ "$(jobs -rp | wc -l)" -ge "$PAR" ]; do wait -n; done; }
probe() { job "$1" -- "$T/flat-probe.sh" "$2" "${4:-$PIN}" "$3"; }   # probe <log> <ns> <label> [tree]
case "$1" in
  probes1)
    for ns in eve.flat eve.flat.check eve.flat.sio eve.flat.chunk eve.flat.place eve.flat.sister eve.flat.io eve.host; do
      pool; probe "p-$ns" "$ns" pin & done; wait ;;
  probes2)
    for ns in eve.flat.image eve.flat.build eve.flat.freeze eve.flat.stream eve.flat.transfer eve.flat.transit eve.deftype eve.dataset eve.array; do
      pool; probe "p-$ns" "$ns" pin & done; wait ;;
  ek)
    for set in xxh3 codec coll atom types; do
      pool; job "ek-pub-$set" -- "$T/ek-check.sh" "pub-$set" "$PUB" "$set" &
      pool; job "ek-pin-$set" -- "$T/ek-check.sh" "pin-$set" "$PIN" "$set" &
    done; wait ;;
  jvm)
    for p in definterface statics doubles bytebuffer zip proxy resolve reader satisfies satisfies2; do
      pool; job "j-$p" PROBE_TIMEOUT=300 "PROBE_FILE=$P/jvm/$p.vs" -- "$T/flat-probe.sh" "jvm-$p" "$PIN" jvm & done; wait ;;
  uses)
    for u in contract column flat-alone chunk flat; do
      pool; job "u-$u" PROBE_TIMEOUT=600 "PROBE_FILE=$P/use-$u.vs" -- "$T/flat-probe.sh" "use-$u" "$PIN" use & done
    pool; job u-deftype-pin "PROBE_ROOTS=$TYPES" "PROBE_FILE=$P/use-deftype.vs" -- "$T/flat-probe.sh" use-deftype "$PIN" pin &
    pool; job u-deftype-pub "PROBE_ROOTS=$TYPES" "PROBE_FILE=$P/use-deftype.vs" -- "$T/flat-probe.sh" use-deftype "$PUB" pub &
    pool; job u-deftype-inline-pin "PROBE_FILE=$P/use-deftype-inline.vs" -- "$T/flat-probe.sh" use-deftype-inline "$PIN" pin &
    wait ;;
  vsown)
    for ns in vs.net.blob-io vs.net.remote-atom vs.eve-disk; do
      pool; probe "v-$ns-pub" "$ns" pub "$PUB" &
      pool; probe "v-$ns-pin" "$ns" pin "$PIN" &
    done
    printf '(ns mp.main)\n(defmacro twice [x] (list (quote do) x x))\n(twice (println "expanded"))\n' > "$L/.macro.vs"
    pool; job c-embed-batch-macro PROBE_TIMEOUT=300 PROBE_ENV=VS_CLI_HOST=embed "PROBE_FILE=$L/.macro.vs" -- "$T/flat-probe.sh" user-macro "$PIN" embed-batch &
    wait ;;
  session)   # the session posture's discriminators: up to ~2 GiB each while they spin — two at a time
    printf '(ns sc.main)\n(defmacro twice [x] (list (quote do) x x))\n(println "macro defined, never called")\n' > "$L/.unused.vs"
    printf '(ns sc.main)\n(defmacro one [] 1)\n(println "macro of no parameters ->" (one))\n' > "$L/.noarg.vs"
    job c-session-unused PROBE_TIMEOUT=300 "PROBE_ENV=$SES" "PROBE_FILE=$L/.unused.vs" -- "$T/flat-probe.sh" session-unused "$PIN" session &
    job c-session-noarg PROBE_TIMEOUT=300 "PROBE_ENV=$SES" "PROBE_FILE=$L/.noarg.vs" -- "$T/flat-probe.sh" session-noarg "$PIN" session &
    wait ;;
  seat)
    job bbvs-pin-diag "BB_EXTRA_LIB_ROOTS=apps/network-atoms/test" -- "$T/bb-test-vs.sh" "$PIN" pin-diag &
    job bbvs-pub -- "$T/bb-test-vs.sh" "$PUB" pub &
    job ek-tests -- "$T/ek-tests.sh" &
    wait ;;
  tests)
    job tests-pub -- "$T/eve-tests-run.sh" pub "$PUB" &
    job tests-pin -- "$T/eve-tests-run.sh" pin "$PIN" &
    wait ;;
  shim)
    for ns in eve.hamt-util eve.flat.container eve.flat.check eve.net.codec; do
      pool; job "s-$ns-pin" "PROBE_ROOTS=$SHIM" -- "$T/flat-probe.sh" "$ns" "$PIN" shim-pin & done
    pool; job s-eve.net.codec-pub "PROBE_ROOTS=$SHIM" -- "$T/flat-probe.sh" eve.net.codec "$PUB" shim-pub &
    wait ;;
  shimtests)
    PAT='vs/(blob_enc|merkle_diff|merkle_sorted|net_load|net_run|net_walk|tl_01b_blob_roundtrip|tl_01c_blob_sha_index|tl_01d_blob_missing_error)_test\.vs$'
    job tests-shim-pub "TEST_ROOTS=$SHIM" -- "$T/eve-tests-run.sh" shim-pub "$PUB" "$PAT" &
    job tests-shim-pin "TEST_ROOTS=$SHIM" -- "$T/eve-tests-run.sh" shim-pin "$PIN" "$PAT" &
    wait ;;
  trial)
    job ek-trial-contract "EVE_KERNEL_TRIAL=tflat-contract eve.flat.contract - - vs.eve-kernel-test.eve-flat-contract test-kernels/flat/vs/eve_kernel_test/eve_flat_contract.vs" -- "$T/ek-check.sh" trial-contract "$PIN" tflat-contract &
    job ek-trial-source "EVE_KERNEL_TRIAL=tflat-source eve.flat.source - - vs.eve-kernel-test.eve-flat-source test-kernels/flat/vs/eve_kernel_test/eve_flat_source.vs" -- "$T/ek-check.sh" trial-source "$PIN" tflat-source &
    wait ;;
  *) echo "runall: unknown batch $1"; exit 2 ;;
esac
echo "BATCH $1 DONE $(et)"
