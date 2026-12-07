L=/workspace/image-runner-spike; W=$L/work/b4/run-u1-4-core; IMG=$L/work/u1/u1.wasm TREE=$L/work/ex-core-u1
CW=""; [ -f $L/work/b4/u1.cwasm ] && CW="--cwasm $L/work/b4/u1.cwasm"; RC=$HOME/.cache/vs-boot/b4-u1-recs
export VS_SPIKE_NAME_FNS=1 VS_SPIKE_ROWARITY_FI=5016
i=0
for f in '(vs.analyzer/vs-prim-size "x")' '(vs.core/prog-h-coll-pathlast? 5 3)' '(vs.reader/vs-octal-digit? 56)' '(vs.analyzer/lu-mentions? (vs.reader/form-list-of (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-push (vs.reader/reader-accum-new) (vs.reader/sym-of "+" nil)) (vs.reader/sym-of "b" nil)) (vs.reader/sym-of "x" nil))) "b")'; do
  i=$((i+1)); printf 'eval 1 %d\n%sstat 2 0\n' $(printf '%s' "$f" | wc -c) "$f" > $W/bis$i.in
  rm -rf $W/ses3; mkdir -p $W/ses3
  timeout 300 $L/work/wt/vs-embed-b4 --symtab $TREE/META-INF/vs/image.symtab $CW --rec-cwasm $RC --manifest $W/boot.manifest --root $TREE --exec-load abi --dir $W/ses3::/ $IMG session exec lazy session.vs < $W/bis$i.in > $W/bis$i.out 2>&1
  echo "== $f"; grep -aE '^(R|E) 1 ' $W/bis$i.out | cut -c1-300
done
