#!/usr/bin/env python3
"""table.py <log> [<log>...] — the CM| rows of cm.sh logs as one table: per row the minimum ns/op over the plain runs,
the minimum over the `-C inlining=y` runs, bytes allocated and kept per op (identical across runs or flagged), the
per-class block counts of the first run, and the result. Output: tab-separated, or --md for a Markdown table."""
import sys, re, collections
md = '--md' in sys.argv
logs = [a for a in sys.argv[1:] if not a.startswith('--')]
rows = collections.OrderedDict()
for lg in logs:
    mode = None; prog = None
    for line in open(lg, errors='replace'):
        line = line.rstrip('\n')
        m = re.match(r'== cm\.sh (\S+)', line)
        if m: prog = m.group(1); continue
        m = re.match(r'-- run (plain|inl) (\d+)', line)
        if m: mode = m.group(1); continue
        if not line.startswith('CM|'): continue
        f = line.split('|')
        what, n, ns10, a10, k10, res = f[1], int(f[2]), int(f[3]), int(f[4]), int(f[5]), f[6]
        cls = f[7].strip() if len(f) > 7 else ''
        key = (prog, what)
        r = rows.setdefault(key, {'plain': [], 'inl': [], 'alloc': set(), 'kept': set(), 'res': set(), 'cls': cls, 'n': n})
        r[mode or 'plain'].append(ns10 / 10.0)
        r['alloc'].add(a10 / 10.0); r['kept'].add(k10 / 10.0); r['res'].add(res)
def fmt(x):
    return ('%.1f' % x) if x < 100 else ('%d' % round(x))
def one(s):
    s = sorted(s)
    return fmt(s[0]) if len(s) == 1 else '/'.join(fmt(x) for x in s)
out = []
for (prog, what), r in rows.items():
    p = min(r['plain']) if r['plain'] else float('nan')
    i = min(r['inl']) if r['inl'] else float('nan')
    out.append([prog, what, fmt(p), (fmt(i) if r['inl'] else '-'), one(r['alloc']), one(r['kept']), r['cls'], '/'.join(sorted(r['res'])),
                '%d' % len(r['plain']), ('%.0f%%' % (100.0 * (max(r['plain']) - p) / p) if p > 0 and r['plain'] else '-')])
hdr = ['probe', 'operation', 'ns/op (min plain)', 'ns/op (min, -C inlining=y)', 'B allocated/op', 'B kept/op', 'blocks alloc/freed by class (first run)', 'result', 'plain runs', 'plain spread']
if md:
    print('| ' + ' | '.join(hdr) + ' |'); print('|' + '---|' * len(hdr))
    for o in out: print('| ' + ' | '.join(o) + ' |')
else:
    print('\t'.join(hdr))
    for o in out: print('\t'.join(o))
