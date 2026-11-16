#!/bin/bash
# C0-leak tenth holder: Step 0 probe measures on the bench4 build.
cd ~/workspace/teavm-work/leak
N24=/usr/bin/node
N22=~/workspace/teavm-work/leak/tools/node22x/bin/node
echo "START $(TZ=America/New_York date '+%Y-%m-%d %H:%M ET') node24=$($N24 --version) node22=$($N22 --version) load=$(cat /proc/loadavg)"
echo "bench4 module: $(md5sum out-b4/classes.wasm)"

ROWS="gate-row call-coll-reduce call-internal-reduce loop-chunk manual-walk"

# 1. values at default heap, Node 24
for r in $ROWS; do
  timeout 300 $N24 out-b4/run-gc.js out-b4/classes.wasm $r 1 > logs/h10-val-$r.log 2> logs/h10-val-$r.err
  echo "value $r exit=$? $(grep '^ROW' logs/h10-val-$r.log | head -1)"
done

# 2. 64 MB exits x3, Node 24; Node 22 x3 on gate-row + any row exiting 0 on 24
for r in $ROWS; do
  ok=0
  for i in 1 2 3; do
    timeout 600 $N24 --max-old-space-size=64 out-b4/run-gc.js out-b4/classes.wasm $r 1 > logs/h10-$r-64-24-$i.log 2> logs/h10-$r-64-24-$i.err
    e=$?; echo "$r 64MB node24 rep$i exit=$e $(grep '^ROW' logs/h10-$r-64-24-$i.log | head -1)"
    [ $e -eq 0 ] && ok=1
  done
  if [ "$r" = "gate-row" ] || [ $ok -eq 1 ]; then
    for i in 1 2 3; do
      timeout 600 $N22 --max-old-space-size=64 out-b4/run-gc.js out-b4/classes.wasm $r 1 > logs/h10-$r-64-22-$i.log 2> logs/h10-$r-64-22-$i.err
      echo "$r 64MB node22 rep$i exit=$? $(grep '^ROW' logs/h10-$r-64-22-$i.log | head -1)"
    done
  fi
done

# 3. brink census (holder 8 method) on gate-row + collapsed candidates
for r in gate-row call-coll-reduce call-internal-reduce loop-chunk; do
  mkdir -p snap10/$r && cd snap10/$r && rm -f *.heapsnapshot
  timeout 900 $N24 --max-old-space-size=64 --heapsnapshot-near-heap-limit=3 ~/workspace/teavm-work/leak/out-b4/run-gc.js ~/workspace/teavm-work/leak/out-b4/classes.wasm $r 1 > ~/workspace/teavm-work/leak/logs/h10-$r-census-run.log 2> ~/workspace/teavm-work/leak/logs/h10-$r-census-run.err
  echo "$r census run exit=$? $(grep '^ROW' ~/workspace/teavm-work/leak/logs/h10-$r-census-run.log | head -1)"
  cd ~/workspace/teavm-work/leak
  snap=$(ls -t snap10/$r/*.heapsnapshot 2>/dev/null | head -1)
  if [ -n "$snap" ]; then
    timeout 1200 python3 snap8/census.py "$snap" snap10/$r-census.csv 8 > logs/h10-$r-census.log 2>&1
    echo "$r census: $(grep -m1 'nodes=' logs/h10-$r-census.log)"
    grep -i 'java.lang.Long' snap10/$r-census.csv | head -2
  else
    echo "$r census: NO SNAPSHOT (run completed under the limit?)"
  fi
done
echo "STEP0 MEASURES DONE $(TZ=America/New_York date '+%Y-%m-%d %H:%M ET') load=$(cat /proc/loadavg)"
