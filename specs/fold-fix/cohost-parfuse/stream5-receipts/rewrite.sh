#!/usr/bin/env bash
# rewrite.sh <tag> [pos 0|1] — the proof's three trees written again from the sessions already run (eve-mint-par
# --write-only), each into a fresh copy of the base, with the tree's current records.py; then the two diffs
set -uo pipefail
TAG=$1 POS=${2:-1}; O=/home/user/w/proof; R=$O/rw-$TAG; rm -rf $R; mkdir -p $R
export RECORDS_FORMS_POS=$POS
for mode in serial sliced split; do
  case $mode in serial) a=(--groups 1 --jobs 1);; sliced) a=(--slices 4 --jobs 4);; split) a=(--groups 4 --jobs 4);; esac
  cp -a $O/base $R/$mode
  python3 /home/user/valuescript/toolchain/eve-mint-par $O/list $R/$mode $O/$mode.w "${a[@]}" --write-only > $R/$mode.log 2>&1
  echo "REWRITE $TAG $mode: $(grep -E 'XCHECK|taken' $R/$mode.log | tr '\n' ' ' | cut -c1-200)"
done
for mode in sliced split; do
  diff -rq $R/serial $R/$mode > $R/$mode.verify 2>&1
  echo "REWRITE $TAG VERIFY $mode vs serial: $(wc -l < $R/$mode.verify) files differ (pos-only $(grep -c ': pos$' $R/$mode.verify))"
done
