#!/bin/bash
# blocker 4 proof: produce an edit's records in one session (producer), boot a FRESH process on core manifest + those records
# (named by the patched embedder), call the edited core fn. usage: b4.sh <image: u1|u1r> <n: 1|4> <manifest: core|empty>
set -uo pipefail
IMGN=$1 N=$2 MAN=$3; L=/workspace/image-runner-spike; W=$L/work/b4/run-$IMGN-$N-$MAN${NAME:+-name$NAME}; rm -rf $W; mkdir -p $W/ses $W/ses2
if [ $IMGN = u1r ]; then IMG=$L/work/u1r/u1r.wasm TREE=$L/work/ex-redef; else IMG=$L/work/u1/u1.wasm TREE=$L/work/ex-core-u1; fi
E=$L/work/wt/vs-embed-b4; ms() { echo $(( ($(date +%s%N) - $1) / 1000000 )); }
req() { local n; n=$(printf '%s' "$2" | wc -c); printf 'eval %d %d\n%s' "$1" "$n" "$2"; }
P='(defn vs-prim-size [prim-name] (if (= prim-name "f64") 8 '
C='(defn prog-h-coll-pathlast? [sn i] (>= (+ i '; D=') (if (< sn 0) (- sn) sn)))'
{ req 1 "(in-ns 'vs.analyzer)"; req 3 "${P}1))"
  if [ "$N" = 4 ]; then
    req 5 "(in-ns 'vs.core)"; req 7 "${C}2${D}"
    req 9 "(in-ns 'vs.reader)"; req 11 '(defn vs-octal-digit? [b] (and (>= b 48) (<= b 56)))'
    req 13 "(in-ns 'vs.analyzer)"; req 15 '(declare lu-x? lu-coll?)'
    req 17 '(defn lu-mentions? [f x] (cond (reader-symbol? f) (lu-x? f x) (or (form-list? f) (lu-coll? f)) (let [n (form-count f)] (loop [i 0] (if (< i n) (if (lu-mentions? (form-nth f i) x) true (recur (+ i 2))) false))) :else false))'
  fi; printf 'stat 99 0\n'; } > $W/edit.in
CALLS='(str (vs.analyzer/vs-prim-size "x"))'
[ "$N" = 4 ] && CALLS=$(grep -o 'CALLS="(str \[.*' $L/work/pc/pc-release.sh | sed 's/^CALLS="//; s/"$//; s/\\"/"/g')
{ req 1 "$CALLS"; printf 'stat 2 0\n'; } > $W/call.in
CW=""; [ -f $L/work/b4/$IMGN.cwasm ] && CW="--cwasm $L/work/b4/$IMGN.cwasm"
RC=$HOME/.cache/vs-boot/b4-$IMGN-recs; mkdir -p $RC
t=$(date +%s%N); timeout 300 $E --symtab $TREE/META-INF/vs/image.symtab $CW --manifest $L/work/lazy/empty.manifest --root $TREE --exec-load abi --dir $W/ses::/ $IMG session exec lazy session.vs < $W/edit.in > $W/produce.out 2>&1
echo "STEP produce $(ms $t) ms · $(ls $W/ses/m*.wasm | wc -l) modules · V rows $(grep -c '^V ' $W/produce.out) · R: $(grep '^R ' $W/produce.out | tr '\n' '|' | cut -c1-200)"
RD=$W/ses; if [ "${RELOC:-1}" = 1 ]; then python3 $L/work/b4/tools/reloc.py $W/ses $W/rel > $W/reloc.out && RD=$W/rel; echo "STEP reloc $(tail -1 $W/reloc.out)"; fi
python3 - $W/produce.out $RD > $W/changed.manifest <<'PY'
import sys
# THE SESSION's load order (L rows); a request's one held fn record is named by its V row's var (#'ns/name)
rows=[l.split() for l in open(sys.argv[1], errors='replace')]; d=sys.argv[2]
var={r[1]: r[-1][2:] for r in rows if r and r[0]=='V' and r[-1].startswith("#'")}
held={}
for r in rows:
    if r and r[0]=='L' and r[2]=='0' and r[7].split(':')[-1]=='held': held.setdefault(r[1],[]).append(r[3])
for r in rows:
    if not r or r[0]!='L' or r[2]!='0': continue
    i,k,st=r[1],r[3],r[7]
    if st.startswith('0:ran'): print(f'{d}/m{k}.wasm form delta/m{k}')
    else: print(f'{d}/m{k}.wasm fn ' + (var[i] + ' ' + st.split(':')[0] if i in var and len(held.get(i,[]))==1 else f'delta/m{k}'))
PY
if [ $MAN = core ]; then cat $L/work/core.manifest $W/changed.manifest > $W/boot.manifest; else cp $W/changed.manifest $W/boot.manifest; fi
echo "changed.manifest:"; cat $W/changed.manifest | sed "s#$W/##"
[ "${NAME:-1}" = 1 ] && export VS_SPIKE_NAME_FNS=1; export VS_SPIKE_ROWARITY_FI=$([ $IMGN = u1r ] && echo 5018 || echo 5016); t=$(date +%s%N); timeout 300 $E --symtab $TREE/META-INF/vs/image.symtab $CW --rec-cwasm $RC --manifest $W/boot.manifest --root $TREE --exec-load abi --dir $W/ses2::/ $IMG session exec lazy session.vs < $W/call.in > $W/boot.out 2>&1
echo "STEP boot+call $(ms $t) ms · $(grep -c SPIKE-NAMED $W/boot.out) named · $(grep -c 'SPIKE-NAME FAILED' $W/boot.out) name-failed · X rows $(grep -c '^X ' $W/boot.out) · $(grep VS-EMBED-BOOT $W/boot.out | cut -c1-120)"
echo "ANSWER: $(grep -E '^(R|E) 1 ' $W/boot.out | cut -c1-200)"
