#!/usr/bin/env python3
"""check2.py <program.out> <reference.txt> [<data.txt>] — classify a 1BRC program's output against the C reference (cfast).

Tooling (c-speed Unit 2 brief, U2.0 item 0: the checker u0's recipe ran from /home/user/b1work/fastpath, committed).
Both files hold the `{name=min/mean/max, ...}` line and the `stations=N` line (the program's file may go on with `MAIN`,
`WORKER`, `TABLE` phase lines, which are not compared). The last line printed is the class:
  IDENTICAL              the two lines are byte-identical
  DOUBLE-ROUNDING-ONLY   every station agrees on min and max and the count of stations, and the only differences are
                         means that differ by exactly 0.1 (the double-rounding of a mean) — n high / m low are printed
  DIFFERS                anything else: the first differing stations are printed, with NUL bytes counted
  MISSING                the program printed no map line (a trap, an out-of-memory exit, an empty file)
Exit code 0 for IDENTICAL, 1 otherwise, so a recipe can gate on it.
"""
import re, sys

def parse(path):
    raw = open(path, 'rb').read()
    nul = raw.count(b'\0')
    text = raw.decode('utf-8', 'replace')
    lines = text.split('\n')
    mapline = next((l for l in lines if l.startswith('{') and l.endswith('}')), None)
    stline = next((l for l in lines if l.startswith('stations=')), None)
    entries = {}
    if mapline:
        for ent in mapline[1:-1].split(', '):
            if '=' not in ent:
                continue
            name, vals = ent.rsplit('=', 1)
            parts = vals.split('/')
            entries[name] = tuple(parts)
    return mapline, stline, entries, nul

def main():
    if len(sys.argv) < 3:
        print(__doc__); sys.exit(2)
    pm, ps, pe, nul = parse(sys.argv[1])
    rm, rs, re_, _ = parse(sys.argv[2])
    if pm is None:
        print(f'no map line in {sys.argv[1]} (nul={nul})'); print('MISSING'); sys.exit(1)
    if pm == rm and ps == rs:
        print(f'stations={len(pe)} nul={nul}'); print('IDENTICAL'); sys.exit(0)
    high = low = 0; diffs = []
    if set(pe) == set(re_) and ps == rs:
        for name in re_:
            a, b = pe[name], re_[name]
            if a == b:
                continue
            if a[0] == b[0] and a[2] == b[2] and len(a) == 3 and len(b) == 3:
                try:
                    d = round((float(a[1]) - float(b[1])) * 10)
                except ValueError:
                    d = None
                if d == 1: high += 1; continue
                if d == -1: low += 1; continue
            diffs.append((name, a, b))
        if not diffs:
            print(f'means differ by 0.1: {high} high, {low} low; stations={len(pe)} nul={nul}')
            print('DOUBLE-ROUNDING-ONLY'); sys.exit(1)
    else:
        missing = sorted(set(re_) - set(pe))[:5]; extra = sorted(set(pe) - set(re_))[:5]
        if missing: diffs.append(('MISSING-STATIONS', tuple(missing), ()))
        if extra: diffs.append(('EXTRA-STATIONS', tuple(extra), ()))
        for name in sorted(set(pe) & set(re_)):
            if pe[name] != re_[name]:
                diffs.append((name, pe[name], re_[name]))
    for name, a, b in diffs[:8]:
        print(f'  {name!r}: got {a} want {b}')
    print(f'{len(diffs)} differences; program stations={len(pe)} ({ps}) reference {len(re_)} ({rs}); nul={nul}')
    print('DIFFERS'); sys.exit(1)

main()
