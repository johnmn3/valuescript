#!/usr/bin/env bash
# ab-install.sh <image> — item 2's A/B: eve's install bundle (served-stream records → eve.vsrb) installed alone
# (`inst` + `quit`) on <image>, A = the tree's closure (Math/StrictMath out), B = the closure with StrictMath and Math
# back at positions 129-130 (E15b's 73818d8cf8) and their records from 42486bcc4f. Prints each run's E rows.
set -uo pipefail
IMG="$1"; VS=/home/user/valuescript; O=/home/user/w/ab; rm -rf $O; mkdir -p $O
SB=$O/sb; mkdir -p $SB/toolchain
cp $VS/toolchain/records.py $VS/toolchain/served-stream $SB/toolchain/
ln -s $VS/src $SB/src; ln -s $VS/scripts $SB/scripts
{ cat $VS/toolchain/eve-closure.txt; printf 'src/java/lang/StrictMath.vs\nsrc/java/lang/Math.vs\n'; } > $SB/toolchain/eve-closure.txt
cp -a $VS/records $O/recA
cp -a $VS/records $O/recB
git -C $VS archive 42486bcc4f records/java.lang.%4dath records/java.lang.%53trict%4dath | tar -x -C $O/recB --strip-components=1
inst() {  # <name> <served-stream dir> <records> <tree root>
  local n=$1 tool=$2 rec=$3 root=$4 d=$O/$1
  mkdir -p $d/r0
  python3 $tool/served-stream records $rec $d/s $root > $d/stream.log 2>&1 || { echo "AB $n: served-stream failed: $(tail -2 $d/stream.log)"; return; }
  cp $d/s/eve.vsrb $d/r0/
  local t0=$(date +%s)
  { printf 'inst 6 8\neve.vsrb'; printf 'quit 4 0\n'; } | timeout 900 $VS/term/hosts/c/vs-embed --exec-load abi --dir $d/r0::/ "$IMG" \
    session lazy macros x.vs > $d/rows 2> $d/err
  echo "AB $n: rc $? · $(( $(date +%s)-t0 )) s · rows $(wc -l < $d/rows) · E $(grep -c '^E ' $d/rows)"
  grep '^E ' $d/rows | head -3 | cut -c1-300
}
inst A $VS/toolchain $O/recA $VS
inst B $SB/toolchain $O/recB $SB
