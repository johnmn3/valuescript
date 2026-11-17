#!/bin/bash
# r9-rbisect-u3b.sh — DIAGNOSTIC: R9c with ONLY U3 (b) undone in the analyzer (source: 76610f17b's analyzer hunk
# reversed; records: ses-mx-seen / ses-mx-registered? / ses-load-now-form? removed, ses-load-now? = R8's), link + land.
# A core verb that passes convicts U3 (b); one that faults convicts U4b's analyzer side.
set -uo pipefail
T=/home/user/w/wt/tree; X=/home/user/w/wt/rb-u3b; B=/home/user/valuescript
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=/home/user/w/wt/r9c/tmp VS_PROCEDURE_STALE_OK=1
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
rm -rf $X; mkdir -p $X/keep; exec >>$X/rbisect.log 2>&1
cp -a $T/src/vs/analyzer.vs $X/keep/analyzer.vs; mv $T/records/vs.analyzer $X/keep/vs.analyzer
RESTORED=0
restore(){ [ $RESTORED = 1 ] && return; rm -rf $T/records/vs.analyzer; mv $X/keep/vs.analyzer $T/records/vs.analyzer; cp -a $X/keep/analyzer.vs $T/src/vs/analyzer.vs; RESTORED=1; say "clone restored"; }
trap restore EXIT
git -C $B show 76610f17b -- src/vs/analyzer.vs > $X/u3b.patch
(cd $T && patch -R -p1 src/vs/analyzer.vs < $X/u3b.patch) > $X/patch.log 2>&1 || { say "RB-VERDICT u3b: the reverse patch failed: $(tail -2 $X/patch.log)"; exit 1; }
cp -a $X/keep/vs.analyzer $X/an; for d in "ses-mx-seen" "ses-mx-registered%3f" "ses-load-now-form%3f" "ses-load-now%3f"; do rm -rf "$X/an/$d"; done
cp -a "/home/user/w/wt/r8/records/vs.analyzer/ses-load-now%3f" "$X/an/"
cp -a $X/an $T/records/vs.analyzer
cp -a /home/user/w/wt/r9c/records $X/records; rm -rf $X/records/vs.analyzer; cp -a $X/an $X/records/vs.analyzer
say "u3b: analyzer source reversed for (b); records: 3 dirs out, ses-load-now? = R8's"
(cd $T && python3 vs/toolchain/records.py linkstream $X/records $X/stream) > $X/linkstream.log 2>&1 || { say "RB-VERDICT u3b: linkstream failed: $(tail -3 $X/linkstream.log | tr '\n' '|')"; exit 1; }
(cd $T && KERNEL_KEYSTREAM=1 timeout 1800 vs/toolchain/byform-link $X/link $X/stream) > $X/link.log 2>&1; lrc=$?
restore
say "link rc=$lrc · $(grep -a 'byform VALID' $X/link/byform-link.log | tail -1 | cut -c1-80)"
[ $lrc = 0 ] || { say "RB-VERDICT u3b: link failed"; exit 1; }
(cd $T && timeout 1800 vs/toolchain/byform-land $X/link $(git -C $T rev-parse HEAD)) > $X/land.log 2>&1; rc=$?
if grep -aq "FATAL the core verb" $X/land.log; then say "RB-VERDICT u3b: core verb FAULTS without U3 (b) -> U4b's analyzer side";
elif grep -aq "core wrote" $X/land.log; then say "RB-VERDICT u3b: core verb PASSES without U3 (b) -> U3 (b) · land rc=$rc";
else say "RB-VERDICT u3b: inconclusive (land rc $rc)"; fi
