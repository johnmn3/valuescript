#!/usr/bin/env python3
"""snapgen.py <in.threads.wasm> <in.names> <out.threads.wasm> — BOOT-SNAPSHOT PROBE (race-nk Step 2; a measuring aid).

Splits the program's `_start` at its `call <vs.core/prog--vs--run-begin--0>` statement into two exports over the same
prologue and handler: `vs_boot` (the leaf relocations and the core forms, then vs_snap_save: every mutable global stored
into the save area, the gap between the last active data segment and the TCB) and `vs_run` (run-begin, the program's
own forms, at-exit). `vs_restore` loads every mutable global back. `_start` is unchanged. The sidecar is copied: the
memory layout does not move. Tooling (Python), not product code."""
import json, re, subprocess, sys, shutil, os
src, names, out = sys.argv[1:4]
W = os.path.expanduser('~/.local/opt/wabt-1.0.39/bin')
F = ['--enable-threads', '--enable-exceptions']
wat = subprocess.run([f'{W}/wasm2wat', *F, src], check=True, capture_output=True, text=True).stdout
side = json.load(open(src + '.tcb.json'))
nm = {}
for l in open(names):
    a = l.rstrip('\n').split('\t')
    if len(a) == 2 and a[0].isdigit(): nm.setdefault(a[1], int(a[0]))
rb = nm.get('vs.core/prog--vs--run-begin--0')
if rb is None: sys.exit('snapgen: no run-begin in names')
L = wat.split('\n')
m = re.search(r'\(export "_start" \(func (\d+)\)\)', wat); si = int(m.group(1))
s = next(i for i, l in enumerate(L) if l.startswith(f'  (func (;{si};) '))
e = next(i for i in range(s + 1, len(L)) if L[i].startswith('  (func ') or L[i].startswith('  (table') or L[i].startswith('  (memory') or L[i].startswith('  (global') or L[i].startswith('  (export'))
body = L[s:e]
assert body[1].strip().startswith('(local'), body[1]
splits = [i for i, l in enumerate(body) if l == f'        call {rb}']
if len(splits) != 1: sys.exit(f'snapgen: run-begin call found {len(splits)}x at the try body level')
sp = splits[0]
cat = next(i for i, l in enumerate(body) if l.strip().startswith('(catch '))
tend = next(i for i in range(sp, len(body)) if body[i] == '      end')
g = [(int(m.group(1)), m.group(2)) for m in re.finditer(r'^  \(global \(;(\d+);\) \(mut (i32|i64)\)', wat, re.M)]
if re.search(r'^  \(global \(;\d+;\) \(mut (?!i32|i64)', wat, re.M): sys.exit('snapgen: a mutable global of another type')
need = sum(4 if t == 'i32' else 8 for _, t in g)
base = (side['max_data_end'] + 7) & ~7
if base + need > side['tcb_base']: sys.exit(f'snapgen: {need} B of globals do not fit the {side["tcb_base"] - base} B gap')
sv, ld, a = [], [], base
for gi, t in g:
    sv.append(f'    (i32.store (i32.const {a}) (global.get {gi}))' if t == 'i32' else f'    (i64.store (i32.const {a}) (global.get {gi}))')
    ld.append(f'    (global.set {gi} (i32.load (i32.const {a})))' if t == 'i32' else f'    (global.set {gi} (i64.load (i32.const {a})))')
    a += 4 if t == 'i32' else 8
loc = body[1]
fn = ['  (func $vs_snap_save', *sv, '  )', '  (func $vs_snap_load', *ld, '  )',
      '  (func $vs_restore (export "vs_restore") (call $vs_snap_load))',
      '  (func $vs_boot (export "vs_boot")', loc, *body[2:sp], '        call $vs_snap_save', '        return', *body[tend:]],
fn = fn[0] + ['  (func $vs_run (export "vs_run")', loc, *body[2:cat + 1], *body[sp:]]
last = max(i for i, l in enumerate(L) if l.strip())
assert L[last].rstrip().endswith(')'), L[last][-40:]
L2 = L[:last] + [L[last].rstrip()[:-1]] + fn + [')']
tw = out + '.snapgen.wat'
open(tw, 'w').write('\n'.join(L2))
subprocess.run([f'{W}/wat2wasm', *F, tw, '-o', out], check=True)
os.remove(tw); shutil.copy(src + '.tcb.json', out + '.tcb.json')
print(f'snapgen: {out}: _start {si} split at run-begin ({rb}); {len(g)} mutable globals, {need} B at {base}; '
      f'boot {sp - 2} lines, run {len(body) - sp} lines')
