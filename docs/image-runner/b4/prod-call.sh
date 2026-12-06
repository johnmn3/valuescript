L=/workspace/image-runner-spike; W=$L/work/b4/run-u1-4-core; IMG=$L/work/u1/u1.wasm TREE=$L/work/ex-core-u1
CW=""; [ -f $L/work/b4/u1.cwasm ] && CW="--cwasm $L/work/b4/u1.cwasm"
( grep -av '^stat 99 0$' $W/edit.in; cat $W/bis4.in ) > $W/prodcall.in
rm -rf $W/ses4; mkdir -p $W/ses4
timeout 300 $L/work/wt/vs-embed-b4 --symtab $TREE/META-INF/vs/image.symtab $CW --manifest $L/work/lazy/empty.manifest --root $TREE --exec-load abi --dir $W/ses4::/ $IMG session exec lazy session.vs < $W/prodcall.in > $W/prodcall.out 2>&1
grep -aE '^(R|E) ' $W/prodcall.out | tail -3 | cut -c1-300
