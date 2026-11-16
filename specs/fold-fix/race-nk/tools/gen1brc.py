#!/usr/bin/env python3
"""Seeded 1BRC generator: generate.js's distribution (stations.js, Box-Muller sd 10, clamp, toFixed(1)) with a fixed seed."""
import math, random, re, sys
src, rows, out, seed = sys.argv[1], int(sys.argv[2]), sys.argv[3], int(sys.argv[4])
st = [(m.group(1).replace("\\'", "'"), float(m.group(2))) for m in re.finditer(r"\{name:'((?:[^'\\]|\\.)*)',meanTemp:(-?[0-9.]+)\}", open(src, encoding='utf-8').read())]
assert len(st) == 407, len(st)
r = random.Random(seed); n = len(st)
with open(out, 'w', encoding='utf-8', newline='\n') as f:
    buf = []
    for i in range(rows):
        name, mean = st[int(r.random() * n)]
        u1 = r.random() or 1e-300; u2 = r.random()
        t = mean + 10 * math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2)
        t = max(-99.9, min(99.9, t)); v = round(t * 10)
        buf.append(f"{name};{'-' if v < 0 else ''}{abs(v)//10}.{abs(v)%10}\n")
        if len(buf) >= 100000: f.write(''.join(buf)); buf = []
    f.write(''.join(buf))
