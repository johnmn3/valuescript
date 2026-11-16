#!/usr/bin/env python3
"""Static instruction count per function of a compiled VS module (Unit 0 item 4, the door's "before" figure).

usage: python3 -I count_instrs.py <module.wat> <name-substring>...
The .wat is `wasm2wat --enable-all <module.wasm>` of a module compiled with `vs-wasm-leg --cli compile --debug` (the
name section names the functions `$<ns>/<name>`; a defn's second function, when it has one, is its own `$<ns>/<name>.1`
etc.). For every function whose name contains a substring: its instruction count (one wat line per instruction in
wasm2wat's flat output; the `(local …)` declaration lines are not instructions), its call count, and each callee in
order. Only this function's own body is counted, never a callee's.
"""
import re
import sys

FUNC = re.compile(r'^  \(func \$(\S+)')


def functions(path):
    name, body = None, []
    with open(path) as f:
        for line in f:
            m = FUNC.match(line)
            if m or line.startswith('  (') and name is not None and not line.startswith('    '):
                if name is not None:
                    yield name, body
                name, body = (m.group(1), []) if m else (None, [])
                continue
            if name is not None:
                body.append(line.strip())
    if name is not None:
        yield name, body


def main():
    path, wanted = sys.argv[1], sys.argv[2:]
    for name, body in functions(path):
        if not any(w in name for w in wanted):
            continue
        ins = [b.rstrip(')') for b in body if b and not b.startswith('(local')]
        calls = [b.split()[1] for b in ins if b.startswith('call ') or b.startswith('return_call ')]
        print(f'{name}\tinstructions {len(ins)}\tcalls {len(calls)}\t' + ' '.join(c.lstrip('$') for c in calls))


if __name__ == '__main__':
    main()
