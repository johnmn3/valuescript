#!/usr/bin/env python3
"""finalize.py <logs-dir> — the measured sections of NOTES.md that are tables over logs, printed as markdown fragments
(one `<<name>>` header a fragment). Reads the logs of tools/runall.sh's batches."""
import glob, os, re, subprocess, sys
d = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
def rd(n):
    p = os.path.join(d, n)
    return open(p, errors='replace').read() if os.path.isfile(p) else None
def frag(name): print(f'\n<<{name}>>')
def probe(t):
    m = re.search(r'PROBE ns=(\S+) label=(\S+) eve=(\S+) vs=(\S+) compile-rc=(\d+) wall=(\d+)s wasm=(\d+)B', t or '')
    if not m: return None
    ns, label, eve, vs, rc, wall, wasm = m.groups()
    xr = re.search(r'^\s+(?:\d+:)?(X \d+ .*|V \d+ 0 .*)$', t, re.M)
    tr = re.search(r'^\s+(.*image trapped.*)$', t, re.M)
    first = (tr.group(1).strip() if tr else (xr.group(1).strip() if xr else '')) if rc != '0' else ''
    un = re.findall(r'^\s+(\d+) unresolved callee (\S+)', t, re.M)
    run = re.search(r'RUN rc=(\d+) wall=(\d+)ms', t)
    outs = re.findall(r'^    out: (.*)$', t, re.M); errs = re.findall(r'^    err: (.*)$', t, re.M)
    return dict(ns=ns, label=label, eve=eve, rc=rc, wall=wall, wasm=int(wasm), first=first, un=un, run=run.group(1) if run else None, outs=outs, errs=errs)
frag('ek')
print(subprocess.run([sys.executable, '-I', os.path.join(here, 'ek-table.py'), d], capture_output=True, text=True).stdout.strip())
frag('probes')
print(subprocess.run([sys.executable, '-I', os.path.join(here, 'assemble.py'), d], capture_output=True, text=True).stdout.strip())
frag('tests')
for n in ['tests-pub', 'tests-pin', 'tests-shim-pub', 'tests-shim-pin']:
    t = rd(n + '.log')
    if not t: print(f'{n}: NOT RUN'); continue
    print(f'--- {n}')
    for l in t.splitlines():
        if re.match(r'^(PASS|FAIL|WALLED|VS-TEST|EVE-TESTS)', l): print('    ' + l[:330])
frag('ek-tests')
t = rd('ek-tests.log')
if t:
    for l in t.splitlines():
        if l.startswith(('RESULT', 'EK-TESTS', '---', 'EVE-KERNEL', 'KERNEL')) or 'cases' in l or 'Could not locate' in l or 'Exception' in l: print('    ' + l[:330])
else: print('NOT RUN')
frag('seat')
for n in ['bbvs-pin', 'bbvs-pin-diag', 'bbvs-pub']:
    t = rd(n + '.log')
    if not t: print(f'{n}: NOT RUN'); continue
    print(f'--- {n}')
    for l in t.splitlines():
        if l.startswith(('BB-TEST-VS', 'X ', 'V ', 'Error', 'L ')) or re.match(r'^\d+ passed', l) or 'trap' in l or 'TRIP' in l or 'unresolved callee' in l: print('    ' + l[:420])
frag('jvm')
for f in sorted(glob.glob(os.path.join(d, 'j-*.log'))):
    r = probe(open(f, errors='replace').read())
    print(f'--- {os.path.basename(f)}: ' + (f"compile rc {r['rc']} ({r['wall']} s, {r['wasm']:,} B); unresolved: {', '.join(n + '×' + c for c, n in r['un']) or 'none'}; run rc {r['run']}" if r else 'no result'))
    if r:
        if r['first']: print('    FIRST: ' + r['first'][:330])
        for o in r['outs'] + ['(stderr) ' + e for e in r['errs']]: print('    ' + o[:300])
frag('uses')
for pre in ['u-', 'v-', 's-', 'c-']:
    for f in sorted(glob.glob(os.path.join(d, pre + '*.log'))):
        r = probe(open(f, errors='replace').read())
        print(f'--- {os.path.basename(f)}: ' + (f"{r['ns']} [{r['label']}, eve {r['eve']}] compile rc {r['rc']} ({r['wall']} s, {r['wasm']:,} B); unresolved: {', '.join(n + '×' + c for c, n in r['un']) or 'none'}; run rc {r['run']}" if r else 'no result'))
        if r:
            if r['first']: print('    FIRST: ' + r['first'][:330])
            for o in r['outs'] + ['(stderr) ' + e for e in r['errs']]: print('    ' + o[:300])
