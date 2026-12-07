#!/usr/bin/env python3
"""name -> (function index, i32 param count) for the image's defined-function rows (symtab kinds 1 and 3) whose type is
all-i32 params -> one i32 result. usage: imgfns.py <symtab> <image.wasm> <out.json>"""
import sys, struct, re, subprocess, json
st, img, out = sys.argv[1:4]
s = open(st, 'rb').read(); o = 52 if s[:8] == b'VSYMSEAL' else 0; s = s[o:]
n, roff = struct.unpack_from('<II', s, 16); poff = struct.unpack_from('<I', s, 32)[0]
rows = {}
for i in range(n):
    r = roff + 24 * i; a = struct.unpack_from('<I', s, r)[0]; l = struct.unpack_from('<H', s, r + 4)[0]
    fi = struct.unpack_from('<i', s, r + 8)[0]
    if s[r + 6] in (1, 3) and fi >= 0: rows.setdefault(s[poff + a:poff + a + l].decode('latin1'), fi)
d = ''.join(subprocess.run(['wasm-objdump', '-x', '-j', j, img], capture_output=True, text=True).stdout for j in ('Type', 'Function'))
types = {}
for m in re.finditer(r'- type\[(\d+)\] \((.*?)\) -> (\S+)', d): types[int(m.group(1))] = (m.group(2), m.group(3))
sig = {}
for m in re.finditer(r'- func\[(\d+)\] sig=(\d+)', d): sig[int(m.group(1))] = int(m.group(2))
res = {}
for nm, fi in rows.items():
    t = types.get(sig.get(fi, -1))
    if not t or t[1] != 'i32': continue
    ps = [p.strip() for p in t[0].split(',') if p.strip()]
    if all(p == 'i32' for p in ps): res[nm] = [fi, len(ps)]
json.dump(res, open(out, 'w')); print('IMGFNS rows', len(rows), 'all-i32', len(res))
