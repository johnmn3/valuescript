#!/usr/bin/env python3
"""chain.py <eve-tree> <vs-tree> <namespace>... — the files a ValueScript compile of a program requiring <namespace>
composes from the eve tree, read statically: the :clj-selected ns form of each file (cljsel.select), its requires
followed over the launcher's roots (VS's src, then eve's src, then eve's :vs row, scripts/vs-wasm-leg lib_roots /
eve_vs_roots; extensions vs, clj, cljc, cljs). Reports files, bytes, and every required namespace NO root holds.
A static reading; the launcher's lib_chain is the authority."""
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cljsel
EVE, VS = sys.argv[1], sys.argv[2]
def vs_row(tree):
    txt = open(os.path.join(tree, 'hosts.edn')).read()
    m = re.search(r'^\s*:vs\s+\[(.*?)\]', txt, re.S | re.M)
    return re.findall(r'"([^"]+)"', m.group(1))
ROOTS = [os.path.join(VS, 'src'), os.path.join(EVE, 'src')] + [os.path.join(EVE, r) for r in vs_row(EVE)]
EXTRA = [r for r in os.environ.get('CHAIN_ROOTS', '').split(':') if r]
ROOTS = EXTRA + ROOTS
def find(ns):
    rel = ns.replace('.', '/').replace('-', '_')
    for root in ROOTS:
        for ext in ('vs', 'clj', 'cljc', 'cljs'):
            p = os.path.join(root, rel + '.' + ext)
            if os.path.isfile(p): return p
    return None
def requires(path):
    txt = open(path, errors='replace').read()
    try:
        forms = cljsel.select(txt)
    except Exception as e:
        return None, str(e)
    ns = next((f for f in forms if f.startswith('(ns ')), '')
    ns = re.sub(r'"(?:[^"\\]|\\.)*"', '""', ns, flags=re.S)
    out = []
    for m in re.finditer(r'\(:require\b', ns):
        # balanced span
        i = m.start(); d = 0; j = i
        while j < len(ns):
            if ns[j] == '(': d += 1
            elif ns[j] == ')':
                d -= 1
                if d == 0: break
            j += 1
        body = ns[i + len('(:require'):j]
        # vectors [a.b ...] and bare symbols a.b at depth 0
        depth = 0; tok = ''
        k = 0
        while k < len(body):
            c = body[k]
            if c == '[':
                if depth == 0:
                    m2 = re.match(r'\[\s*([A-Za-z][\w.*+!?<>=-]*)', body[k:])
                    if m2: out.append(m2.group(1))
                depth += 1
            elif c == ']': depth -= 1
            elif depth == 0 and (c.isalpha()):
                m2 = re.match(r'[A-Za-z][\w.*+!?<>=-]*', body[k:])
                out.append(m2.group(0)); k += len(m2.group(0)); continue
            k += 1
    return out, None
BUILTIN = re.compile(r'^(clojure\.(core|string|set|walk|edn|test|pprint|zip|data|math)|cljs\.|vs\.core$)')
def chain(ns):
    order = []; missing = []; seen = set(); errs = []
    def go(n, via):
        if n in seen: return
        seen.add(n)
        p = find(n)
        if p is None:
            if not BUILTIN.match(n): missing.append((n, via))
            return
        reqs, err = requires(p)
        if err: errs.append((p, err)); reqs = []
        for r in reqs: go(r, n)
        order.append(p)
    go(ns, '(probe)')
    return order, missing, errs
print("| namespace | files composed | from eve | bytes from eve | absent namespaces (required by) |")
print("|---|---:|---:|---:|---|")
for ns in sys.argv[3:]:
    order, missing, errs = chain(ns)
    ev = [p for p in order if p.startswith(EVE + '/')]
    b = sum(os.path.getsize(p) for p in ev)
    miss = '; '.join(f"`{n}` (by `{v}`)" for n, v in missing) or '—'
    print(f"| `{ns}` | {len(order)} | {len(ev)} | {b:,} | {miss} |")
    for p, e in errs: print(f"<!-- read error {p}: {e} -->")
    if os.environ.get('CHAIN_LIST'):
        for p in order: print('    ', p.replace(EVE + '/', 'EVE/').replace(VS + '/', 'VS/'))
