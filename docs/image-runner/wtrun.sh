# wtrun.sh <tag> <manifest> : vs-embed-rec on u1, cwasm caches under ~/.cache/vs-boot/<key>/wasmtime
K=$HOME/.cache/vs-boot/f45b5f57dd240d58-core-wasmtime45; mkdir -p $K/recs
cd /workspace/image-runner-spike; S=$PWD/work/ses-wt-$1; rm -rf $S; mkdir -p $S
sh run-heavy.sh logs/wt-$1.log sh -c "timeout 300 work/wt/vs-embed-rec --symtab $PWD/work/ex-core-u1/META-INF/vs/image.symtab --cwasm $K/image.cwasm --rec-cwasm $K/recs --manifest $2 --root $PWD/work/ex-core-u1 --exec-load abi --dir $S::/ $PWD/work/u1/u1.wasm session exec lazy session.vs < $PWD/work/smoke.in 2>&1 | cut -c1-300 | tail -15"
