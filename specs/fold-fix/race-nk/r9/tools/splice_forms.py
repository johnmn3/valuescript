#!/usr/bin/env python3
"""splice_forms.py <old.vs> <new.vs> <out.vs> <name>… — <new.vs> with each named top-level def's form replaced by
<old.vs>'s form of that name (or deleted when <old.vs> has none). Prints what it did. (A diagnostic splicer for the R9
records bisect: forms, not lines.)"""
import re, sys
def spans(t):
    res, depth, start, i, n = [], 0, None, 0, len(t)
    while i < n:
        c = t[i]
        if c == '"':
            i += 1
            while t[i] != '"': i += 2 if t[i] == '\\' else 1
        elif c == '\\': i += 2; continue
        elif c == ';':
            while i < n and t[i] != '\n': i += 1
            continue
        elif c in '([{':
            if depth == 0: start = i
            depth += 1
        elif c in ')]}':
            depth -= 1
            if depth == 0: res.append((start, i + 1))
        i += 1
    return res
def name(f):
    m = re.match(r'\((?:defn-?|def|defmacro)\s+(\S+)', f); return m.group(1) if m else None
old = open(sys.argv[1]).read(); new = open(sys.argv[2]).read(); want = set(sys.argv[4:])
om = {}
for a, b in spans(old):
    k = name(old[a:b])
    if k: om[k] = old[a:b]
out = []; last = 0; done = set()
for a, b in spans(new):
    k = name(new[a:b])
    if k in want:
        out.append(new[last:a]); out.append(om.get(k, '')); last = b; done.add(k)
        print(('REPLACED ' if k in om else 'DELETED ') + k)
out.append(new[last:])
open(sys.argv[3], 'w').write(''.join(out))
for k in sorted(want - done): print('NOT FOUND ' + k)
