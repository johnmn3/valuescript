#!/usr/bin/env python3
"""assemble.py <logs-dir> — the per-namespace table of §5.2: each require probe's verdict, its first refusal exactly as the
compiler printed it, and the refusal's class. Reads tools/flat-probe.sh's logs (p-<namespace>.log)."""
import os, re, sys
d = sys.argv[1]
order = ['eve.flat', 'eve.flat.source', 'eve.flat.sio', 'eve.flat.contract', 'eve.flat.image', 'eve.flat.chunk', 'eve.flat.check',
         'eve.flat.build', 'eve.flat.place', 'eve.flat.freeze', 'eve.flat.sister', 'eve.flat.column', 'eve.flat.container',
         'eve.flat.io', 'eve.flat.stream', 'eve.flat.transfer', 'eve.flat.transit', 'eve.deftype', 'eve.dataset', 'eve.array',
         'eve.host', 'eve.hamt-util']
def klass(first):
    if 'eve.host/defcore is not loaded' in first:
        return "macro — Eve's VS adapter `eve.host`"
    if 'java.lang.Double/def-nan' in first or 'java.lang.Float/def-nan' in first:
        return "macro — VS's own `java/lang/Double.vs`"
    m = re.search(r'the macro (\S+) is not loaded', first)
    if m: return f"a user macro (`{m.group(1)}`); the shipped CLI expands none"
    if 'Could not locate' in first: return 'a namespace no root holds'
    if 'trapped' in first or 'unreachable' in first: return 'a trap'
    if 'out of memory' in first: return 'memory'
    return ''
print('| namespace | compiles? | wall s | first refusal, as printed | class | the run |')
print('|---|---|---:|---|---|---|')
for ns in order:
    f = os.path.join(d, f'p-{ns}.log')
    if not os.path.isfile(f): print(f'| `{ns}` | NOT RUN | | | | |'); continue
    t = open(f, errors='replace').read()
    m = re.search(r'PROBE ns=\S+ label=\S+ eve=\S+ vs=\S+ compile-rc=(\d+) wall=(\d+)s wasm=(\d+)B', t)
    if not m: print(f'| `{ns}` | (no result yet) | | | | |'); continue
    rc, wall, wasm = m.groups()
    xr = re.search(r'^\s+(?:\d+:)?(X \d+ .*|V \d+ 0 .*|.*image trapped.*)$', t, re.M)
    first = xr.group(1).strip() if (xr and rc != '0') else ''
    # the refusal's sentence after the macro's name is the same in every row: printed once under the table
    first = re.sub(r'( is not loaded) — a user macro expands only through its own fn.*$', r'\1 — …', first)
    nu = re.search(r'unresolved-callee=(\d+)', t); nu = nu.group(1) if nu else '0'
    un = re.findall(r'^\s+\d+ unresolved callee (\S+)', t, re.M)
    run = re.search(r'RUN rc=(\d+)', t)
    outs = re.findall(r'^    (?:out|err): (.*)$', t, re.M)
    ok = f'**yes** ({int(wasm):,} B' + (f'; {nu} unresolved callee(s): ' + ', '.join('`'+u+'`' for u in un[:8]) if nu != '0' else '') + ')' if rc == '0' else f'**no** (rc {rc})'
    print(f"| `{ns}` | {ok} | {wall} | {('`' + first[:330] + ('…' if len(first) > 330 else '') + '`') if first else '—'} | {klass(first) or '—'} | {('rc ' + run.group(1) + ': `' + ' · '.join(outs[:2])[:200] + '`') if run else '—'} |")
