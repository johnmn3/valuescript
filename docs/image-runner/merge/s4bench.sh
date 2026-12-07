#!/usr/bin/env bash
# S4 for the static merge: vs.core/char-count("…") called in a wasm driver loop, three arms in one boot of the u1 image:
# linked (the image's own member), records-dev (core's own record, its callees var-routed through u.d<N>),
# records-static (the merged module's entry, record callees called directly; raw merge and wasm-opt -O3).
L=/workspace/image-runner-spike; W=$L/work/merge; IMG=$L/work/u1/u1.wasm TREE=$L/work/ex-core-u1
CW=""; [ -f $L/work/b4/u1.cwasm ] && CW="--cwasm $L/work/b4/u1.cwasm"; RC=$HOME/.cache/vs-boot/b4-u1-recs
N=${N:-2000000}; S=${S:-hello, records}
( cat $W/core.manifest; echo "$W/corem/merged.wasm fn records/merged-raw"; echo "$W/corem/merged-O3.wasm fn records/merged-O3"; echo "$W/s4m/merged-O3.wasm fn records/s4-merged-O3"; echo "$W/coremi/merged-O3.wasm fn records/mi-O3"; echo "$W/coremi/merged.wasm fn records/mi-raw" ) > $W/s4bench.manifest
P=records/vs.core/char-count/fn.wasm
export VS_SPIKE_BENCH="linked|IMAGE|f13846|$N|$S;records-dev|$P|\$entry|$N|$S;records-static-raw|$W/corem/merged.wasm|e5|$N|$S;records-static-O3|$W/corem/merged-O3.wasm|e5|$N|$S;records-static-O3-s4closure|$W/s4m/merged-O3.wasm|e${S4J}|$N|$S;static+image-direct-raw|$W/coremi/merged.wasm|e5|$N|$S;static+image-direct-O3|$W/coremi/merged-O3.wasm|e5|$N|$S"
mkdir -p $W/ses-b; printf 'eval 1 7\n(+ 1 2)\nstat 2 0\n' > $W/s4b.in
timeout 600 $L/work/wt/vs-embed-s4 --symtab $TREE/META-INF/vs/image.symtab $CW --rec-cwasm $RC --manifest $W/s4bench.manifest --root $TREE --exec-load abi --dir $W/ses-b::/ $IMG session exec lazy session.vs < $W/s4b.in > $W/s4bench.out 2>&1
grep -aE 'S4-MERGE|VS-EMBED-BOOT|^R 1|^E 1' $W/s4bench.out
