#!/bin/bash
# L-SEQPORT pair-1 feed: apply the drafted kind-5 edits to program_runtime.vs via vs src!
export PATH=/home/hatch/.local/bin:$PATH
cd ~/workspace/wt/vs-1brc-lseqport || exit 1
export VS_SRC_WORK=$(mktemp -d ~/workspace/lseqport-tmp/vs-src.XXXXXX)
F=vs/src/vs/kernel/wasm/program_runtime.vs
D=vs/.work/defs
LOG(){ echo "[$(date +%H:%M:%S)] $*"; }
run(){ LOG "RUN: $1"; shift; timeout 2400 "$@"; LOG "rc=$?"; }
run warm-read vs/bin/vs src $F seqkind
run insert-lvp       vs/bin/vs src! $F insert! lrp after --save -- "$(cat $D/lv_lvp.txt)"
run insert-linekey   vs/bin/vs src! $F insert! lvp after --save -- "$(cat $D/lv_line_key.txt)"
run insert-countkey  vs/bin/vs src! $F insert! lv_line_key after --save -- "$(cat $D/lv_count_key.txt)"
run insert-lvcount   vs/bin/vs src! $F insert! lv_count_key after --save -- "$(cat $D/lv_count.txt)"
run insert-lvat      vs/bin/vs src! $F insert! lv_count after --save -- "$(cat $D/lv_at.txt)"
run insert-lvitems   vs/bin/vs src! $F insert! lv_at after --save -- "$(cat $D/lv_items.txt)"
for n in seqkind seqn seqat eqv_m wide_of coll_hash cnt kcanon cmp_class pcompare nclass leg_ifnp; do
  run replace-$n vs/bin/vs src! $F $n --save -- "$(cat $D/$n.new.txt)"
done
run readback-seqkind vs/bin/vs src $F seqkind
run readback-lvp     vs/bin/vs src $F lvp
run src-status       vs/bin/vs src status
LOG "FEED DONE"
