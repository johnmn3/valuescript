set -u; W=/home/user/b1work/arm; V=/home/user/wt-1brc/vs; cd $W
sha256sum $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16
( cd $V && timeout 300 bash scripts/vs-wasm-leg --cli compile $W/sp.vs -o $W/sp.wasm ) > compile.log 2>&1; echo compile rc=$?
wasm2wat --enable-threads --enable-exceptions --enable-multi-memory sp.wasm -o sp.wat; echo w2w rc=$?
S=$(wasm-objdump -x -j Export sp.wasm | grep '"_start"' | grep -o 'func\[[0-9]*\]' | tr -dc 0-9); echo start=$S
python3 - "$S" <<'PY'
import sys,re
s=sys.argv[1];L=open('sp.wat').read().split('\n')
i=next(k for k,l in enumerate(L) if l.startswith(f'  (func (;{s};)'))
for k in range(i,len(L)-2):
    if L[k].strip()=='i32.const 0' and L[k+1].strip().startswith('call ') and L[k+2].strip()=='unreachable':
        L[k]='    nop';L[k+1]='    return';L[k+2]='    nop';print('patched',k);break
    if k>i and L[k].startswith('  (func'): print('NOPATCH');break
open('spp.wat','w').write('\n'.join(L))
PY
wat2wasm --enable-threads --enable-exceptions --enable-multi-memory spp.wat -o spp.wasm; echo w2w2 rc=$?
t0=$(date +%s%N); timeout 300 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --profile=guest,$W/sp.json,1ms spp.wasm > out.txt 2> err.txt; echo run rc=$? ms=$(( ($(date +%s%N)-t0)/1000000 )); cat out.txt; ls -la sp.json
echo ARM-DONE
