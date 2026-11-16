#!/usr/bin/env python3
"""fuelsum.py <named log> — one row per profiled program: total fuel, and the share of samples with each named function
anywhere on the stack."""
import sys, re, collections
want = ['program/leg:r.sc', 'kernel/tally_scope_toss', 'kernel/tally_log_close', 'kernel/tally_flush', 'kernel/free_block_off',
        'kernel/alloc_block', 'program/leg:r.cy', 'program/leg:runtime.box-i32', 'program/prog:vs.core/num-add/2',
        'program/prog:vs.core/num-mul/2', 'vs.core/prog--nth--2', 'program/prog:vs.core/rt-field', 'vs.core/prog--get--2',
        'vs.core/-c2-get3', 'program/leg:r.cp', 'program/leg:r.g', 'kernel/xxh3_128', 'leg:host.method-call-1', 'program/prog:vs.core/rt-map?']
prog = None; data = collections.OrderedDict(); sec = None
for line in open(sys.argv[1], errors='replace'):
    line = line.rstrip('\n')
    m = re.match(r'== fuelprof (\S+)', line)
    if m: prog = m.group(1); data[prog] = {'incl': {}}; sec = None; continue
    if prog is None: continue
    m = re.match(r'FUEL total ~(\d+)', line)
    if m: data[prog]['fuel'] = int(m.group(1)); continue
    m = re.match(r'CM\|', line)
    if line.startswith('-- '): sec = line; continue
    m = re.match(r'\s*([\d.]+)%\s+(\d+)\s+(.*)$', line)
    if m and sec and sec.startswith('-- inclusive'): data[prog]['incl'][m.group(3).strip()] = float(m.group(1))
print('| function on the stack | ' + ' | '.join(data.keys()) + ' |'); print('|---|' + '---:|' * len(data))
print('| fuel for the whole run (400,000 iterations) | ' + ' | '.join('%.1f G' % (d.get('fuel', 0) / 1e9) for d in data.values()) + ' |')
for w in want:
    vals = [d['incl'].get(w) for d in data.values()]
    if all(v is None for v in vals): continue
    print('| `%s` | ' % w + ' | '.join(('%.0f%%' % v) if v is not None else '—' for v in vals) + ' |')
