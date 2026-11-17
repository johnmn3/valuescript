#!/usr/bin/env python3
"""fwdref.py <emitted.vs> [<module>] — use-before-def in one module of an emitted cohost program: every free symbol a
top-level form uses (quoted forms, strings, chars skipped; fn/let/loop/letfn/catch locals tracked) that the module's ns
excludes from its clojure.core refer and that the module defines only LATER (or never). Tooling for the emitter."""
import re, sys
src = open(sys.argv[1]).read(); want = sys.argv[2] if len(sys.argv) > 2 else 'cohost.core'
class Sym(str): pass
def read_all(s):
    i, n, out = 0, len(s), []
    def skip(i):
        while i < n:
            c = s[i]
            if c in ' \t\r\n,': i += 1
            elif c == ';':
                while i < n and s[i] != '\n': i += 1
            else: break
        return i
    def rd(i):
        i = skip(i); c = s[i]
        if c in '([{':
            close = {'(': ')', '[': ']', '{': '}'}[c]; items = []; i += 1
            while True:
                i = skip(i)
                if s[i] == close: return (c, items), i + 1
                x, i = rd(i); items.append(x)
        if c == '"':
            j = i + 1
            while s[j] != '"': j += 2 if s[j] == '\\' else 1
            return ('str',), j + 1
        if c == '\\':
            j = i + 2
            while j < n and (s[j].isalnum() or s[j] in '-_'): j += 1
            return ('chr',), j
        if c == '^':
            m, i = rd(i + 1); x, i = rd(i); return x, i
        if c == "'":
            x, i = rd(i + 1); return ('(', [Sym('quote'), x]), i
        if c == '#':
            d = s[i + 1]
            if d == '"':
                x, i = rd(i + 1); return ('str',), i
            if d == '{':
                x, i = rd(i + 1); return x, i
            if d == '_':
                x, i = rd(i + 2); return rd(i)
            if d == "'":
                x, i = rd(i + 2); return ('(', [Sym('var'), x]), i
            if d == '(':
                x, i = rd(i + 1); return x, i
        if c in '`~@':
            x, i = rd(i + 1 + (1 if s[i:i + 2] == '~@' else 0)); return x, i
        j = i
        while j < n and s[j] not in ' \t\r\n,()[]{}";': j += 1
        t = s[i:j]
        if t.startswith(':'): return ('kw', t), j
        return (Sym(t) if not re.match(r'^[-+]?\d', t) else ('lit',)), j
    while True:
        i = skip(i)
        if i >= n: return out
        x, i = rd(i); out.append(x)
forms = read_all(src)
mods, cur = {}, None
for f in forms:
    if isinstance(f, tuple) and f[0] == '(' and f[1] and f[1][0] == 'ns': cur = str(f[1][1]); mods[cur] = [f]
    elif cur: mods[cur].append(f)
fs = mods[want]; nsf = fs[0]
excl = set()
for cl in nsf[1][2:]:
    if isinstance(cl, tuple) and cl[0] == '(' and cl[1] and cl[1][0] == ('kw', ':refer-clojure'):
        excl |= {str(x) for x in cl[1][2][1] if isinstance(x, Sym)}
avail = set()   # names a :require's :refer brings in (cohost.core's defs, for a library or program module)
for cl in nsf[1][2:]:
    if isinstance(cl, tuple) and cl[0] == '(' and cl[1] and cl[1][0] == ('kw', ':require'):
        for spec in cl[1][1:]:
            if isinstance(spec, tuple) and spec[0] == '[':
                xs = spec[1]
                for k in range(1, len(xs) - 1):
                    if xs[k] == ('kw', ':refer') and isinstance(xs[k + 1], tuple) and xs[k + 1][0] == '[':
                        avail |= {str(x) for x in xs[k + 1][1] if isinstance(x, Sym)}
def syms_in(x):
    if isinstance(x, Sym): return {str(x)}
    if isinstance(x, tuple) and x[0] in '([{': return set().union(*[syms_in(y) for y in x[1]]) if x[1] else set()
    return set()
FN = {'fn', 'fn*', 'clojure.core/fn'}; LET = {'let', 'let*', 'loop', 'loop*', 'clojure.core/let', 'clojure.core/loop'}
def free(x, loc, acc):
    if isinstance(x, Sym):
        if str(x) not in loc: acc.add(str(x))
        return
    if not (isinstance(x, tuple) and x[0] in '([{'): return
    it = x[1]
    if x[0] == '(' and it and isinstance(it[0], Sym):
        h = str(it[0])
        if h in ('quote', 'var'): return
        if h == 'clojure.core/syntax-quote':
            def uq(y):
                if isinstance(y, tuple) and y[0] == '(' and y[1] and str(y[1][0]) in ('clojure.core/unquote', 'clojure.core/unquote-splicing'):
                    for z in y[1][1:]: free(z, loc, acc)
                elif isinstance(y, tuple) and y[0] in '([{':
                    for z in y[1]: uq(z)
            for y in it[1:]: uq(y)
            return
        if h in FN:
            rest = it[1:]
            if rest and isinstance(rest[0], Sym): loc = loc | {str(rest[0])}; rest = rest[1:]
            arities = [rest] if rest and isinstance(rest[0], tuple) and rest[0][0] == '[' else [a[1] for a in rest if isinstance(a, tuple) and a[0] == '(']
            for ar in arities:
                if not ar: continue
                l2 = loc | syms_in(ar[0])
                for b in ar[1:]: free(b, l2, acc)
            return
        if h in LET and len(it) > 1 and isinstance(it[1], tuple) and it[1][0] == '[':
            bs = it[1][1]; l2 = set(loc)
            for k in range(0, len(bs) - 1, 2):
                free(bs[k + 1], l2, acc); l2 |= syms_in(bs[k])
            for b in it[2:]: free(b, l2, acc)
            return
        if h == 'letfn' and len(it) > 1:
            l2 = loc | {str(g[1][0]) for g in it[1][1] if isinstance(g, tuple) and g[1]}
            for g in it[1][1]: free(('(', [Sym('fn')] + g[1][1:]), l2, acc)
            for b in it[2:]: free(b, l2, acc)
            return
        if h == 'catch' and len(it) > 2:
            for b in it[3:]: free(b, loc | {str(it[2])}, acc)
            return
    for y in it: free(y, loc, acc)
def defname(f):
    if isinstance(f, tuple) and f[0] == '(' and f[1] and isinstance(f[1][0], Sym):
        h = str(f[1][0])
        if h in ('def', 'defmacro', 'defonce') and len(f[1]) > 1 and isinstance(f[1][1], Sym): return str(f[1][1])
        if h == 'do':
            for g in f[1][1:]:
                d = defname(g)
                if d: return d
    return None
defat = {}
for k, f in enumerate(fs[1:], 1):
    d = defname(f)
    if d and d not in defat: defat[d] = k
bad = {}
for k, f in enumerate(fs[1:], 1):
    acc = set(); free(f, set(), acc); d = defname(f)
    for sname in acc:
        if sname in excl and sname not in avail and sname != d and (sname not in defat or defat[sname] > k) and sname not in bad: bad[sname] = (k, defat.get(sname))
print(f"FWDREF {want}: forms {len(fs) - 1} excluded {len(excl)} use-before-def {len(bad)}")
for sname, (k, d) in sorted(bad.items(), key=lambda kv: kv[1][0]):
    print(f"  {sname:26} first-use form {k:4}  def {d}  in {defname(fs[k]) or '(top-level)'}")
