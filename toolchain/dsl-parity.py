#!/usr/bin/env python3
# dsl-parity.py — the semantic-parity comparison of VS-DSL phase 4: two wasm modules are the same program when their
# canonical texts are equal. The canonical text is wabt 1.0.39's `wasm2wat --generate-names --fold-exprs` (every
# function, local, label and import named by position or by its import / export name), with the type section
# removed and every `(type $tN)` use replaced by the signature it names. What that leaves out is encoding only: LEB
# widths (the emitter's fixed 5-byte placeholders), how locals are grouped, and the type section's unused or
# reordered entries (the UNI frame writes its fixed 9- or 11-entry section whatever the body uses). Imports (module,
# name, signature, order), exports, locals (types, order), and every instruction with its immediates are compared.
#
#   dsl-parity.py canon <module.wasm>                 # the canonical text on stdout
#   dsl-parity.py compare <a.wasm> <b.wasm>           # exit 0 equal; 1 different, with the first differing lines
#
# Needs wasm2wat (npm wabt 1.0.39) in vs/node_modules/.bin or on PATH.
import os, re, shutil, subprocess, sys

VS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FLAGS = ['--enable-threads', '--enable-exceptions', '--generate-names', '--fold-exprs']

def tool(name):
    local = os.path.join(VS, 'node_modules', '.bin', name)
    return local if os.path.exists(local) else shutil.which(name) or local

def canon(path):
    r = subprocess.run([tool('wasm2wat')] + FLAGS + [path], capture_output=True, text=True)
    if r.returncode != 0: raise ValueError(f'wasm2wat refused {path}: {r.stderr.strip()[:300]}')
    txt = r.stdout
    types = {}
    for m in re.finditer(r'^\s*\(type (\$t\d+) \(func([^\n]*)\)\)\s*$', txt, re.M):
        types[m.group(1)] = re.sub(r'\s+', ' ', m.group(2).strip())
    txt = re.sub(r'^\s*\(type \$t\d+ \(func[^\n]*\)\)\s*\n', '', txt, flags=re.M)
    txt = re.sub(r'\(type (\$t\d+)\)', lambda m: f'(sig{(" " + types[m.group(1)]) if types.get(m.group(1)) else ""})', txt)
    return '\n'.join(l.rstrip() for l in txt.splitlines() if l.strip()) + '\n'

def compare(a, b):
    ca, cb = canon(a), canon(b)
    if ca == cb: return 0, ''
    la, lb = ca.splitlines(), cb.splitlines()
    i = next((k for k in range(min(len(la), len(lb))) if la[k] != lb[k]), min(len(la), len(lb)))
    lo = max(0, i - 3)
    ctx = [f'  first difference at canonical line {i + 1}:']
    ctx += [f'    {"=" if k < i else "a"} {la[k]}' for k in range(lo, min(i + 4, len(la)))]
    ctx += [f'    b {lb[k]}' for k in range(i, min(i + 4, len(lb)))]
    return 1, '\n'.join(ctx)

if __name__ == '__main__':
    a = sys.argv[1:]
    try:
        if len(a) == 2 and a[0] == 'canon': sys.stdout.write(canon(a[1])); sys.exit(0)
        if len(a) == 3 and a[0] == 'compare':
            rc, why = compare(a[1], a[2])
            print('PARITY' if rc == 0 else 'DIFFERS'); print(why) if why else None; sys.exit(rc)
    except ValueError as e:
        print(f'dsl-parity: {e}', file=sys.stderr); sys.exit(2)
    print('usage: dsl-parity.py canon <m.wasm> | compare <a.wasm> <b.wasm>', file=sys.stderr); sys.exit(2)
