#!/usr/bin/env bash
# evefresh.sh — the full-eve sessions of evefull written again (--write-only) into a base WITHOUT the eve family's old
# records; then the bundle (guard) and one install (traps)
set -uo pipefail
VS=/home/user/valuescript; SB=/home/user/w/ab/sb; O=/home/user/w/evefull; F=$O/fresh2; rm -rf $F; mkdir -p $F
ts() { TZ=America/New_York date '+%I:%M:%S %p ET'; }
cp -a $VS/records $F/rec
python3 - $F/rec $SB/toolchain/eve-closure.txt <<'PY'
import os, sys, shutil
root, lst = sys.argv[1:]
srcs = {l.strip() for l in open(lst) if l.strip()}
n = 0
for ns in os.listdir(root):
    p = os.path.join(root, ns)
    if not os.path.isdir(p): continue
    for d in os.listdir(p):
        r = os.path.join(p, d, 'record')
        if not os.path.isfile(r): continue
        src = next((l.split(' ', 1)[1].strip() for l in open(r, encoding='latin1') if l.startswith('source ')), None)
        if src in srcs: shutil.rmtree(os.path.join(p, d)); n += 1
print(f'EVEFRESH2 base: {n} eve-family records removed')
PY
t0=$(date +%s)
VS_CLI_SESSION_IMAGE=/home/user/R/probe2/link/byform.wasm python3 $VS/toolchain/eve-mint-par $SB/toolchain/eve-closure.txt $F/rec $O/w --groups 4 --jobs 4 --root $SB --write-only > $F/write.log 2>&1
echo "EVEFRESH2 write rc $? $(( $(date +%s)-t0 )) s · $(grep -E 'XCHECK|taken' $F/write.log | tr '\n' ' ' | cut -c1-250)"
python3 $SB/toolchain/served-stream records $F/rec $F/s $SB > $F/stream.log 2>&1; echo "EVEFRESH2 stream rc $? · $(grep -E 'RECORDS-BUNDLE|SERVED-STREAM' $F/stream.log | tr '\n' ' ' | cut -c1-300)"
[ -s $F/s/eve.vsrb ] || exit 1
mkdir -p $F/inst/r0 && cp $F/s/eve.vsrb $F/inst/r0/
t0=$(date +%s)
{ printf 'inst 6 8\neve.vsrb'; printf 'quit 7 0\n'; } | timeout 900 $VS/term/hosts/c/vs-embed --exec-load abi --dir $F/inst/r0::/ /home/user/R/probe2/link/byform.wasm session lazy macros x.vs > $F/inst/rows 2> $F/inst/err
echo "EVEFRESH2 install rc $? · $(( $(date +%s)-t0 )) s · L $(grep -c '^L ' $F/inst/rows) · ran $(grep -c ':ran' $F/inst/rows) · ran-trapped $(grep -c ran-trapped $F/inst/rows) · E $(grep -c '^E ' $F/inst/rows) · $(ts)"
grep -o 'text=[^ ]*' $F/inst/rows | sort | uniq -c | sort -rn | head -5
echo "EVEFRESH2 hctx span: $(grep '^span' $F/rec/eve.flat.chunk/%49%48andle%50os--vs-t--hctx/record | cut -c1-30) · @-traps $(grep -c 'ran-trapped.*text=@' $F/inst/rows) · empty-text traps $(grep -c 'ran-trapped$' $F/inst/rows)"
