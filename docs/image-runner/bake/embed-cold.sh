#!/bin/bash
# in-process Cranelift per-record compile (the wasmtime embedder, cold per-record .cwasm cache), core manifest: re-derives §2h's 9.2 ms/record
R=/workspace/image-runner-spike; cd $R; K=$HOME/.cache/vs-boot/f45b5f57dd240d58-core-wasmtime45; C=$R/work/bake/recs-cold; rm -rf $C; mkdir -p $C
S=$R/work/ses-bake-embed; rm -rf $S; mkdir -p $S
echo "load1 $(cut -d' ' -f1 /proc/loadavg) free $(df -h /workspace | tail -1 | awk '{print $4}')"
s=$(date +%s%N); timeout 600 work/wt/vs-embed-rec --symtab $R/work/ex-core-u1/META-INF/vs/image.symtab --cwasm $K/image.cwasm --rec-cwasm $C --manifest $R/work/core.manifest --root $R/work/ex-core-u1 --exec-load abi --dir $S::/ $R/work/u1/u1.wasm session exec lazy session.vs < $R/work/smoke.in 2>&1 | cut -c1-400 | tail -12
echo "WALL $(( ($(date +%s%N)-s)/1000000 )) ms; recs cache: $(ls $C | wc -l) files $(du -sh $C | cut -f1)"
rm -rf $C
