#!/usr/bin/env python3
# cp18-provenance.py <work> <tree> — CP18's kernel-provenance.json (procedure.md §3 "Provenance": the kernel leg's flag, the
# template leg's flag, the census and the runtime leg as separate fields). CP18 lands WITHOUT F2, so kernel.wasm is CP17's
# ad3b0e7f byte for byte (no kernel-rebuild input differs from 28dc8f141f): its kernel-leg evidence is CP15's build, carried
# from CP17's file; the runtime leg moved (fde23ec814) and the pair is new.
import hashlib, json, os, re, subprocess, sys
D, T = sys.argv[1:3]
K = os.path.join(T, 'src/vs/kernel/wasm')
sha = lambda p: hashlib.sha256(open(p, 'rb').read()).hexdigest()
P = json.loads(subprocess.run(['git', '-C', T, 'show', '28dc8f141f:src/vs/kernel/wasm/kernel-provenance.json'],
                              capture_output=True, check=True).stdout)
log = open(os.path.join(D, 'chain.log'), errors='replace').read()
gate = re.findall(r'SPEED-GATE: (new [^\n]*PASS)', log)[-1]
held = re.findall(r'heavy.lock held ([^\n]*)', log)[-1]
kw, rw = os.path.join(K, 'kernel.wasm'), os.path.join(K, 'runtime.wasm')
assert sha(kw).startswith('ad3b0e7f423d5238'), 'kernel.wasm is not CP17\'s'
wo = subprocess.run(['wasm-objdump', '-x', '-j', 'Export', kw], capture_output=True, text=True).stdout
wr = subprocess.run(['wasm-objdump', '-x', '-j', 'Export', rw], capture_output=True, text=True).stdout
assert '"ks_lowered"' in wo and '"ks_lowered"' in wr, 'census: not K1'
P['templateLeg']['evidence'] = f"byform-link's own template over this kernel (KERNEL_KEYSTREAM=1, no cut step; land-cp18.sh): kernel.wasm sha {sha(kw)[:16]}"
P['census']['evidence'] = "wasm-objdump -x -j Export kernel.wasm and runtime.wasm: ks_lowered present in both (CP18, cp18-provenance.py)"
P['runtimeLeg']['evidence'] = f"runtime.wasm rebuilt K1 by scripts/kernel-module-build runtime (CP18, land-cp18.sh; twice, byte-identical): {sha(rw)[:16]}, one byte from CP17's 7173432cf1c34fae (fde23ec814: runtime_is_slab_form compares the memory end unsigned)"
P['kernel']['builtFrom']['sources'] += " — unchanged at CP18: CP18 lands without F2 (reverted, 8a49849654), so no kernel-rebuild input differs from CP17's (28dc8f141f) and kernel.wasm is CP17's bytes"
P['kernel']['verified'] = f"CP18 SPEED-GATE {gate} (land under the landing and heavy locks; heavy lock held {held}); unresolved callees CLEAN. " + P['kernel']['verified']
P['pair'] = {
 "builder": {"file": "src/vs/kernel/wasm/valuescript.wasm", "sha256": sha(os.path.join(K, 'valuescript.wasm'))[:16]},
 "core": {"file": "src/vs/kernel/wasm/valuescript-core.wasm", "sha256": sha(os.path.join(K, 'valuescript-core.wasm'))[:16]},
 "installedBy": f"CP18 (land-cp18.sh, {D}/link/land)",
 "note": f"wave 3's landing WITHOUT F2 over kernel ad3b0e7f423d5238 (unchanged) and runtime {sha(rw)[:16]}, source 204d9ec934 (the universe, vs.interop and the F2-revert files minted by the CP17 builder 9556c54e; records.py check stale 0 · doubled 0); unresolved callees CLEAN; land SPEED-GATE: {gate}. Replaces builder 9556c54e4560cc06 / core b2d4555bddc101ec (CP17)."}
json.dump(P, open(os.path.join(K, 'kernel-provenance.json'), 'w'), indent=1)
print('PROVENANCE kernel', sha(kw)[:16], 'runtime', sha(rw)[:16], 'builder', P['pair']['builder']['sha256'], 'core', P['pair']['core']['sha256'])
