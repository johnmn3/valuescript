#!/usr/bin/env python3
# dsl-skeleton.py — the VS-DSL phase-4 porting aid: from a defn of the current emitter (vs/src/vs/jit_wasm.vs,
# vs/src/vs/jit/runtime_abi.vs) whose body is a `cond` of arms, write the DSL backend's skeleton of it — the
# bindings and every guard verbatim (each top-level emitter name qualified jw/ ra/ wb/, locals left alone), every arm
# body replaced by a named gap `(gap! "<defn>#<arm>")`, and a fall-through into another chain defn rewired to its
# skeleton (`d-<name>` with `cx` for `mb`). The skeleton gaps exactly where the arm is not yet ported, so it is
# faithful from the first commit: a node it frames is framed by an arm already ported, and every other node gaps.
#
#   dsl-skeleton.py <defn-name>…   # prints the skeletons, in order, on stdout
#
# Reads the emitter files from the tree; tooling only (no product code is generated into the tree by this script —
# its output is pasted into vs/src/vs/wasm/backend.vs and then ported arm by arm).
import os, re, sys

VS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILES = {'jw': os.path.join(VS, 'src/vs/jit_wasm.vs'), 'ra': os.path.join(VS, 'src/vs/jit/runtime_abi.vs'),
         'wb': os.path.join(VS, 'src/vs/jit/wasm_builder.vs')}
QUAL = {'vs.jit-wasm': 'jw', 'vs.jit.runtime-abi': 'ra', 'vs.jit.wasm-builder': 'wb'}

# ── a reader for the dialect's text (enough for the emitter files) ───────────────────────────────────────────────────
class Sym(str): pass
class Kw(str): pass
class Vec(list): pass
class Map(list): pass
class SetL(list): pass
class Raw(str): pass            # a token kept as written (numbers, chars, strings, regexes)

def read_all(s):
    out, i = [], 0
    while True:
        i = skip_ws(s, i)
        if i >= len(s): return out
        f, i = read1(s, i); out.append((f))

def skip_ws(s, i):
    while i < len(s):
        c = s[i]
        if c in ' \t\r\n,': i += 1
        elif c == ';':
            while i < len(s) and s[i] != '\n': i += 1
        else: break
    return i

DELIM = set(' \t\r\n,()[]{}";')
def read1(s, i):
    i = skip_ws(s, i); c = s[i]
    if c == '(':
        items, i = read_seq(s, i + 1, ')'); return items, i
    if c == '[':
        items, i = read_seq(s, i + 1, ']'); return Vec(items), i
    if c == '{':
        items, i = read_seq(s, i + 1, '}'); return Map(items), i
    if c == '"':
        j = i + 1
        while s[j] != '"': j += 2 if s[j] == '\\' else 1
        return Raw(s[i:j + 1]), j + 1
    if c == '\\':
        j = i + 2
        while j < len(s) and s[j] not in DELIM: j += 1
        return Raw(s[i:j]), j
    if c in "'`@":
        f, j = read1(s, i + 1); return [Sym({"'": 'quote', '`': 'syntax-quote', '@': 'deref'}[c]), f], j
    if c == '~':
        if s[i + 1] == '@': f, j = read1(s, i + 2); return [Sym('unquote-splicing'), f], j
        f, j = read1(s, i + 1); return [Sym('unquote'), f], j
    if c == '^':
        _, j = read1(s, i + 1); return read1(s, j)          # metadata dropped
    if c == '#':
        d = s[i + 1]
        if d == '{': items, j = read_seq(s, i + 2, '}'); return SetL(items), j
        if d == '(': items, j = read_seq(s, i + 2, ')'); return [Sym('fn*')] + items, j
        if d == '"':
            j = i + 2
            while s[j] != '"': j += 2 if s[j] == '\\' else 1
            return Raw(s[i:j + 1]), j + 1
        if d == '_': _, j = read1(s, i + 2); return read1(s, j)
    j = i
    while j < len(s) and s[j] not in DELIM: j += 1
    t = s[i:j]
    if t.startswith(':'): return Kw(t), j
    if re.match(r'^[+-]?\d', t) or t in ('nil', 'true', 'false'): return Raw(t), j
    return Sym(t), j

def read_seq(s, i, close):
    items = []
    while True:
        i = skip_ws(s, i)
        if s[i] == close: return items, i + 1
        f, i = read1(s, i); items.append(f)

def pretty(f, ind=0, width=118):
    """a readable layout: a form that fits stays on one line; otherwise its head and first argument lead and the rest
    break one per line, a cond / let binding vector two per line"""
    flat = show(f)
    if len(flat) + ind <= width or not isinstance(f, (list, Vec)) or not f: return flat
    pad = ' ' * (ind + 2)
    if isinstance(f, Vec):
        items = [pretty(x, ind + 1, width) for x in f]
        rows = [' '.join(items[j:j + 2]) for j in range(0, len(items), 2)]
        return '[' + ('\n' + ' ' * (ind + 1)).join(rows) + ']'
    if isinstance(f, (Map, SetL)): return flat
    h = show(f[0])
    if h == 'cond':
        rows = []
        for j in range(1, len(f), 2):
            rows.append(pad + pretty(f[j], ind + 2, width))
            if j + 1 < len(f): rows.append(pad + '  ' + pretty(f[j + 1], ind + 4, width))
        return '(cond\n' + '\n'.join(rows) + ')'
    if h in ('let', 'loop', 'defn', 'defn-', 'fn', 'when', 'if', 'do') or len(f) > 2:
        lead = '(' + h + (' ' + pretty(f[1], ind + len(h) + 2, width) if len(f) > 1 else '')
        rest = [pad + pretty(x, ind + 2, width) for x in f[2:]]
        return lead + ('\n' + '\n'.join(rest) if rest else '') + ')'
    return flat

def show(f, ind=0):
    if isinstance(f, Vec): return '[' + ' '.join(show(x) for x in f) + ']'
    if isinstance(f, Map): return '{' + ' '.join(show(x) for x in f) + '}'
    if isinstance(f, SetL): return '#{' + ' '.join(show(x) for x in f) + '}'
    if isinstance(f, list):
        if len(f) == 2 and isinstance(f[0], Sym) and f[0] == 'quote': return "'" + show(f[1])
        return '(' + ' '.join(show(x) for x in f) + ')'
    return str(f)

# ── the top-level names of each emitter file ────────────────────────────────────────────────────────────────────────
def toplevel(path):
    names = {}
    for f in read_all(open(path).read()):
        if isinstance(f, list) and f and isinstance(f[0], Sym) and f[0] in ('defn', 'defn-', 'def', 'declare') and len(f) > 1:
            names[str(f[1])] = f
    return names

TOP = {k: toplevel(p) for k, p in FILES.items()}
OWNER = {}
for k in ('wb', 'ra', 'jw'):                     # jw last: a name both define resolves to jit_wasm's own
    for n in TOP[k]: OWNER[n] = k

BINDERS = {'let', 'loop', 'when-let', 'if-let'}
def qualify(f, bound):
    if isinstance(f, Sym):
        s = str(f)
        if '/' in s and not s.startswith('/'):
            ns, nm = s.split('/', 1)
            return Sym(f'{QUAL[ns]}/{nm}') if ns in QUAL else f
        if s in bound or s not in OWNER: return f
        return Sym(f'{OWNER[s]}/{s}')
    if isinstance(f, (Vec, Map, SetL)):
        return type(f)(qualify(x, bound) for x in f)
    if isinstance(f, list) and f:
        h = f[0]
        if isinstance(h, Sym) and h == 'quote': return f
        if isinstance(h, Sym) and h in BINDERS and len(f) > 1 and isinstance(f[1], Vec):
            b = set(bound); bv = Vec()
            for j in range(0, len(f[1]), 2):
                bv.append(f[1][j]); bv.append(qualify(f[1][j + 1], b) if j + 1 < len(f[1]) else None)
                for n in names_in(f[1][j]): b.add(n)
            return [h, Vec(x for x in bv if x is not None)] + [qualify(x, b) for x in f[2:]]
        if isinstance(h, Sym) and h in ('fn', 'fn*'):
            rest = f[1:]; b = set(bound)
            if rest and isinstance(rest[0], Sym): b.add(str(rest[0])); rest = rest[1:]
            if rest and isinstance(rest[0], Vec):
                for n in names_in(rest[0]): b.add(n)
            return [h] + [qualify(x, b) for x in f[1:]]
        return [qualify(x, bound) for x in f]
    return f

def names_in(b):
    if isinstance(b, Sym): return [str(b)]
    if isinstance(b, (Vec, list)): return [n for x in b for n in names_in(x)]
    return []

def find_cond(body):
    """the path of nested lets to the body's top-level cond -> (wrapper-builder, cond form) or None"""
    if isinstance(body, list) and body and isinstance(body[0], Sym):
        if body[0] == 'cond': return (lambda c: c), body
        if body[0] == 'let' and len(body) == 3:
            r = find_cond(body[2])
            if r: wrap, c = r; return (lambda c2, b=body, w=wrap: [b[0], b[1], w(c2)]), c
    return None

def skeleton(name):
    k = OWNER.get(name)
    if not k: raise SystemExit(f'dsl-skeleton: no defn {name}')
    f = TOP[k][name]
    params = f[2] if isinstance(f[2], Vec) else f[3]
    body = f[-1]
    bound = set(names_in(params))
    qbody = qualify(body, bound)
    r = find_cond(qbody)
    if not r: raise SystemExit(f'dsl-skeleton: {name} has no top-level cond (port it by hand)')
    wrap, c = r
    arms = c[1:]; out = [Sym('cond')]
    for j in range(0, len(arms), 2):
        t, b = arms[j], arms[j + 1]
        nxt = b if isinstance(b, list) and b and isinstance(b[0], Sym) and str(b[0]).startswith(('jw/w5-emit-call', 'jw/w5-emit-uni-call')) else None
        if t == Kw(':else') and nxt is not None:
            callee = str(nxt[0]).split('/', 1)[1]
            out += [t, [Sym('d-' + callee[3:] if callee.startswith('w5-') else 'd-' + callee), Sym('cx')] + [x for x in nxt[2:]]]
        else:
            out += [t, [Sym('gap!'), Raw(f'"{name}#{j // 2}"')]]
    dp = Vec([Sym('cx')] + [p for p in params if str(p) != 'mb'])
    dn = 'd-' + (name[3:] if name.startswith('w5-') else name)
    return f';; skeleton of {k}/{name} — arms gap until ported (vs/toolchain/dsl-skeleton.py)\n' + \
           pretty([Sym('defn'), Sym(dn), dp, [Sym('let'), Vec([Sym('mb'), [Kw(':mb'), Sym('cx')]]), wrap(out)]])

if __name__ == '__main__':
    for n in sys.argv[1:]: print(skeleton(n)); print()
