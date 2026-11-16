#!/usr/bin/env bash
# C0-conformance holder-5 detached runner: JVM reference attempt-2, chunks 03-07.
# Session-survival: launched via setsid/nohup; survives the launching session.
# Load discipline: before EACH chunk, wait until load1 <= 8 (poll 30 s).
# One JVM at a time (run-jvm-chunked.sh is sequential). Banks each chunk
# via bank_files.py as soon as it validates.
set -u
WORK=/home/hatch/workspace/teavm-work/conformance
WT=/home/hatch/workspace/teavm-wt/c0-conformance
LOG=$WORK/chunks-jvm2/run3.log
CLAIMS=/home/hatch/workspace/teavm-coord/heavy-legs.txt
exec >> "$LOG" 2>&1
echo "=== run3 detached start $(TZ=America/New_York date '+%F %T %Z') pid=$$ load=$(cut -d' ' -f1 /proc/loadavg) ==="
echo "START c0-conformance jvm-chunks-attempt2-remaining (chunks 03-07 sequential, one JVM at a time, -Xmx1g, detached run3) started $(TZ=America/New_York date '+%F %T %Z') — holder5" >> "$CLAIMS"
for n in 03 04 05 06 07; do
  # load gate per chunk
  while :; do
    L=$(cut -d' ' -f1 /proc/loadavg)
    OK=$(awk -v l="$L" 'BEGIN{print (l<=8.0)?1:0}')
    [ "$OK" = "1" ] && break
    echo "--- chunk-$n waiting load1=$L > 8 $(TZ=America/New_York date '+%F %T %Z') ---"
    sleep 30
  done
  echo "=== chunk-$n launch $(TZ=America/New_York date '+%F %T %Z') load=$L ==="
  bash "$WT/multi-bodied/teavm/bench/conformance/run-jvm-chunked.sh" \
    "$WORK/clojure-clojure-1.12.0" "$WORK/chunks-jvm2" "$WORK/chunks-jvm2" "$n"
  OUT="$WORK/chunks-jvm2/chunk-$n.out.txt"
  NAMES=$(wc -l < "$WORK/chunks-jvm2/chunk-$n-namespaces.txt")
  CON=$(grep -c '^CONFORM ' "$OUT" || true); LF=$(grep -c '^LOADFAIL' "$OUT" || true)
  DONE=$(grep -c '^CONFORM-DONE' "$OUT" || true)
  echo "=== chunk-$n validate names=$NAMES conform=$CON loadfail=$LF done=$DONE ==="
  if [ $((CON+LF)) -eq "$NAMES" ] && [ "$DONE" = "1" ]; then
    python3 /home/hatch/workspace/teavm-coord/bank_files.py --branch lane-m/teavm-c0-conformance \
      --message "c0-conformance: bank attempt-2 chunk-$n (conform=$CON loadfail=$LF of $NAMES ns)" \
      --file "multi-bodied/teavm/bench/conformance/jvm-chunk-$n.txt=$OUT" 2>&1 | tail -2
  else
    echo "=== chunk-$n INVALID — NOT banked ==="
  fi
done
echo "END c0-conformance jvm-chunks-attempt2-remaining ended $(TZ=America/New_York date '+%F %T %Z') — holder5 run3" >> "$CLAIMS"
echo "=== run3 ALL DONE $(TZ=America/New_York date '+%F %T %Z') load=$(cut -d' ' -f1 /proc/loadavg) ==="
