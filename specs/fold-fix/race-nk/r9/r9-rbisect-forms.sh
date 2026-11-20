#!/bin/bash
# r9-rbisect-forms.sh <tag> <name>… — DIAGNOSTIC: R9c with the named vs.analyzer defs put back to R8 (source: the forms
# spliced by tools/splice_forms.py; records: each def's directory from R8's tree, or removed when R8 has none), link +
# land; says whether the new builder's own `core` verb passes. The clone is restored on any exit.
set -uo pipefail
TAG=$1; shift
T=/home/user/w/wt/tree; X=/home/user/w/wt/rbf-$TAG; B=/home/user/valuescript; R8=/home/user/w/wt/r8/records/vs.analyzer
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=/home/user/w/wt/r9c/tmp VS_PROCEDURE_STALE_OK=1
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
rm -rf $X; mkdir -p $X/keep; exec >>$X/rbisect.log 2>&1
cp -a $T/src/vs/analyzer.vs $X/keep/analyzer.vs; mv $T/records/vs.analyzer $X/keep/vs.analyzer
RESTORED=0
restore(){ [ $RESTORED = 1 ] && return; rm -rf $T/records/vs.analyzer; mv $X/keep/vs.analyzer $T/records/vs.analyzer; cp -a $X/keep/analyzer.vs $T/src/vs/analyzer.vs; RESTORED=1; say "clone restored"; }
trap restore EXIT
git -C $T show d661233cc:src/vs/analyzer.vs > $X/analyzer.r8.vs
python3 -I $B/specs/fold-fix/race-nk/r9/tools/splice_forms.py $X/analyzer.r8.vs $X/keep/analyzer.vs $T/src/vs/analyzer.vs "$@" | sed 's/^/  splice: /'
cp -a $X/keep/vs.analyzer $X/an
for nm in "$@"; do d=$(python3 -I -c "import urllib.parse,sys,os; n=sys.argv[1]; print(next((x for x in os.listdir(sys.argv[2]) if urllib.parse.unquote(x)==n), ''))" "$nm" $X/an)
  [ -n "$d" ] && rm -rf "$X/an/$d"
  d8=$(python3 -I -c "import urllib.parse,sys,os; n=sys.argv[1]; print(next((x for x in os.listdir(sys.argv[2]) if urllib.parse.unquote(x)==n), ''))" "$nm" $R8)
  [ -n "$d8" ] && cp -a "$R8/$d8" "$X/an/"; say "records: $nm ${d:+out}${d8:+ · from R8}"; done
cp -a $X/an $T/records/vs.analyzer
cp -a /home/user/w/wt/r9c/records $X/records; rm -rf $X/records/vs.analyzer; cp -a $X/an $X/records/vs.analyzer
(cd $T && python3 vs/toolchain/records.py linkstream $X/records $X/stream) > $X/linkstream.log 2>&1 || { say "RB-VERDICT $TAG: linkstream failed: $(grep -a STALE $X/linkstream.log | head -3 | tr '\n' '|')"; exit 1; }
(cd $T && KERNEL_KEYSTREAM=1 timeout 1800 vs/toolchain/byform-link $X/link $X/stream) > $X/link.log 2>&1; lrc=$?
restore
say "link rc=$lrc · $(grep -a 'byform VALID' $X/link/byform-link.log | tail -1 | cut -c1-80)"
[ $lrc = 0 ] || { say "RB-VERDICT $TAG: link failed"; exit 1; }
(cd $T && timeout 1800 vs/toolchain/byform-land $X/link $(git -C $T rev-parse HEAD)) > $X/land.log 2>&1; rc=$?
if grep -aq "FATAL the core verb" $X/land.log; then say "RB-VERDICT $TAG: core verb FAULTS with [$*] at R8";
elif grep -aq "core wrote" $X/land.log; then say "RB-VERDICT $TAG: core verb PASSES with [$*] at R8 · land rc=$rc";
else say "RB-VERDICT $TAG: inconclusive (land rc $rc)"; fi
