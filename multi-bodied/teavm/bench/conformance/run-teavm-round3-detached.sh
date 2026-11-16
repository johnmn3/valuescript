#!/usr/bin/env bash
# C0-conformance detached runner: TeaVM body chunks 01 03 04 05 06 07
# (chunk-02 is the proof chunk, run by run-teavm02-detached.sh).
# Session-survival: setsid/nohup. Load discipline: before EACH chunk,
# wait until load1 <= 8 (poll 30 s). One build at a time. Each chunk is
# validated and banked via bank_files.py immediately; a BUILDFAIL chunk
# banks its build-log tail as evidence and the runner CONTINUES to the
# next chunk (a chunk-local classlib gap must not starve the others).
set -u
WORK=/home/hatch/workspace/teavm-work/conformance
WT=/home/hatch/workspace/teavm-wt/c0-conformance
OUTDIR=$WORK/teavm-chunks
mkdir -p "$OUTDIR"
LOG=$OUTDIR/run-teavm-round3.log
CLAIMS=/home/hatch/workspace/teavm-coord/heavy-legs.txt
exec >> "$LOG" 2>&1
echo "=== run-teavm-round3 detached start $(TZ=America/New_York date '+%F %T %Z') pid=$$ load=$(cut -d' ' -f1 /proc/loadavg) ==="
echo "START c0-conformance teavm-chunks-rest (chunks 01 03 04 05 06 07 sequential, one build at a time, HEAP=2500m, detached) started $(TZ=America/New_York date '+%F %T %Z') — holder6" >> "$CLAIMS"
for n in 01 03 04 05 06 07; do
  while :; do
    L=$(cut -d' ' -f1 /proc/loadavg)
    OK=$(awk -v l="$L" 'BEGIN{print (l<=8.0)?1:0}')
    [ "$OK" = "1" ] && break
    echo "--- teavm chunk-$n waiting load1=$L > 8 $(TZ=America/New_York date '+%F %T %Z') ---"
    sleep 30
  done
  echo "=== teavm chunk-$n launch $(TZ=America/New_York date '+%F %T %Z') load=$L ==="
  bash "$WT/multi-bodied/teavm/bench/conformance/run-teavm-chunked.sh" \
    "$WORK/clojure-clojure-1.12.0" "$WORK/build-teavm1" "$OUTDIR" "$n"
  OUT="$OUTDIR/chunk-$n.out.txt"
  NAMES=$(wc -l < "$WT/multi-bodied/teavm/bench/conformance/chunk-$n-namespaces.txt")
  CON=$(grep -c '^CONFORM ' "$OUT" 2>/dev/null || true); LF=$(grep -c '^LOADFAIL' "$OUT" 2>/dev/null || true)
  DONE=$(grep -c '^CONFORM-DONE' "$OUT" 2>/dev/null || true); BF=$(grep -c '^BUILDFAIL' "$OUT" 2>/dev/null || true)
  echo "=== teavm chunk-$n validate names=$NAMES conform=$CON loadfail=$LF done=$DONE buildfail=$BF ==="
  if [ "$BF" != "1" ] && [ $((CON+LF)) -eq "$NAMES" ] && [ "$DONE" = "1" ]; then
    python3 /home/hatch/workspace/teavm-coord/bank_files.py --branch lane-m/teavm-c0-conformance \
      --message "c0-conformance: bank teavm chunk-$n (conform=$CON loadfail=$LF of $NAMES ns)" \
      --file "multi-bodied/teavm/bench/conformance/teavm-chunk-$n.txt=$OUT" 2>&1 | tail -2
  else
    tail -100 "$OUTDIR/chunk-$n.build.log" > "$OUTDIR/chunk-$n.build.tail.txt" 2>/dev/null || true
    cp "$OUT.err" "$OUTDIR/chunk-$n.err.txt" 2>/dev/null || true
    python3 /home/hatch/workspace/teavm-coord/bank_files.py --branch lane-m/teavm-c0-conformance \
      --message "c0-conformance: teavm chunk-$n NOT a valid pass list (buildfail=$BF conform=$CON loadfail=$LF) - evidence banked" \
      --file "multi-bodied/teavm/bench/conformance/teavm-chunk-$n.build.tail.txt=$OUTDIR/chunk-$n.build.tail.txt" \
      --file "multi-bodied/teavm/bench/conformance/teavm-chunk-$n.txt=$OUT" 2>&1 | tail -2
  fi
done
echo "END c0-conformance teavm-chunks-rest ended $(TZ=America/New_York date '+%F %T %Z') — holder6 detached" >> "$CLAIMS"
echo "=== run-teavm-round3 ALL DONE $(TZ=America/New_York date '+%F %T %Z') load=$(cut -d' ' -f1 /proc/loadavg) ==="
