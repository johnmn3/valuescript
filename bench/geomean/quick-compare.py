#!/usr/bin/env python3
"""quick-compare.py <runs.json> [<after.json>] — the quick smoke's table.

One file: each bench's ratio (VS ms / reference ms; < 1 means VS is faster), its kind (wall = compile+run, self =
self-timed mean), its answer check, and the geomean over the ok benches. Two files (before, after): the same rows side
by side with the after/before ratio delta per bench, and both geomeans over the benches ok in BOTH (a bench that only
one run finished never enters the comparison). Tooling only; reads sitting.mjs's runs format."""
import json, math, sys


def load(p):
    d = json.load(open(p))
    rows = {}
    for e in d['entries']:
        r = None
        if e.get('status') == 'ok' and e.get('vsMs') and e.get('refMs'):
            r = e['vsMs'] / e['refMs']
        rows[e['id']] = {'status': e.get('status'), 'ratio': r, 'ms': e.get('vsMs'),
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
    print(f"{'bench':22s} {'kind':5s} {'before':>9s} {'after':>9s} {'after/before':>13s}")
    both = []
    for k in a:
        x, y = a[k]['ratio'], b.get(k, {}).get('ratio')
        delta = (y / x) if x and y else None
        if delta:
            both.append((x, y))
        print(f"{k:22s} {a[k]['kind']:5s} {f(x)} {f(y)} {f(delta, 13)}"
              + ('' if b.get(k, {}).get('status') == 'ok' else f"  [after: {b.get(k, {}).get('status')}]"))
    if both:
        g0, g1 = gm([x for x, _ in both]), gm([y for _, y in both])
        print(f"QUICK GEOMEAN before x{g0:.2f} · after x{g1:.2f} · after/before {g1 / g0:.3f} over {len(both)} benches ok in both")
