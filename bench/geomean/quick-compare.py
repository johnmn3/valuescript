#!/usr/bin/env python3
"""quick-compare.py <runs.json> [<after.json>] — the quick smoke's table.

One file: each bench's ratio (VS ms / reference ms; < 1 means VS is faster), its kind (wall = compile+run, self =
self-timed mean), its answer check, and the geomean over the ok benches. Two files (before, after): VS's OWN ms side by
side, after/before per bench, and the geomean of those deltas over the benches ok in BOTH. The delta is VS ms against VS
ms, never ratio against ratio: a plb2 reference is re-timed (Node) in every sitting, so a ratio moves when only the
reference did (MEASURED 2026-11-22: nqueen 11,530 -> 11,435 ms read as ratio 160 -> 114). A bench whose command runs no
VS (kostya: `node bench/kostya/*.js`) is marked NOT-VS and kept out of every geomean. Tooling only; reads sitting.mjs's
runs format."""
import json, math, sys


def load(p):
    d = json.load(open(p))
    rows = {}
    for e in d['entries']:
        r = None
        if e.get('status') == 'ok' and e.get('vsMs') and e.get('refMs'):
            r = e['vsMs'] / e['refMs']
        if e['id'].startswith('kostya/'):
            r = None   # NOT-VS: plain Node.js (see the docstring)
        rows[e['id']] = {'status': e.get('status') if not e['id'].startswith('kostya/') else 'NOT-VS', 'ratio': r,
                         'ms': e.get('vsMs') if not e['id'].startswith('kostya/') else None,
                         'kind': 'self' if e.get('vsMsKind') == 'self-timed' else 'wall',
                         'agree': e.get('agree'), 'wall': e.get('vsWallMs')}
    return d, rows


def gm(xs):
    xs = [x for x in xs if x]
    return math.exp(sum(math.log(x) for x in xs) / len(xs)) if xs else None


def f(x, w=9):
    return f'{x:>{w}.2f}' if isinstance(x, (int, float)) else f'{str(x):>{w}}'


if len(sys.argv) == 2:
    d, a = load(sys.argv[1])
    print(f"{d.get('vsCommit', '')[:10]} · {d.get('box')} · {d.get('date')}")
    print(f"{'bench':22s} {'kind':5s} {'vs ms':>10s} {'ratio':>9s} {'answer':>7s} {'wall s':>7s}")
    for k, v in a.items():
        print(f"{k:22s} {v['kind']:5s} {f(v['ms'], 10)} {f(v['ratio'])} {str(v['agree']):>7s} {f((v['wall'] or 0) / 1000, 7)}"
              + ('' if v['status'] == 'ok' else f"  [{v['status']}]"))
    ok = [v['ratio'] for v in a.values() if v['ratio']]
    print(f"QUICK GEOMEAN x{gm(ok):.2f} over {len(ok)} of {len(a)}")
else:
    d0, a = load(sys.argv[1]); d1, b = load(sys.argv[2])
    print(f"before {d0.get('vsCommit', '')[:10]} {d0.get('date')} · after {d1.get('vsCommit', '')[:10]} {d1.get('date')}")
    print(f"{'bench':22s} {'kind':5s} {'before ms':>10s} {'after ms':>10s} {'after/before':>13s} {'ratio after':>12s}")
    ds = []
    for k in a:
        x, y = a[k]['ms'], b.get(k, {}).get('ms')
        ok = a[k]['status'] == 'ok' and b.get(k, {}).get('status') == 'ok'
        delta = (y / x) if ok and x and y else None
        if delta:
            ds.append(delta)
        print(f"{k:22s} {a[k]['kind']:5s} {f(x, 10)} {f(y, 10)} {f(delta, 13)} {f(b.get(k, {}).get('ratio'), 12)}"
              + ('' if b.get(k, {}).get('status') == 'ok' else f"  [after: {b.get(k, {}).get('status')}]"))
    if ds:
        print(f"QUICK DELTA (geomean of VS ms after/before) {gm(ds):.3f} over {len(ds)} benches ok in both"
              f" · {'faster' if gm(ds) < 1 else 'slower'}")
