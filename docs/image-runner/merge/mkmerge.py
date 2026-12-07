#!/usr/bin/env python3
"""Static whole-program merge of core's fn records (scratch, John 1:14 PM ET). Each record calls another by name:
`global.get $l.<callee>` + `call $u.d<N>` (the var-routed DIRECT/redef-N member). When <callee> is a record of the set whose
$entry takes exactly N i32 params, the pair becomes a direct `call` of that record's entry (imported from module r<j>,
resolved by wasm-merge). Everything else (image legs, leaves, var-routed calls to non-records) stays an import.
usage: mkmerge.py <manifest> <tree> <outdir>"""
import sys, os, re, subprocess, time, json
man, tree, out = sys.argv[1:4]; os.makedirs(out + '/wat', exist_ok=True)
recs = [l.split() for l in open(man) if l.strip() and not l.startswith('#')]
recs = [r for r in recs if r[1] == 'fn']
def fixglobals(w, wn):
    """wasm2wat's generated global names collide for leaves that are not printable; take each global.get's index from the
    numeric text (the same lines) and name the leaf imports $g<i> after their index."""
    a, b = w.split('\n'), wn.split('\n'); assert len(a) == len(b)
    gi = 0; out = []
    for x, y in zip(a, b):
        if x.lstrip().startswith('(import "l"'):
            x = re.sub(r'\(global \$\S+ i32\)', f'(global $g{gi} i32)', x); gi += 1
        elif x.lstrip().startswith(('global.get', 'global.set')):
            ind = x[:len(x) - len(x.lstrip())]; op, n = y.split()[:2]; x = f'{ind}{op} $g{n}'
        out.append(x)
    return '\n'.join(out)
t0 = time.perf_counter()
wat = {}; arity = {}; name_of = {}
for j, r in enumerate(recs):
    w = subprocess.run(['wasm2wat', '--enable-all', '--generate-names', f'{tree}/{r[0]}'], capture_output=True, text=True, check=True).stdout
    wn = subprocess.run(['wasm2wat', '--enable-all', f'{tree}/{r[0]}'], capture_output=True, text=True, check=True).stdout
    w = fixglobals(w, wn)
    m = re.search(r'\(func \$\$entry \(type \$(\w+)\)', w)
    if not m: continue
    tm = re.search(r'\(type \$%s \(func((?: \(param[^)]*\))*)(?: \(result[^)]*\))?\)\)' % m.group(1), w)
    ps = re.findall(r'\bi32\b|\bi64\b|\bf64\b|\bf32\b', tm.group(1)) if tm else None
    if ps is None or any(p != 'i32' for p in ps): continue
    wat[j] = w; arity[r[2]] = (j, len(ps)); name_of[j] = r[2]
t1 = time.perf_counter()
IMG = json.load(open(os.environ['IMGFNS'])) if os.environ.get('IMGFNS') else {}
isites = 0
pat = re.compile(r'^(\s*)global\.get \$(g\d+)\n\s*call \$u\.d(\d)\n', re.M)
sites = 0; kept = 0; files = []
for j, w in wat.items():
    lm = {}
    for mm in re.finditer(r'\(import "l" "((?:[^"\\]|\\.)*)" \(global \$(g\d+) i32\)\)', w): lm[mm.group(2)] = mm.group(1)
    need = {}; ineed = {}
    def sub(mo):
        global sites, kept
        g, n = mo.group(2), int(mo.group(3)); nm = lm.get(g)
        if nm in arity and arity[nm][1] == n:
            sites += 1; k = arity[nm][0]; need[k] = n; return f'{mo.group(1)}call $R{k}\n'
        if nm in IMG and IMG[nm][1] == n:   # a call into the image's own linked member: the import c.f<i> (the loader's img_export)
            global isites; isites += 1; ineed[IMG[nm][0]] = n; return f'{mo.group(1)}call $I{IMG[nm][0]}\n'
        kept += 1; return mo.group(0)
    w2 = pat.sub(sub, w)
    imps = ''.join(f'  (import "r{k}" "e{k}" (func $R{k} (param {" ".join(["i32"]*n)}) (result i32)))\n' if n else f'  (import "r{k}" "e{k}" (func $R{k} (result i32)))\n' for k, n in need.items())
    imps += ''.join(f'  (import "c" "f{k}" (func $I{k} (param {" ".join(["i32"]*n)}) (result i32)))\n' if n else f'  (import "c" "f{k}" (func $I{k} (result i32)))\n' for k, n in ineed.items())
    # imports go before the first non-import field: after the env.memory import line
    w2 = w2.replace('  (import "env" "memory"', imps + '  (import "env" "memory"', 1)
    w2 = w2.replace('(export "$entry" (func $$entry))', f'(export "e{j}" (func $$entry))')
    p = f'{out}/wat/r{j}.wat'; open(p, 'w').write(w2)
    subprocess.run(['wat2wasm', '--enable-all', p, '-o', f'{out}/wat/r{j}.wasm'], check=True); files += [f'{out}/wat/r{j}.wasm', f'r{j}']
t2 = time.perf_counter()
json.dump({str(j): name_of[j] for j in wat}, open(out + '/names.json', 'w'))
print(f'MERGE-PREP records {len(recs)} single-entry-i32 {len(wat)} · direct call sites {sites} · image-direct {isites} · var-routed kept {kept} · wasm2wat {t1-t0:.1f} s · rewrite+wat2wasm {t2-t1:.1f} s', flush=True)
open(out + '/merge.args', 'w').write('\n'.join(files))
