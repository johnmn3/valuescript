#!/usr/bin/env python3
"""behind.py <eve-tree> — per namespace of eve's flat code (its OWN file, the branch ValueScript reads): what stands
behind the first refusal, counted from the :clj-selected text (cljsel). Markdown table. A static reading."""
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cljsel
E = sys.argv[1]
files = [('eve.flat', 'src/eve/flat.cljc')] + [('eve.flat.' + n, f'src/eve/flat/{n}.cljc') for n in
         ['source', 'sio', 'contract', 'image', 'chunk', 'check', 'build', 'place', 'freeze', 'sister', 'column',
          'container', 'io', 'stream', 'transfer', 'transit']] + [('eve.deftype', 'src/eve/deftype.cljc'),
         ('eve.dataset', 'src/eve/dataset.cljc'), ('eve.array', 'src/eve/array.cljc')]
def cnt(pat, t): return len(re.findall(pat, t))
print('| namespace | forms | own macros | `deftype` / `definterface` / `proxy` | `System/arraycopy` | `Double/` `Float/` statics | classes VS has no file for | `requiring-resolve` | `clojure.lang.*` names |')
print('|---|---:|---:|---|---:|---:|---|---:|---:|')
VSJ = '/home/user/valuescript/src'
for ns, f in files:
    forms = cljsel.select(open(os.path.join(E, f), errors='replace').read())
    t = '\n'.join(forms); t = re.sub(r'#?"(?:[^"\\]|\\.)*"', '""', t, flags=re.S)
    imps = set()
    nsf = forms[0] if forms else ''
    for g in re.finditer(r'[\[(]\s*((?:java|javax)[\w.]*)\s+([^\])]*)[\])]', nsf):
        for c in g.group(2).split(): imps.add(g.group(1) + '.' + c)
    for m in re.finditer(r'(?<![\w./-])((?:java|javax)\.[\w.]*[A-Z][\w$]*)', t): imps.add(m.group(1))
    missing = sorted(c for c in imps if not os.path.isfile(os.path.join(VSJ, c.replace('.', '/') + '.vs')))
    print(f"| `{ns}` | {len(forms)} | {cnt(r'\(defmacro(?=[\s)])', t)} | {cnt(r'\(deftype(?=[\s)])', t)} / {cnt(r'\(definterface(?=[\s)])', t)} / {cnt(r'\(proxy(?=[\s)])', t)} | {cnt(r'System/arraycopy', t)} | {cnt(r'(?<![\w.])(?:Double|Float)/[a-zA-Z]', t)} | {', '.join('`'+m+'`' for m in missing) or '—'} | {cnt(r'\(requiring-resolve(?=[\s)])', t)} | {len(set(re.findall(r'clojure\.lang\.[A-Z][\w$]*', t)))} |")
