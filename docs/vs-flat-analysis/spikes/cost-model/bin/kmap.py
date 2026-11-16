#!/usr/bin/env python3
"""kmap.py <kernel.dis> <linked.dis> <out.tsv> — name a linked program's unnamed kernel functions.

A linked program keeps the kernel's function bodies verbatim but renumbers them (only what the program reaches is kept),
and its names file starts past them. This matches each unnamed linked function to a kernel.wasm function by its body
(mnemonics and operands, the operands of call / global.get / global.set dropped: those indices are relocated), and names
the kernel function by its export when it has one, else by its place in its source file between exported neighbours
(kernel.wasm's functions are in source order: tally.vs's tally_scope_open is func 1578 and tally_scope_keep 1592, and
thirteen (wasm/defn …) forms sit between them). Output: <linked index>\t<kernel index>\t<name>.
"""
import sys, re, hashlib, collections, glob, os
kdis, ldis, out = sys.argv[1], sys.argv[2], sys.argv[3]
KSRC = '/home/user/valuescript/src/vs/kernel/wasm'
def funcs(path):
    fs = collections.OrderedDict(); cur = None
    for line in open(path, errors='replace'):
        m = re.match(r'^[0-9a-f]+ func\[(\d+)\](?: <(.*)>)?:', line)
        if m:
            cur = int(m.group(1)); fs[cur] = [m.group(2), []]; continue
        if cur is None or '|' not in line: continue
        ins = line.split('|', 1)[1].strip()
        if ins.startswith('local['): fs[cur][1].append(ins); continue
        tok = ins.split()
        if not tok: continue
        if tok[0] in ('call', 'global.get', 'global.set', 'return_call'): ins = tok[0]
        elif tok[0] == 'call_indirect': ins = tok[0]
        fs[cur][1].append(ins)
    return fs
def sig(body): return hashlib.sha1('\n'.join(body).encode()).hexdigest()
K = funcs(kdis); L = funcs(ldis)
ksig = collections.defaultdict(list)
for i, (nm, body) in K.items(): ksig[sig(body)].append(i)
# kernel names: exports, then source-order interpolation inside each source file
kname = {i: nm for i, (nm, _) in K.items() if nm}
byname = {nm: i for i, nm in kname.items()}
for src in sorted(glob.glob(KSRC + '/*.vs')):
    defs = re.findall(r'\(wasm/defn-?\s+([A-Za-z0-9_\-!?*<>=+.$]+)', open(src, errors='replace').read())
    anchors = [(k, byname[d]) for k, d in enumerate(defs) if d in byname]
    if len(anchors) < 2: continue
    # only between two consecutive exported anchors whose index distance is their distance in the file
    for (p0, i0), (p1, i1) in zip(anchors, anchors[1:]):
        if i1 - i0 != p1 - p0 or p1 - p0 > 60: continue
        for k in range(p0 + 1, p1):
            idx = i0 + (k - p0)
            if idx not in kname: kname[idx] = defs[k] + '  (' + os.path.basename(src) + ', by source order)'
rows = []; hit = 0; amb = 0; total = 0
for li, (nm, body) in L.items():
    if nm: continue
    total += 1
    c = ksig.get(sig(body), [])
    if len(c) == 1: hit += 1; rows.append((li, c[0], kname.get(c[0], '?')))
    elif len(c) > 1: amb += 1; rows.append((li, -1, 'one of: ' + ', '.join(kname.get(x, 'k%d' % x) for x in c[:4])))
with open(out, 'w') as f:
    for r in rows: f.write('%d\t%d\t%s\n' % r)
print('kmap: %d unnamed linked functions, %d matched one kernel body, %d ambiguous, %d unmatched' % (total, hit, amb, total - hit - amb))
