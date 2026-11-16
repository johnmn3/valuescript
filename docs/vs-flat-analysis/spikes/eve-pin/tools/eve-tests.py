#!/usr/bin/env python3
"""eve-tests.py <vs-tree> — which VS test files compose a namespace from the EVE tree? A test file's ns-form requires are
followed through VS's own sources (<vs>/src); a required namespace that starts with `eve.` and has no file under <vs>/src
(or the libs beside it) must come from eve's roots. Prints, per test file, the eve namespaces it reaches and through
which VS namespace. Read-only; a static reading (the launcher's lib_chain is the authority at compile time)."""
import os, re, sys
VS = sys.argv[1]
SRC = os.path.join(VS, 'src')
def ns_file(ns):
    rel = ns.replace('.', '/').replace('-', '_')
    for ext in ('vs', 'clj', 'cljc', 'cljs'):
        p = os.path.join(SRC, rel + '.' + ext)
        if os.path.isfile(p): return p
    return None
REQ = re.compile(r'\[([a-zA-Z][a-zA-Z0-9.*+!?<>=_-]*)(?:\s|\])')
def ns_form(text):
    i = text.find('(ns ')
    if i < 0: return ''
    depth = 0; j = i; instr = False; esc = False
    while j < len(text):
        c = text[j]
        if instr:
            if esc: esc = False
            elif c == '\\': esc = True
            elif c == '"': instr = False
        else:
            if c == '"': instr = True
            elif c == ';':
                while j < len(text) and text[j] != '\n': j += 1
            elif c == '(': depth += 1
            elif c == ')':
                depth -= 1
                if depth == 0: break
        j += 1
    return text[i:j+1]
def requires(path):
    try: t = open(path, errors='replace').read()
    except Exception: return []
    f = ns_form(t)
    f = re.sub(r'"(?:[^"\\]|\\.)*"', '""', f, flags=re.S)
    k = f.find('(:require')
    if k < 0: return []
    return [m.group(1) for m in REQ.finditer(f[k:]) if '.' in m.group(1) or m.group(1) in ('eve',)]
memo = {}
def reach(ns, seen):
    """{eve-ns: via} reached from ns"""
    if ns in memo: return memo[ns]
    out = {}
    if ns in seen: return out
    seen = seen | {ns}
    p = ns_file(ns)
    if p is None:
        if ns.startswith('eve.') or ns == 'eve': out[ns] = None
        memo[ns] = out
        return out
    for r in requires(p):
        for k, v in reach(r, seen).items():
            out.setdefault(k, v or ns)
    memo[ns] = out
    return out
rows = []
for d, _, fs in os.walk(os.path.join(VS, 'test')):
    for f in sorted(fs):
        if not f.endswith(('.vs', '.clj', '.cljc')): continue
        p = os.path.join(d, f)
        got = {}
        for r in requires(p):
            for k, v in reach(r, frozenset()).items():
                got.setdefault(k, v or '(direct)')
        if got: rows.append((os.path.relpath(p, VS), got))
for p, got in sorted(rows):
    print(p + '\t' + ', '.join(f"{k} via {v}" for k, v in sorted(got.items())))
