#!/usr/bin/env python3
"""eve-roots-digest.py <eve-tree> — ONE digest of exactly what ValueScript reads of an eve tree: hosts.edn, and every
file under src/ and under each root of hosts.edn's :vs row. The digest is the sha256 of the sorted lines
`<sha256 of the file>  <path relative to the tree>\\n`. A file copy of the tree and a git checkout of the same commit
answer the same digest; any edit under a root VS reads moves it. Prints the digest, the file count and the roots.
Read-only. (Proposed as the check of a vendoring manifest; lane M eve-pin.)"""
import hashlib, os, re, sys
E = os.path.abspath(sys.argv[1])
txt = open(os.path.join(E, 'hosts.edn')).read()
row = re.findall(r'"([^"]+)"', re.search(r'^\s*:vs\s+\[(.*?)\]', txt, re.S | re.M).group(1))
lines = []
def add(p):
    lines.append(hashlib.sha256(open(p, 'rb').read()).hexdigest() + '  ' + os.path.relpath(p, E) + '\n')
add(os.path.join(E, 'hosts.edn'))
for root in ['src'] + row:
    for d, dirs, fs in os.walk(os.path.join(E, root)):
        dirs.sort()
        for f in sorted(fs): add(os.path.join(d, f))
lines = sorted(set(lines))
print('roots-digest sha256:' + hashlib.sha256(''.join(lines).encode()).hexdigest())
print('files', len(lines))
print('vs-row', ' '.join(row))
if len(sys.argv) > 2: open(sys.argv[2], 'w').write(''.join(lines))
