L=/workspace/image-runner-spike; W=$L/work/b4/run-u1-4-core; IMG=$L/work/u1/u1.wasm TREE=$L/work/ex-core-u1
CW=""; [ -f $L/work/b4/u1.cwasm ] && CW="--cwasm $L/work/b4/u1.cwasm"; RC=$HOME/.cache/vs-boot/b4-u1-recs
export VS_SPIKE_NAME_FNS=1 VS_SPIKE_ROWARITY_FI=5016 VS_EMBED_TRAP_TRACE=1
rm -rf $W/ses3; mkdir -p $W/ses3
timeout 300 $L/work/wt/vs-embed-b4 --symtab $TREE/META-INF/vs/image.symtab $CW --rec-cwasm $RC --manifest $W/boot.manifest --root $TREE --exec-load abi --dir $W/ses3::/ $IMG session exec lazy session.vs < $W/bis5.in > $W/bis5.out 2>&1
grep -aE '^(R|E) ' $W/bis5.out | cut -c1-400
