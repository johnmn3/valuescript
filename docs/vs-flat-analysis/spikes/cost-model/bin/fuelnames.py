#!/usr/bin/env python3
"""fuelnames.py <batch log> <dir of *.dis> <kernel.dis> — the fuel profiles of a cm.sh/fuelprof log with the unnamed
kernel functions named (kmap.py, per program: a linked program renumbers the kernel's functions)."""
import sys, re, subprocess, os
log, d, kdis = sys.argv[1], sys.argv[2], sys.argv[3]
here = os.path.dirname(os.path.abspath(__file__))
prog = None; km = {}
for line in open(log, errors='replace'):
    line = line.rstrip('\n')
    m = re.match(r'== fuelprof (\S+)', line)
    if m:
        prog = m.group(1); km = {}
        tsv = os.path.join(d, prog + '.kmap.tsv')
        if not os.path.exists(tsv):
            subprocess.run(['python3', '-I', os.path.join(here, 'kmap.py'), kdis, os.path.join(d, prog + '.dis'), tsv], capture_output=True)
        if os.path.exists(tsv):
            for r in open(tsv):
                a, b, c = r.rstrip('\n').split('\t')
                km[a] = c.split('  (')[0] if not c.startswith('one of') else c.replace('  (alloc.vs, by source order)', '').replace('  (tally.vs, by source order)', '')
    def sub(mo):
        n = mo.group(1)
        return 'kernel/' + km[n] if n in km else '<wasm function %s>' % n
    print(re.sub(r'<wasm function (\d+)>', sub, line))
