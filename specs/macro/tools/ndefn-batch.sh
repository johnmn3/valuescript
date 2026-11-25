#!/bin/bash
# ndefn-batch.sh <mod> <ns> — (VS= the repository, default /home/user/valuescript) ndefn.sh --all with the encodes batched (kernel-encode over a vector of consecutive defns,
# as toolchain/kernel-census's KERNEL_CENSUS_CHUNK does): MEASURED here, 40 defns in one process 4.2 s against ~5 s a defn
# one a process; the batched K lines equal the single-defn ones (41/41, program_runtime 200..240). Then ndefn.sh
# (NDEFN_RESUME=1: every encode found) writes the bodies, the records and the diff; then install.
set -uo pipefail
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:/opt/node22/bin:$PATH
mod=$1 ns=$2; VS=${VS:-/home/user/valuescript}; cd $VS; K=$VS/.work/kc/$mod; rel=.work/kc/$mod; mkdir -p $K
port=src/vs/kernel/wasm/$mod.vs
run(){ wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir "$VS::/" "$@"; }
ENC=$(bash scripts/vs-wasm-leg --tool kernel-encode 2>/dev/null | tail -1); [ -s "$ENC" ] || { echo "no kernel-encode"; exit 1; }
WP=$VS/.work/kc/wat-port.wasm; [ -s $WP ] || { echo "no wat-port.wasm"; exit 1; }
run $WP plan $port 65536 --context $rel/context --defns $rel/defns > $K/plan 2> $K/plan.err || { tail -c 400 $K/plan.err; exit 1; }
n=$(wc -l < $K/defns); echo "$mod: $n defns"
python3 -I - $port $K/defns $K 100 <<'PY'
import sys, os
port, defns, K, ch = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
src = open(port, 'rb').read(); sp = [tuple(map(int, l.split())) for l in open(defns)]
def done(i):
    p = '%s/enc-%d.out' % (K, i)
    return os.path.exists(p) and any(l.startswith('K %d ' % i) for l in open(p))
todo = [i for i in range(len(sp)) if not done(i)]
runs, cur = [], []
for i in todo:
    if cur and (i != cur[-1] + 1 or len(cur) >= ch): runs.append(cur); cur = []
    cur.append(i)
if cur: runs.append(cur)
with open(K + '/batches', 'w') as o:
    for r in runs:
        open('%s/batch-%d.vs' % (K, r[0]), 'wb').write(b'[' + b'\n'.join(src[a:b] for a, b in sp[r[0]:r[-1] + 1]) + b'\n]')
        o.write('%d %d\n' % (r[0], len(r)))
print('to encode', len(todo), 'in', len(runs), 'batches')
PY
enc_batch(){ local s=$1 c=$2; run "$ENC" "$rel/context" "$rel/batch-$s.vs" $s k1 > "$K/batch-$s.out" 2> "$K/batch-$s.err" || { echo "batch $s rc $?"; return 1; }
  awk -v K="$K" '/^K /{print > (K "/enc-" $2 ".out"); close(K "/enc-" $2 ".out")} /^R /{print "REFUSED " $0}' "$K/batch-$s.out"; }
export -f enc_batch run; export K ENC rel VS
s=$(date +%s); xargs -P 3 -L 1 bash -c 'enc_batch "$@"' _ < $K/batches || { echo "a batch failed"; exit 1; }
echo "$mod: batches done in $(( $(date +%s) - s )) s"
NDEFN_RESUME=1 VS=$VS bash $VS/specs/macro/tools/ndefn.sh $mod $ns --all || exit 1
python3 -I $VS/specs/macro/tools/ndefn.py install $VS $K $ns
# MEASURED (streams 2/3/7's probe build, 2026-11-23 9:48-9:51 AM ET, 4 cores, load ~2.5): program_runtime --all 3,034 defns
# (2,793 left after a stopped one-a-process run) 175 s, boot 477 defns 30 s, vars 35 defns 2 s — the one-a-process run had
# done 241 defns in 631 s at 2 jobs.
