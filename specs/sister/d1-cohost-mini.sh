#!/bin/bash
# d1-cohost-mini.sh <phase> [<tree> <name>] — stream 6 open item 1: the cohost mini (wip25.sh step 3) on a given TeaVM tree.
#   prep          — wip25.sh's own prelude (lines 1..`export PATH NODEBIN M2`), verbatim: pin check, JDK 21 / Node 24, the
#                   lib set and Maven jars, the fork jars built from $WORK/repo. Writes $WORK/env.sh (FORK_CP, M2, NODEBIN).
#   run <tree> <name> — build-mini.sh from <tree> (EVEFILL=1 COHOST=1 strict, FORK_CP from $WORK/repo) into $WORK/<name>,
#                   then `run.mjs … evefill cohost battery`; prints the gate's own lines (WIP25-BATTERY …) plus the first
#                   COHOST-BOOT-ERR rows and every line naming memory-eve / EveBacked. Keeps <name>.run; deletes the build.
# WORK=/home/user/w/d1 (repo = a clone of atom.broker claude/blissful-ritchie-cp130i). One job at a time, each with a log.
set -u
WORK=${WORK:-/home/user/w/d1}; PH=${1:?phase}; export WORK
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
case $PH in
prep)
  export PIN=$(git -C $WORK/repo rev-parse HEAD) BRANCH=claude/blissful-ritchie-cp130i
  L=$(grep -n '^export PATH NODEBIN M2' $WORK/repo/multi-bodied/teavm/late/jobs/wip25.sh | cut -d: -f1)
  sed -n "1,${L}p" $WORK/repo/multi-bodied/teavm/late/jobs/wip25.sh > $WORK/prelude.sh
  source $WORK/prelude.sh
  { echo "export FORK_CP='$FORK_CP' M2='$M2' NODEBIN='$NODEBIN' PATH='$PATH'"; } > $WORK/env.sh
  say "PREP-DONE fork jars: $(echo $FORK_CP | tr ':' '\n' | wc -l) entries" ;;
run)
  T=${2:?tree}; N=${3:?name}; source $WORK/env.sh; MINI=$T/multi-bodied/teavm/late/mini; C=$WORK/build-$N
  say "variant $N · tree $(git -C $T log --oneline -1 | cut -c1-100)"
  (M2=$M2 HEAP=4g FORK_CP=$FORK_CP EVEFILL=1 COHOST=1 MINI_JAVA_PROPS=-Dteavm.spike.strict=true timeout 1800 bash $MINI/build-mini.sh $C) > $C.log 2>&1
  say "cohost-build rc=$?"; grep -E "BUILD-MS|MINI-IMAGE|COHOST:|exceeds" $C.log | cut -c1-200
  (cd $MINI && EVE_SNAP=$WORK/snap-$N timeout 1800 $NODEBIN run.mjs $C/out/classes.wasm $C/out/wasm-gc-runtime.js evefill cohost battery) > $C.run 2>&1
  say "cohost-run rc=$?"
  grep -q '^ADAPTER= ' $C.run && echo "WIP25-COHOST-PAST-NS-EVAL YES" || echo "WIP25-COHOST-PAST-NS-EVAL NO"
  grep -a '^ADAPTER= \|^COHOST-BOOT-REPORT' $C.run | head -2 | cut -c1-200
  E=0; for w in '=> 500500 ' '=> 610 ' '=> {:n 1, :k [1 2]} ' '=> "1.12.0" '; do grep '^COHOST-EVAL= ' $C.run | grep -qF "$w" && E=$((E+1)); done
  echo "WIP25-COHOST-EVAL $E/4"; echo "WIP25-BATTERY $(grep '^battery:' $C.run | head -1)"
  echo "boot errors: $(grep -c 'COHOST-BOOT-ERR' $C.run)"; grep -a 'COHOST-BOOT-ERR' $C.run | head -5 | cut -c1-300
  echo "memory-eve mentions: $(grep -ac 'memory-eve\|memory_eve\|EveBacked' $C.run)"; grep -a 'memory-eve\|memory_eve\|EveBacked' $C.run | head -5 | cut -c1-200
  rm -rf $C $WORK/snap-$N ;;
*) echo "unknown phase $PH"; exit 2 ;;
esac
