#!/bin/bash
# r9-rbisect.sh <tag> <ns>… — DIAGNOSTIC records bisect (never installed): R9c's records with each named namespace's
# records taken from R8's tree, linked (over the clone's current kernel/runtime) and landed; prints whether the new
# builder's own `core` verb passes. Answers which namespace's R9 records make the builder unable to walk itself.
set -uo pipefail
TAG=$1; shift
T=/home/user/w/wt/tree; X=/home/user/w/wt/rb-$TAG
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=/home/user/w/wt/r9c/tmp VS_PROCEDURE_STALE_OK=1
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
rm -rf $X; mkdir -p $X; exec >>$X/rbisect.log 2>&1
cp -a /home/user/w/wt/r9c/records $X/records
# the template is built from the CLONE's records (byform-link), the stream from $X/records: swap both, restore the clone
# after (run 1 of this tool swapped only $X/records: its builder came out byte-identical to R9c's — a void experiment)
# a corpus namespace's records are checked against the clone's SOURCE by linkstream (provenance), so its source file
# swaps with it (R8's text, from the clone's R8 commit d661233cc); everything restored on ANY exit (run \`an\` died at
# linkstream before restoring — repaired by hand)
mkdir -p $X/clone-keep $X/src-keep
src_of(){ case $1 in vs.analyzer) echo src/vs/analyzer.vs;; vs.core) echo src/vs/core.vs;; *) echo "";; esac; }
NSS="$*"; RESTORED=0
restore_clone(){ [ $RESTORED = 1 ] && return; for ns in $NSS; do [ -d $X/clone-keep/$ns ] && { rm -rf $T/records/$ns; mv $X/clone-keep/$ns $T/records/$ns; }
  f=$(src_of $ns); [ -n "$f" ] && [ -f $X/src-keep/$(basename $f) ] && cp -a $X/src-keep/$(basename $f) $T/$f; done; RESTORED=1; say "clone records + sources restored"; }
trap restore_clone EXIT
for ns in "$@"; do rm -rf $X/records/$ns; cp -a /home/user/w/wt/r8/records/$ns $X/records/$ns
  mv $T/records/$ns $X/clone-keep/$ns; cp -a /home/user/w/wt/r8/records/$ns $T/records/$ns
  f=$(src_of $ns); if [ -n "$f" ]; then cp -a $T/$f $X/src-keep/$(basename $f); git -C $T show d661233cc:$f > $T/$f; fi
  say "records: $ns from R8 (stream and clone)${f:+ + $f}"; done
(cd $T && python3 vs/toolchain/records.py linkstream $X/records $X/stream) > $X/linkstream.log 2>&1 || { say "RB-VERDICT $TAG: linkstream failed"; exit 1; }
(cd $T && KERNEL_KEYSTREAM=1 timeout 1800 vs/toolchain/byform-link $X/link $X/stream) > $X/link.log 2>&1; lrc=$?
restore_clone
say "link rc=$lrc · $(grep -a 'byform VALID' $X/link/byform-link.log | tail -1 | cut -c1-80)"
[ $lrc = 0 ] || { say "RB-VERDICT $TAG: link failed"; exit 1; }
(cd $T && timeout 1800 vs/toolchain/byform-land $X/link $(git -C $T rev-parse HEAD)) > $X/land.log 2>&1; rc=$?
if grep -aq "FATAL the core verb" $X/land.log; then say "RB-VERDICT $TAG: core verb FAULTS (with $*)";
elif grep -aq "core wrote" $X/land.log; then say "RB-VERDICT $TAG: core verb PASSES (with $* from R8) · land rc=$rc";
else say "RB-VERDICT $TAG: inconclusive (land rc $rc: $(grep -a FATAL $X/land.log | tail -1 | cut -c1-120))"; fi
