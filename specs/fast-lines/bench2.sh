#!/bin/bash
cd /workspace/jobs/vol/1brc/fastlines; D=$PWD/data; O=/workspace/jobs/vol/1brc/w13/tree/vs; export GATE_TRIES=360
./build.sh vans_fl; ./build.sh lc4g; EXTRA="lc_lseq2 lc_rl" ./verify.sh | tail -6
V=$O CAP=200 ./run.sh lc_lseq2_old $D/g5k.csv; V=$O CAP=200 ./run.sh lc_rl_old $D/g5k.csv; V=$O CAP=200 ./run.sh lc_split2_old $D/g500k.csv
for d in g500k.csv g5m.csv; do for t in lc_lseq2 lc_rl lc_split2; do CAP=400 ./run.sh $t $D/$d; done; done
CAP=300 ./run.sh vans_fl /workspace/jobs/vol/1brc/w13/bench/m5.txt
echo BENCH2-DONE
