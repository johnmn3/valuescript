#!/usr/bin/env python3
"""ek-table.py <logs-dir> — tools/ek-check.sh's logs (ek-<tree>-<set>.log) as the per-set table of §2.4."""
import glob, os, re, sys
d = sys.argv[1]
print('| set | committed module | Eve tree | verdict | wall | what it printed |')
print('|---|---|---|---|---:|---|')
mods = {'shipped': '`src/vs/kernel/wasm/eve_hamt_util.vs` (642,522 B)', 'xxh3': '`test-kernels/xxh3/…/eve_net.vs` (262,669 B)',
        'codec': '`test-kernels/codec/…/eve_codec.vs` (466,091 B)', 'coll': 'none in the tree', 'atom': 'none in the tree',
        'types': 'none in the tree', 'tflat-contract': 'a trial set', 'tflat-source': 'a trial set'}
for set_ in ['shipped', 'xxh3', 'codec', 'coll', 'atom', 'types', 'tflat-contract', 'tflat-source']:
    for tree in ['pub', 'pin', 'trial']:
        cands = [os.path.join(d, f'ek-{tree}-{set_}.log')]
        if tree == 'trial': cands = [os.path.join(d, f'ek-trial-{set_.replace("tflat-", "")}.log')]
        f = next((c for c in cands if os.path.isfile(c)), None)
        if not f: continue
        t = open(f, errors='replace').read()
        m = re.search(r'EK-CHECK label=\S+ eve=(\S+) set=\S+ rc=(\d+) wall=(\d+)s', t)
        if not m: print(f'| {set_} | {mods[set_]} | {tree} | (no result yet) | | |'); continue
        eve, rc, wall = m.groups()
        v = 'FRESH' if re.search(r'^EVE-KERNEL \S+ FRESH', t, re.M) else ('STALE' if re.search(r'^EVE-KERNEL \S+ STALE', t, re.M) else ('FATAL' if 'EVE-KERNEL: FATAL' in t else '?'))
        line = next((l for l in t.splitlines() if l.startswith('EVE-KERNEL')), '')
        diff = ' · '.join(l[8:] for l in t.splitlines() if l.startswith('EK-DIFF'))
        nref = re.search(r'FATAL \S+: (\d+) refusals', t)
        refs = [l for l in t.splitlines() if l.startswith('eve-kernel: ')]
        extra = (f' — {nref.group(1)} refusals, the first: `{refs[0][:200]}`' if nref and refs else '')
        print(f"| {set_} | {mods[set_]} | `{eve}` | **{v}** (rc {rc}) | {wall} s | `{line[:260]}`{extra}{(' · ' + diff[:300]) if diff else ''} |")
