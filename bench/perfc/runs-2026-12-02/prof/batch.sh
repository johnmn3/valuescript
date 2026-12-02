# bench seat measurement driver (not pipeline): perf every op of prof_rows.clj on warm native, one at a time.
cd /home/user/m/c2; export XDG_CACHE_HOME=/home/user/m/xdg2 VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1
P=/home/user/m/prof; R=$P/reports; mkdir -p $R
echo "start $(TZ=America/New_York date '+%I:%M:%S %p ET') load $(cut -d' ' -f1-3 /proc/loadavg)" > $P/batch.log
for op in "$@"; do
  n=100000; case $op in vec-seq-only) n=10000 ;; esac
  out=$(perf record -e cpu-clock -F 499 --call-graph dwarf,16384 -o $P/cur.data -- bin/vs run $P/prof_rows.clj $op $n 4 2>&1 | grep -E "^PROF")
  s=$(python3 $P/map/report2.py $P/cur.data $P/map/prof.all.tsv 73171ab2e01a0b05 "$out n $n" $R/$op 2>> $P/batch.err)
  echo "$op | $out | samples $s | load $(cut -d' ' -f1 /proc/loadavg)" >> $P/batch.log
done
rm -f $P/cur.data $P/cur.data.old
echo "end $(TZ=America/New_York date '+%I:%M:%S %p ET') load $(cut -d' ' -f1-3 /proc/loadavg)" >> $P/batch.log
