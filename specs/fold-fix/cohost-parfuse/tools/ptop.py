#!/usr/bin/env python3
"""ptop.py <samples> [N] [names-file] [root-substr] — psamp's samples resolved through the child's perf map
(/tmp/perf-<pid>.map, or <samples>.map when kept): the functions by SELF samples and by INCLUSIVE samples.
names-file: the linked program's .names, to turn `function[N]` into the program's own names when the module carries
no name section. root-substr: only the samples whose stack holds a function so named."""
import sys, bisect, collections, os, re
f = sys.argv[1]; N = int(sys.argv[2]) if len(sys.argv) > 2 else 40
names_file = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] != '-' else None
root = sys.argv[4] if len(sys.argv) > 4 else None
lines = open(f).read().split('\n')
pid = int(lines[0].split()[1])
mp = f + '.map' if os.path.exists(f + '.map') else f'/tmp/perf-{pid}.map'
ents = []
for l in open(mp, errors='replace'):
    p = l.rstrip('\n').split(' ', 2)
    if len(p) == 3:
        try: ents.append((int(p[0], 16), int(p[1], 16), p[2]))
        except ValueError: pass
ents.sort(); starts = [e[0] for e in ents]
names = {}
if names_file:
    for l in open(names_file, errors='replace'):
        p = l.split()
        if len(p) >= 2 and p[0].isdigit(): names[int(p[0])] = p[1]
def sym(a):
    i = bisect.bisect_right(starts, a) - 1
    if i >= 0 and a < ents[i][0] + ents[i][1]:
        s = ents[i][2]
        m = re.search(r'function\[(\d+)\]', s)
        if m and int(m.group(1)) in names: return names[int(m.group(1))]
        return s
    return 'HOST'
selfc = collections.Counter(); incl = collections.Counter(); tot = 0; allc = 0
for l in lines[1:]:
    if not l.startswith('S '): continue
    allc += 1
    st = [sym(int(x, 16)) for x in l.split()[1:]]
    if all(s == 'HOST' for s in st): continue
    if root and not any(root in s for s in st): continue
    tot += 1
    selfc[st[0]] += 1
    for s in set(st): incl[s] += 1
print(f"samples {allc}, in compiled wasm {tot}" + (f" under '{root}'" if root else '') + f" · {lines[-2] if lines[-1]=='' else lines[-1]}")
print("  SELF")
for k, v in selfc.most_common(N): print(f"   {v:7d} {100*v/max(tot,1):5.1f}%  {k[:120]}")
print("  INCLUSIVE")
for k, v in incl.most_common(N): print(f"   {v:7d} {100*v/max(tot,1):5.1f}%  {k[:120]}")
