#!/usr/bin/env python3
"""formcheck.py <old.vs> <new.vs> — top-level forms of each (strings, chars, comments skipped; a close with no open or
an unclosed form is an error), and which top-level defs were added, removed or changed between them."""
import re, sys
def forms(t, name):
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
            if depth < 0: sys.exit(f'{name}: close with no open at line {t.count(chr(10), 0, i) + 1}')
            if depth == 0: res.append(t[start:i + 1])
        i += 1
    if depth: sys.exit(f'{name}: {depth} unclosed at end (form from line {t.count(chr(10), 0, start) + 1})')
    return res
def key(f):
    m = re.match(r'\((defn-?|def|declare|defmacro)\s+(\S+)', f)
    return (m.group(1) + ' ' + m.group(2)) if m else f[:60]
a = forms(open(sys.argv[1], encoding='utf-8').read(), 'old'); b = forms(open(sys.argv[2], encoding='utf-8').read(), 'new')
da = {}; db = {}
for f in a: da.setdefault(key(f), []).append(f)
for f in b: db.setdefault(key(f), []).append(f)
print('forms old', len(a), 'new', len(b))
print('added  :', sorted(k for k in db if k not in da))
print('removed:', sorted(k for k in da if k not in db))
print('changed:', sorted(k for k in db if k in da and db[k] != da[k]))
