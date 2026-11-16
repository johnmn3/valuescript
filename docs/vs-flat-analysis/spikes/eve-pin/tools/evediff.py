#!/usr/bin/env python3
"""evediff.py <public-eve> <pin-eve> — what changed in Eve for VS: src/ and every adapter root of the :vs host row.
Prints markdown tables. Read-only."""
import os, re, sys, hashlib, subprocess
A, B = sys.argv[1], sys.argv[2]

def vs_row(tree):
    txt = open(os.path.join(tree, 'hosts.edn')).read()
    m = re.search(r'^\s*:vs\s+\[(.*?)\]', txt, re.S | re.M)
    return re.findall(r'"([^"]+)"', m.group(1))

def files(root):
    out = {}
    if not os.path.isdir(root):
        return out
    for d, _, fs in os.walk(root):
        for f in fs:
            p = os.path.join(d, f)
            rel = os.path.relpath(p, root)
            out[rel] = p
    return out

def sha(p):
    return hashlib.sha256(open(p, 'rb').read()).hexdigest()

def lines(p):
    try:
        return sum(1 for _ in open(p, 'rb'))
    except Exception:
        return 0

def numstat(a, b):
    r = subprocess.run(['diff', '-U0', a, b], capture_output=True, text=True, errors='replace')
    add = sum(1 for l in r.stdout.splitlines() if l.startswith('+') and not l.startswith('+++'))
    rem = sum(1 for l in r.stdout.splitlines() if l.startswith('-') and not l.startswith('---'))
    return add, rem

def compare(rootrel):
    fa, fb = files(os.path.join(A, rootrel)), files(os.path.join(B, rootrel))
    same, changed, added, removed = [], [], [], []
    for rel in sorted(set(fa) | set(fb)):
        if rel in fa and rel in fb:
            if sha(fa[rel]) == sha(fb[rel]):
                same.append(rel)
            else:
                changed.append((rel,) + numstat(fa[rel], fb[rel]))
        elif rel in fb:
            added.append((rel, lines(fb[rel])))
        else:
            removed.append((rel, lines(fa[rel])))
    return same, changed, added, removed

ra, rb = vs_row(A), vs_row(B)
print("## :vs host row")
print()
print("| root | public 4a92129 | pin 67fbb79 |")
print("|---|---|---|")
for r in list(dict.fromkeys(ra + rb)):
    print(f"| `{r}` | {'pos ' + str(ra.index(r)+1) if r in ra else 'absent'} | {'pos ' + str(rb.index(r)+1) if r in rb else 'absent'} |")
print()
roots = ['src'] + list(dict.fromkeys(rb + ra))
print("## per root: files identical / changed / added / removed (public -> pin)")
print()
print("| root | identical | changed | added | removed | lines + | lines - |")
print("|---|---:|---:|---:|---:|---:|---:|")
detail = {}
for r in roots:
    same, changed, added, removed = compare(r)
    plus = sum(c[1] for c in changed) + sum(a[1] for a in added)
    minus = sum(c[2] for c in changed) + sum(x[1] for x in removed)
    detail[r] = (same, changed, added, removed)
    print(f"| `{r}` | {len(same)} | {len(changed)} | {len(added)} | {len(removed)} | {plus} | {minus} |")
print()
for r in roots:
    same, changed, added, removed = detail[r]
    if not (changed or added or removed):
        continue
    print(f"### `{r}`")
    print()
    for rel, a, d in changed:
        print(f"- CHANGED `{rel}` (+{a} / -{d})")
    for rel, n in added:
        print(f"- ADDED `{rel}` ({n} lines)")
    for rel, n in removed:
        print(f"- REMOVED `{rel}` ({n} lines)")
    print()
