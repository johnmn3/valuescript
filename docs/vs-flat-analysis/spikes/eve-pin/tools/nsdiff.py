#!/usr/bin/env python3
"""nsdiff.py <public-eve> <pin-eve> — for the namespaces VS reads or compiles from Eve: where each lives in each tree (over the
tree's own :vs roots, in eve-kernel's order: the row, then src), and how its file differs. Read-only."""
import os, re, sys, hashlib, subprocess
A, B = sys.argv[1], sys.argv[2]
def vs_row(tree):
    txt = open(os.path.join(tree, 'hosts.edn')).read()
    m = re.search(r'^\s*:vs\s+\[(.*?)\]', txt, re.S | re.M)
    return re.findall(r'"([^"]+)"', m.group(1))
def find(tree, ns):
    rel = ns.replace('.', '/').replace('-', '_')
    hits = []
    for root in vs_row(tree) + ['src']:
        for ext in ('vs', 'clj', 'cljc', 'cljs'):
            p = os.path.join(tree, root, rel + '.' + ext)
            if os.path.isfile(p):
                hits.append((root, rel + '.' + ext, p))
                break
    return hits
def numstat(a, b):
    r = subprocess.run(['diff', '-U0', a, b], capture_output=True, text=True, errors='replace')
    add = sum(1 for l in r.stdout.splitlines() if l.startswith('+') and not l.startswith('+++'))
    rem = sum(1 for l in r.stdout.splitlines() if l.startswith('-') and not l.startswith('---'))
    return add, rem
def nl(p): return sum(1 for _ in open(p, 'rb'))
names = sys.argv[3:]
print("| namespace | public 4a92129 | pin 67fbb79 | change |")
print("|---|---|---|---|")
for ns in names:
    ha, hb = find(A, ns), find(B, ns)
    fa = f"`{ha[0][0]}/{ha[0][1]}` ({nl(ha[0][2])} lines)" if ha else "absent"
    fb = f"`{hb[0][0]}/{hb[0][1]}` ({nl(hb[0][2])} lines)" if hb else "absent"
    if len(ha) > 1: fa += f" (+{len(ha)-1} shadowed)"
    if len(hb) > 1: fb += f" (+{len(hb)-1} shadowed)"
    if ha and hb:
        if open(ha[0][2],'rb').read() == open(hb[0][2],'rb').read():
            ch = "identical" + ("" if ha[0][0] == hb[0][0] else ", MOVED root")
        else:
            a, d = numstat(ha[0][2], hb[0][2])
            ch = f"changed +{a} / -{d}" + ("" if ha[0][0] == hb[0][0] else ", MOVED root")
    elif hb: ch = "ADDED"
    elif ha: ch = "REMOVED"
    else: ch = "in neither"
    print(f"| `{ns}` | {fa} | {fb} | {ch} |")
