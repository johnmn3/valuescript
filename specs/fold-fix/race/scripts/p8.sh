#!/usr/bin/env bash
# p8.sh batch — pair 8's analyzer on this box: pair 6's analyzer + HINTS + ROW v2 / DEFER (specs/fold-fix/race/rowdefer);
# every other source as pair 7 landed it (macros HINTS · jit/backend LOOPCALL · kernel SCAN · tests · scripts).
set -u -o pipefail
SF=/home/user/atom.broker/specs/fold-fix; T=/home/user/wt-collate; V=$T/vs; W=/home/user/build/p8
ts(){ TZ=America/New_York date '+%I:%M:%S %p ET'; }
sh16(){ sha256sum "$1" | cut -c1-16; }
mkdir -p $W/logs
case ${1:-} in
batch)
  echo "$(ts) base: pair 6's analyzer $(sh16 /home/user/vs-p6/vs/src/vs/analyzer.vs)"
  cp /home/user/vs-p6/vs/src/vs/analyzer.vs $V/src/vs/analyzer.vs || exit 1
  python3 $SF/pair7/fragments/hints/apply_hints.py $V 2>&1 | tail -2 | cut -c1-200 || exit 1
  python3 $SF/race/rowdefer/apply_rowdefer.py $V 2>&1 | tail -2 | cut -c1-300; [ ${PIPESTATUS[0]} = 0 ] || exit 1
  python3 $SF/race/rowdefer/apply_frtest.py $V 2>&1 | tail -1 | cut -c1-200; [ ${PIPESTATUS[0]} = 0 ] || exit 1
  echo "$(ts) SHAS analyzer $(sh16 $V/src/vs/analyzer.vs) macros $(sh16 $V/src/vs/macros.vs) jit $(sh16 $V/src/vs/jit_wasm.vs) backend $(sh16 $V/src/vs/wasm/backend.vs) program_runtime $(sh16 $V/src/vs/kernel/wasm/program_runtime.vs)"
  bash /home/user/build/scripts/p7.sh pins ;;
esac
