#!/usr/bin/env python3
"""Shim modules so wasm-merge imports each host/image name once: for every import module M (env, r, h, u, k, l) of the
prepared records, a module named M that imports the same field from M+'_h' and re-exports it. After merge+opt, the
`_h` suffix is dropped again (rename.py). usage: mkshim.py <outdir>"""
import sys, re, glob, subprocess, collections
out = sys.argv[1]; seen = collections.OrderedDict()
for p in sorted(glob.glob(out + '/wat/r*.wat')):
    w = open(p).read()
    types = dict(re.findall(r'\(type \$(\w+) (\(func[^\n]*\))\)', w))
    for m in re.finditer(r'\(import "(env|r|h|u|k|l)" "((?:[^"\\]|\\.)*)" \((func|global|memory) \$\S+ ?([^\n]*)\)\)\n', w):
        mod, fld, kind, rest = m.groups()
        if kind == 'func':
            t = re.match(r'\(type \$(\w+)\)', rest); rest = types[t.group(1)][len('(func'):-1].strip() if t else rest.rstrip(')')
        seen.setdefault((mod, fld), (kind, rest.strip()))
args = []
for mod in ("env", "r", "h", "u", "k", "l", "c"):
    items = [(f, v) for (m, f), v in seen.items() if m == mod]
    if not items: continue
    s = ['(module']
    for i, (f, (kind, rest)) in enumerate(items):
        if kind == 'memory': s.append(f'  (import "{mod}_h" "{f}" (memory $x{i} {rest}))'); s.append(f'  (export "{f}" (memory $x{i}))')
        elif kind == 'global': s.append(f'  (import "{mod}_h" "{f}" (global $x{i} {rest}))'); s.append(f'  (export "{f}" (global $x{i}))')
        else: s.append(f'  (import "{mod}_h" "{f}" (func $x{i} {rest}))'); s.append(f'  (export "{f}" (func $x{i}))')
    s.append(')'); open(f'{out}/shim-{mod}.wat', 'w').write('\n'.join(s))
    subprocess.run(['wat2wasm', '--enable-all', f'{out}/shim-{mod}.wat', '-o', f'{out}/shim-{mod}.wasm'], check=True)
    args += [f'{out}/shim-{mod}.wasm', mod]; print(f'SHIM {mod}: {len(items)} names')
open(out + '/shim.args', 'w').write('\n'.join(args))
