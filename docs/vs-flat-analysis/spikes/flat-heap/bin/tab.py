#!/usr/bin/env python3
"""tab.py <log> — one line a row of a flat-heap probe log: the row's name, n, then per run (plain 1, plain 2, inliner):
ns per op, bytes allocated per op, bytes kept per op, blocks allocated per op, the answer. Markdown on stdout."""
import sys, re, collections
rows = collections.OrderedDict(); run = None; order = []
for line in open(sys.argv[1], errors='replace'):
    line = line.rstrip('\n')
    m = re.match(r'-- run (plain|inl) (\d+)', line)
    if m:
        run = ('p' if m.group(1) == 'plain' else 'i') + m.group(2); continue
    if not line.startswith('FH|') or '|ns/op x10=' not in line: continue
    f = line.split('|')
    name = f[1]; d = {}
    for x in f[2:]:
        if '=' in x:
            k, v = x.split('=', 1); d[k.strip()] = v.strip()
    rows.setdefault(name, {})[run] = d
print('| row | n | ns/op: plain 1 · plain 2 · inliner | B alloc/op | B kept/op | blocks/op | answer |')
print('|---|---:|---:|---:|---:|---:|---|')
def t(d, k):
    return float(d[k]) / (100.0 if 'x100' in k else 10.0)
for name, r in rows.items():
    runs = [r.get(k) for k in ('p1', 'p2', 'i1')]
    ns = ' · '.join(('%s' % format(t(d, 'ns/op x10'), ',.1f')) if d else '—' for d in runs)
    d = runs[0] or runs[1] or runs[2]
    print('| %s | %s | %s | %s | %s | %s | %s |' % (name, format(int(d['n']), ','), ns, format(t(d, 'B alloc/op x10'), ',.1f'),
          format(t(d, 'B kept/op x10'), ',.1f'), format(t(d, 'blocks/op x100'), ',.2f'), d.get('r', '')))
