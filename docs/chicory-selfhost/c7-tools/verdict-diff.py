#!/usr/bin/env python3
"""verdict-diff — C7 gate 1: per-file `vs test -v` verdicts, native against wasmtime.

  verdict-diff.py --a <wasmtime logs...> --b <native logs...> [--only-diff] [--walls124 FILE]

Reads vs.main.test's verdict lines (`  <VERDICT> <path>  (summary)`, test.vs:190): the verdict is PASS, FAIL[(...)] or
WALLED(...), parentheses balanced; the key is the path after it (STATUS C7 handoff 2). A file seen twice in one side's
logs keeps its last verdict. Prints one row per differing (or one-sided) file and a summary; --walls124 writes the
files either side WALLED with `compile rc 124` (the load-bound compile timeouts, handoff 3) for a quiet-hour rerun.
Exit 0 when every file in both is equal by kind (PASS / FAIL / WALLED), 1 otherwise.
"""
import argparse, re, sys

HEAD = re.compile(r'^\s+(PASS|FAIL|WALLED)')

def parse_line(s):
    m = HEAD.match(s)
    if not m:
        return None
    i = m.end()
    if i < len(s) and s[i] == '(':
        depth = 0
        while i < len(s):
            depth += {'(': 1, ')': -1}.get(s[i], 0)
            i += 1
            if depth == 0:
                break
    verdict = s[m.start(1):i]
    rest = s[i:].split()
    if not rest:
        return None
    return rest[0], verdict

def kind(v):
    return v.split('(', 1)[0]

def load(paths):
    out = {}
    for p in paths:
        with open(p, errors='replace') as f:
            for line in f:
                r = parse_line(line.rstrip('\n'))
                if r:
                    out[r[0]] = r[1]
    return out

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--a', nargs='+', required=True, help='baseline logs (wasmtime)')
    ap.add_argument('--b', nargs='+', required=True, help='new logs (native)')
    ap.add_argument('--only-diff', action='store_true')
    ap.add_argument('--walls124')
    ap.add_argument('--scope', choices=['both', 'b'], default='b',
                    help='b: compare only files the native logs cover (a chunk); both: the union')
    o = ap.parse_args()
    A, B = load(o.a), load(o.b)
    keys = sorted(set(B) if o.scope == 'b' else set(A) | set(B))
    same = differ = onlyb = onlya = 0
    for k in keys:
        a, b = A.get(k), B.get(k)
        if a is None:
            onlyb += 1; tag = 'ONLY-NATIVE'
        elif b is None:
            onlya += 1; tag = 'ONLY-WASMTIME'
        elif kind(a) == kind(b):
            same += 1; tag = 'SAME'
        else:
            differ += 1; tag = 'DIFF'
        if tag != 'SAME' or not o.only_diff:
            print(f'{tag:13} {k}\n    wasmtime: {a}\n    native:   {b}')
    if o.walls124:
        with open(o.walls124, 'w') as f:
            for k in keys:
                if any(v and v.startswith('WALLED(compile rc 124') for v in (A.get(k), B.get(k))):
                    f.write(k + '\n')
    kinds = lambda D: {x: sum(1 for k in keys if D.get(k) and kind(D[k]) == x) for x in ('PASS', 'FAIL', 'WALLED')}
    print(f'VERDICT-DIFF: files={len(keys)} same={same} differ={differ} only-native={onlyb} only-wasmtime={onlya}'
          f' | wasmtime {kinds(A)} | native {kinds(B)}')
    return 0 if differ == onlya == onlyb == 0 else 1

if __name__ == '__main__':
    sys.exit(main())
