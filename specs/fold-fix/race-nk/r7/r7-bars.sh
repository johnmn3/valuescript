#!/bin/bash
# r7-bars.sh — R7's repeat and cold tables, run on a quiet box (no lane running): vanilla and cfast, v500k / m5, 1 and 4
# workers, best of 9 interleaved. Appends to /home/user/w/runs/after-r7.log.
L=/home/user/w/runs/after-r7.log
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" >> $L; }
B=/home/user/valuescript; W=/home/user/w; V=$W/bench/v500k.txt; M=$W/bench/m5.txt; H=$B/specs/fold-fix/race-nk
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH
cd $W/bin
ROWS=( "vs-van-v500k-1w|1|$V|vs:$B:vanilla_stream|250000 phases" "vs-van-v500k-4w|4|$V|vs:$B:vanilla_stream|250000 phases"
       "vs-van-m5-1w|1|$M|vs:$B:vanilla_stream|250000 phases" "vs-van-m5-4w|4|$M|vs:$B:vanilla_stream|250000 phases" )
CF=( "cfast-v500k-1w|1|$V|cfast" "cfast-v500k-4w|4|$V|cfast" "cfast-m5-1w|1|$M|cfast" "cfast-m5-4w|4|$M|cfast" )
say "REPEAT table start, load1 $(cut -d' ' -f1 /proc/loadavg)"
python3 $H/tools/bars.py 9 "${ROWS[@]}" "${CF[@]}" > $H/results/r7-repeat-bars.txt 2>&1
say "COLD table start, load1 $(cut -d' ' -f1 /proc/loadavg)"
VS_MESH_FOLD=0 python3 $H/tools/bars.py 9 "${ROWS[@]}" "${CF[@]}" > $H/results/r7-cold-bars.txt 2>&1
say "AFTER-R7 DONE"
