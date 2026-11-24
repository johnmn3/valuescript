#!/usr/bin/env bash
# evefull.sh — eve's whole family (eve-closure + StrictMath/Math at 129-130), minted SPLIT (4 groups) on probe 2's image
# into a scratch copy of the records tree, then its install bundle (the link-flavor guard) and one install (traps)
set -uo pipefail
VS=/home/user/valuescript; SB=/home/user/w/ab/sb; O=/home/user/w/evefull; rm -rf $O; mkdir -p $O
ts() { TZ=America/New_York date '+%I:%M:%S %p ET'; }
export VS_CLI_SESSION_IMAGE=/home/user/R/probe2/link/byform.wasm
cp -a $VS/records $O/rec
git -C $VS archive 42486bcc4f records/java.lang.%4dath records/java.lang.%53trict%4dath | tar -x -C $O --strip-components=0 -f - 2>/dev/null
rm -rf $O/rec/java.lang.%4dath $O/rec/java.lang.%53trict%4dath   # minted fresh below, not carried
rm -rf $O/records
echo "EVEFULL start $(ts) · $(wc -l < $SB/toolchain/eve-closure.txt) files · load $(cut -d' ' -f1-3 /proc/loadavg)"
t0=$(date +%s)
python3 $VS/toolchain/eve-mint-par $SB/toolchain/eve-closure.txt $O/rec $O/w --groups 4 --jobs 4 --root $SB > $O/mint.log 2>&1
echo "EVEFULL mint rc $? · $(( $(date +%s)-t0 )) s · $(grep -E 'EVE-PAR (g[0-9]+: session|XCHECK|: wall)' $O/mint.log | tr '\n' ' ' | cut -c1-700) · load $(cut -d' ' -f1-3 /proc/loadavg) · $(ts)"
mkdir -p $O/inst/r0
python3 $SB/toolchain/served-stream records $O/rec $O/s $SB > $O/stream.log 2>&1; echo "EVEFULL stream rc $? · $(grep -E 'RECORDS-BUNDLE|SERVED-STREAM|link-flavored' $O/stream.log | tr '\n' ' ' | cut -c1-300)"
[ -s $O/s/eve.vsrb ] || exit 1
cp $O/s/eve.vsrb $O/inst/r0/
t0=$(date +%s)
{ printf 'inst 6 8\neve.vsrb'; printf 'quit 7 0\n'; } | timeout 900 $VS/term/hosts/c/vs-embed --exec-load abi --dir $O/inst/r0::/ $VS_CLI_SESSION_IMAGE session lazy macros x.vs > $O/inst/rows 2> $O/inst/err
echo "EVEFULL install rc $? · $(( $(date +%s)-t0 )) s · L $(grep -c '^L ' $O/inst/rows) · ran-trapped $(grep -c ran-trapped $O/inst/rows) · E $(grep -c '^E ' $O/inst/rows) · $(ts)"
grep -o 'text=[^ ]*' $O/inst/rows | sort | uniq -c | sort -rn | head -5
