#!/usr/bin/env python3
"""U2.1's done bar (u2/U2.1-CHANGES.md §3), graded from the measured outputs in u2/u2.1/runs/ — every number below is read
from a ROW / RUN / static line there, never typed. Usage: donebar21.py <runs-dir>. Prints a Markdown table: row, bar,
measured, before (U2.0-RESULT §3 on 3261508d85821993, from U2.1-CHANGES §3's own figures), verdict."""
import os, re, sys

R = sys.argv[1]
def rows(fname):
    out = {}
    p = os.path.join(R, fname)
    if not os.path.exists(p): return out
    for line in open(p, errors='replace'):
        m = re.match(r'ROW (\S+) n=(\d+) .*?ms=(\d+) alloc=(\d+) freed=(\d+) kept=(-?\d+)', line)
        if m:
            name, n, ms, al, fr, kp = m.group(1), int(m.group(2)), int(m.group(3)), int(m.group(4)), int(m.group(5)), int(m.group(6))
            out[(name, n)] = {'ns': ms * 1e6 / n, 'alloc': al / n, 'kept': kp / n, 'ms': ms}
    return out
x1, x2, x3 = rows('xf_bench.out'), rows('xf_bench2.out'), rows('xf_bench3.out')
def g(t, name, n): return t.get((name, n))
M = 1000000; K = 100000
lines = []
def row(label, bar, measured, before, ok):
    lines.append('| %s | %s | %s | %s | %s |' % (label, bar, measured, before, 'MET' if ok else ('**MISSED**' if ok is False else 'n/a')))
def fmt(v): return '{:,.0f}'.format(v)

t, u = g(x1, 'transduce', M), g(x2, 'transduce-user-xf', M)
if t and u: row('`transduce-user-xf` ≤ 2 × `transduce` (ns/elem, 1M)', '≤ 2.0×', '%s / %s = %.2f×' % (fmt(u['ns']), fmt(t['ns']), u['ns'] / t['ns']), '66,576 / 4,469 = 14.9×', u['ns'] <= 2 * t['ns'])
f = g(x2, 'transduce-fn', M)
if t and f: row('`transduce-fn` ≤ 1.2 × `transduce`', '≤ 1.2×', '%s / %s = %.2f×' % (fmt(f['ns']), fmt(t['ns']), f['ns'] / t['ns']), '7,520 / 4,469 = 1.68×', f['ns'] <= 1.2 * t['ns'])
c, mc = g(x3, 'cat-xf', K), g(x3, 'mapcat-xf', K)
if c and mc: row('`cat-xf` ≤ 1.5 × `mapcat-xf` (100k)', '≤ 1.5×', '%s / %s = %.2f×' % (fmt(c['ns']), fmt(mc['ns']), c['ns'] / mc['ns']), '137,400 at 100k', c['ns'] <= 1.5 * mc['ns'])
rr, vp = g(x2, 'reduce-range', M), g(x3, 'vec-reduce-plain', M)
if rr and vp: row('`reduce-range` ≤ 1.5 × `vec-reduce-plain` (1M)', '≤ 1.5×', '%s / %s = %.2f×' % (fmt(rr['ns']), fmt(vp['ns']), rr['ns'] / vp['ns']), '3,928 / 1,304 = 3.0×', rr['ns'] <= 1.5 * vp['ns'])
for nm, before in (('map-reduce-kv', '13,082'), ('map-reduce-entries', '10,773')):
    r = g(x3, nm, M) or g(x3, nm, K)
    if r: row('`%s` < 1,024 B allocated an entry' % nm, '< 1,024 B', '%s B' % fmt(r['alloc']), before + ' B', r['alloc'] < 1024)
it = g(x1, 'iterate-take-xf', M)
if it: row('`iterate-take-xf` < 1,024 B allocated, < 100 B kept an element (1M)', '< 1,024 / < 100', '%s / %s B' % (fmt(it['alloc']), fmt(it['kept'])), '2,015 / 416 B', it['alloc'] < 1024 and it['kept'] < 100)
il = g(x1, 'iterate-take-lazy', K)
if il: row('`iterate-take-lazy` at 100k: kept < 600 B, allocated < 6,000 B an element', '< 600 / < 6,000', '%s / %s B' % (fmt(il['kept']), fmt(il['alloc'])), '792 / 3,224 B', il['kept'] < 600 and il['alloc'] < 6000)
done = None
p = os.path.join(R, 'xf_bench.out')
if os.path.exists(p): done = any(l.strip() == 'DONE' for l in open(p, errors='replace'))
err = open(os.path.join(R, 'xf_bench.err')).read().strip() if os.path.exists(os.path.join(R, 'xf_bench.err')) else '?'
row('`xf_bench.vs`\'s 1,000,000 pass prints `DONE`', 'DONE', ('DONE' if done else 'no DONE') + ' (' + err.splitlines()[-1][:40] + ')' if err else '', 'rc 134 at `iterate-take-lazy`', bool(done))
if t: row('K7: `transduce` kept < 4 B an element (1M)', '< 4 B', '%s B' % ('{:,.1f}'.format(t['kept'])), '106 B', t['kept'] < 4)
lf = g(x2, 'loop-fnval', M)
if lf: row('`xf_bench2` `loop-fnval` (an element; a call every second element)', '—', '%s B, %s ns an element' % ('{:,.1f}'.format(lf['alloc']), fmt(lf['ns'])), '48 B, 763-776 ns', None)
# K8's reproducer (u2/k8/fnval_lap.vs): per-call rows at the largest n it ran
fl = {}
p = os.path.join(R, 'fnval_lap.out')
if os.path.exists(p):
    for line in open(p, errors='replace'):
        m = re.match(r'ROW (.+?) n=(\d+) ns_per_call=(\d+) allocB_per_call=([\d.]+)', line)
        if m:
            k, n = m.group(1), int(m.group(2))
            if k not in fl or n >= fl[k][0]: fl[k] = (n, int(m.group(3)), float(m.group(4)))
lk = [k for k in fl if k.startswith('loop-fnval(')]
if lk:
    n, ns, b = fl[lk[0]]
    row('K8: `loop-fnval` ≤ 32 B a call (fnval_lap, n=%s)' % fmt(n), '≤ 32 B', '%.1f B, %s ns a call' % (b, fmt(ns)), '95.7 B a call (k8.md §0)', b <= 32)
if 'local-multi-arity-fn/small' in fl and 'defn-as-value/small' in fl:
    n, lns, lb = fl['local-multi-arity-fn/small']; _, dns, db = fl['defn-as-value/small']
    row('K8: local multi-arity fn ≤ 2 × the defn-as-value row (fnval_lap, n=%s)' % fmt(n), '≤ 2.0×', '%s / %s ns = %.1f× · %.1f / %.1f B' % (fmt(lns), fmt(dns), lns / max(dns, 1), lb, db), '7,141 ns, 3,552 B a call', lns <= 2 * dns)
print('| row | bar | measured | before (U2.0, 3261508d) | verdict |')
print('|---|---|---|---|---|')
print('\n'.join(lines))
