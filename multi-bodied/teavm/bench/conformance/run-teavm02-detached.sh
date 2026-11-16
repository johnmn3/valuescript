#!/usr/bin/env bash
# C0-conformance holder-6 detached runner: TeaVM proof build, chunk-02 only.
# Session-survival: launched via setsid/nohup. Load discipline: wait until
# load1 <= 8 before starting; claim START/END in heavy-legs.txt itself.
# Validates output and banks it via bank_files.py.
set -u
WORK=/home/hatch/workspace/teavm-work/conformance
WT=/home/hatch/workspace/teavm-wt/c0-conformance
OUTDIR=$WORK/teavm-chunks
mkdir -p "$OUTDIR"
LOG=$OUTDIR/run-teavm02.log
CLAIMS=/home/hatch/workspace/teavm-coord/heavy-legs.txt
exec >> "$LOG" 2>&1
echo "=== run-teavm02 detached start $(TZ=America/New_York date '+%F %T %Z') pid=$$ load=$(cut -d' ' -f1 /proc/loadavg) ==="
while :; do
  L=$(cut -d' ' -f1 /proc/loadavg)
  OK=$(awk -v l="$L" 'BEGIN{print (l<=8.0)?1:0}')
  [ "$OK" = "1" ] && break
  echo "--- teavm chunk-02 waiting load1=$L > 8 $(TZ=America/New_York date '+%F %T %Z') ---"
  sleep 30
done
echo "START c0-conformance teavm-chunk-02-proof (one build.sh build HEAP=2500m OPT=2 + node run, detached) started $(TZ=America/New_York date '+%F %T %Z') load=$L — holder6" >> "$CLAIMS"
bash "$WT/multi-bodied/teavm/bench/conformance/run-teavm-chunked.sh" \
  "$WORK/clojure-clojure-1.12.0" "$WORK/build-teavm1" "$OUTDIR" 02
OUT="$OUTDIR/chunk-02.out.txt"
NAMES=$(wc -l < "$WT/multi-bodied/teavm/bench/conformance/chunk-02-namespaces.txt")
CON=$(grep -c '^CONFORM ' "$OUT" 2>/dev/null || true); LF=$(grep -c '^LOADFAIL' "$OUT" 2>/dev/null || true)
DONE=$(grep -c '^CONFORM-DONE' "$OUT" 2>/dev/null || true); BF=$(grep -c '^BUILDFAIL' "$OUT" 2>/dev/null || true)
echo "=== teavm chunk-02 validate names=$NAMES conform=$CON loadfail=$LF done=$DONE buildfail=$BF ==="
if [ "$BF" != "1" ] && [ $((CON+LF)) -eq "$NAMES" ] && [ "$DONE" = "1" ]; then
  python3 /home/hatch/workspace/teavm-coord/bank_files.py --branch lane-m/teavm-c0-conformance \
    --message "c0-conformance: bank teavm chunk-02 (conform=$CON loadfail=$LF of $NAMES ns)" \
    --file "multi-bodied/teavm/bench/conformance/teavm-chunk-02.txt=$OUT" 2>&1 | tail -2
else
  echo "=== teavm chunk-02 NOT a valid pass list — banking build log tail as evidence ==="
  tail -100 "$OUTDIR/chunk-02.build.log" > "$OUTDIR/chunk-02.build.tail.txt" 2>/dev/null || true
  python3 /home/hatch/workspace/teavm-coord/bank_files.py --branch lane-m/teavm-c0-conformance \
    --message "c0-conformance: teavm chunk-02 proof FAILED (buildfail=$BF conform=$CON loadfail=$LF) - build log tail evidence" \
    --file "multi-bodied/teavm/bench/conformance/teavm-chunk-02.build.tail.txt=$OUTDIR/chunk-02.build.tail.txt" \
    --file "multi-bodied/teavm/bench/conformance/teavm-chunk-02.txt=$OUT" 2>&1 | tail -2
fi
echo "END c0-conformance teavm-chunk-02-proof ended $(TZ=America/New_York date '+%F %T %Z') — holder6 detached" >> "$CLAIMS"
echo "=== run-teavm02 ALL DONE $(TZ=America/New_York date '+%F %T %Z') load=$(cut -d' ' -f1 /proc/loadavg) ==="
