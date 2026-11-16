#!/usr/bin/env python3
"""collect.py <logs-dir> [prefix...] — the PROBE lines of tools/flat-probe.sh's logs as one markdown table: namespace,
posture, compile rc, wall, module size, the first refusal as printed, unresolved callees, the run's rc and output."""
import glob, os, re, sys
d = sys.argv[1]; pres = sys.argv[2:] or ['p-', 'u-', 'j-', 's-', 'c-', 'v-']
rows = []
for f in sorted(glob.glob(os.path.join(d, '*.log'))):
    b = os.path.basename(f)
    if not any(b.startswith(p) for p in pres): continue
    t = open(f, errors='replace').read()
    m = re.search(r'PROBE ns=(\S+) label=(\S+) eve=(\S+) vs=(\S+) compile-rc=(\d+) wall=(\d+)s wasm=(\d+)B', t)
    if not m:
        rows.append((b, '(no PROBE line yet)', '', '', '', '', '', '', '')); continue
    ns, label, eve, vs, rc, wall, wasm = m.groups()
    st = re.search(r'### (\S+ \S+) ET START', t)
    fr = re.search(r'FIRST-REFUSAL: \d+:(.*)', t)
    first = fr.group(1).strip() if fr else ''
    if rc == '0': first = ''
    else:   # the compile's own refusal row, wherever the log shows it: an X row, a gapped V row, a trapped image
        xr = re.search(r'^\s+(?:\d+:)?(X \d+ .*|V \d+ 0 .*|.*image trapped.*|.*out of memory.*)$', t, re.M)
        tr = re.search(r'^\s+(.*image trapped.*)$', t, re.M)
        if tr: first = tr.group(1).strip()
        elif xr: first = xr.group(1).strip()
    if rc != '0' and not first:
        tail = re.findall(r'^    (.+)$', t, re.M)
        first = (tail[-1] if tail else '').strip()
    first = re.sub(r' — a user macro expands only through its own fn.*', ' — …', first)
    nu = re.search(r'unresolved-callee=(\d+)', t)
    un = re.findall(r'^\s+(\d+) unresolved callee (\S+)', t, re.M)
    run = re.search(r'RUN rc=(\d+) wall=(\d+)ms', t)
    outs = re.findall(r'^    out: (.*)$', t, re.M)
    errs = re.findall(r'^    err: (.*)$', t, re.M)
    rows.append((b, ns, label, rc, wall, wasm, first, (nu.group(1) if nu else '0') + ((' (' + ', '.join(n for _, n in un[:6]) + ')') if un else ''),
                 (('rc ' + run.group(1) + ': ' + ' / '.join((outs + errs)[:3])) if run else '—')[:260]))
print('| log | probe | posture | compile rc | wall s | module B | first refusal (as printed) | unresolved callees | run |')
print('|---|---|---|---:|---:|---:|---|---|---|')
for r in rows:
    print('| `' + r[0] + '` | ' + ' | '.join(str(x).replace('|', '\\|') for x in r[1:]) + ' |')
