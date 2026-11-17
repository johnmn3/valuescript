#!/usr/bin/env python3
"""u1_extract.py — U1's edited core forms as PROGRAM defns (gen_u1probe.py mode x).

extract(core_text) -> (forms, X): the program text of every SELECTED core form (U1's new and changed defns) and every
CARRIED one (an unchanged core form whose own body must reach a replica — prog--next reaches prog-h-lzitems), each
renamed x--<name>; inside them a call of a selected / carried name goes to its replica, a call of any other core name
(defn / def / declare of core.vs) to vs.core/<name>, which the installed pair serves; locals (fn / let / loop / letfn /
catch bindings, destructuring included) are never renamed. The runtime arms U1 adds to program_runtime cannot run
before a landing, so they are SIMULATED by program defns named in SIM (x--rt-items is $pitems with its flat arm).
A form holding a reserved runtime name (`__vs…` / `vs--…`), which a program namespace may not spell, is not carried:
its arm is exercised through the new form it calls (listed in SKIPPED). X maps each probe op to the replica it runs."""
import re

SPECIAL = {'if', 'let', 'let*', 'loop', 'loop*', 'recur', 'fn', 'fn*', 'do', 'def', 'defn', 'quote', 'and', 'or',
           'cond', 'when', 'when-not', 'if-not', 'throw', 'try', 'catch', 'finally', 'case', 'letfn', 'declare',
           'when-let', 'if-let', 'when-some', 'if-some', 'binding', '&', 'nil', 'true', 'false', 'new', 'set!', 'var',
           'condp', 'doseq', 'dotimes', '->', '->>', 'cond->', 'as->', 'some->', 'doto', 'defmacro', 'lazy-seq'}
CARRY = ['prog--next', 'prog--rest', 'prog--keys--1', 'prog--vals--1', 'prog--not-empty--1', 'prog--empty--1',
         'prog--coll?--1', 'prog--counted?--1', 'prog--conj', 'prog--update-in--3', 'prog--assoc-in--3',
         'prog-h-coll-getin', 'prog--into', 'prog--merge-with--3', 'prog--first', 'prog-h-pr-join', 'prog-h-pr-join0',
         'prog-h-pr1']
NOT_SELECTED = {'flat-map-shape'}   # its change installs the runtime hooks; the probe's map was built by the pair's
SIM = {'rt-items': 'x--rt-items', '-c2-get3': 'x---c2-get3', 'vs-first': 'x--vs-first', 'vs-pr-str': 'x--vs-pr-str'}
SIM_DEFS = r''';; the arms U1 put in forms a program may not spell (a reserved runtime name in their bodies), as written:
;; -c2-get3's struct arm, vs-first's struct arm, vs-pr-str's struct arm
(defn x---c2-get3 [c k nf] (if (vs.core/flat-map? c) (x--flat-map-get c k nf) (vs.core/-c2-get3 c k nf)))
(defn x--vs-first [c] (if (vs.core/flat-map? c) (x--flat-map-first c) (vs.core/vs-first c)))
(defn x--vs-pr-str [x] (if (vs.core/flat-map? x) (x--flat-map-pr x false) (vs.core/vs-pr-str x)))
;; the runtime arms (program_runtime, applied at the landing): $pitems, $eqv_m, $wide_of, mapq, $cnt
(defn x--rt-items [c] (if (vs.core/flat-map? c) (x--flat-map-items c) (vs.core/rt-items c)))
(defn x--sim-eq [a b] (if (vs.core/flat-map? a) (x--flat-map-equiv a b false) (if (vs.core/flat-map? b) (x--flat-map-equiv b a false) (= a b))))
(defn x--sim-hash [m] (if (vs.core/flat-map? m) (x--flat-map-hash m) (hash m)))
(defn x--sim-map? [m] (if (vs.core/flat-map? m) true (map? m)))
(defn x--sim-count [m] (if (vs.core/flat-map? m) (x--flat-map-n m) (count m)))
'''


# ── a reader that keeps offsets ───────────────────────────────────────────────────────────────────────────────────────
class Sym:
    def __init__(s, name, a, b): s.name, s.a, s.b = name, a, b
class Coll:
    def __init__(s, kind, items, a, b): s.kind, s.items, s.a, s.b = kind, items, a, b


DELIM = set('()[]{}"; \t\n\r,')


def read_all(t, i=0, end=None):
    out, n = [], (len(t) if end is None else end)
    while True:
        x, i = read1(t, i, n)
        if x is None: return out, i
        out.append(x)


def read1(t, i, n):
    while i < n:
        c = t[i]
        if c in ' \t\n\r,': i += 1
        elif c == ';':
            while i < n and t[i] != '\n': i += 1
        else: break
    if i >= n: return None, i
    c = t[i]
    if c in ')]}': return None, i
    if c in '([{' or (c == '#' and i + 1 < n and t[i + 1] in '({'):
        a = i
        kind = c if c != '#' else '#' + t[i + 1]
        i += 1 if c != '#' else 2
        items = []
        while True:
            x, i = read1(t, i, n)
            if x is None: break
            items.append(x)
        assert t[i] in ')]}', (i, t[i - 40:i + 10])
        return Coll(kind, items, a, i + 1), i + 1
    if c == '"':
        a = i; i += 1
        while t[i] != '"': i += 2 if t[i] == '\\' else 1
        return Coll('str', [], a, i + 1), i + 1
    if c == '\\':
        a = i; i += 2
        while i < n and t[i] not in DELIM: i += 1
        return Coll('char', [], a, i), i
    if c in "'`~@^":
        x, j = read1(t, i + 1, n)
        return Coll('pre', [x], i, j), j
    if c == '#' and i + 1 < n and t[i + 1] == '"':
        a = i; i += 2
        while t[i] != '"': i += 2 if t[i] == '\\' else 1
        return Coll('str', [], a, i + 1), i + 1
    a = i
    while i < n and t[i] not in DELIM: i += 1
    return Sym(t[a:i], a, i), i


def pat_syms(p, acc):
    if isinstance(p, Sym):
        if p.name not in ('&',) and not p.name.startswith(':'): acc.add(p.name)
    elif isinstance(p, Coll):
        if p.kind == '{':
            its = p.items
            for j in range(0, len(its) - 1, 2):
                k, v = its[j], its[j + 1]
                if isinstance(k, Sym) and k.name in (':keys', ':strs', ':syms') and isinstance(v, Coll):
                    for s in v.items:
                        if isinstance(s, Sym): acc.add(s.name.split('/')[-1])
                elif isinstance(k, Sym) and k.name == ':as' and isinstance(v, Sym): acc.add(v.name)
                elif isinstance(k, Sym) and k.name == ':or': pass
                else: pat_syms(k, acc)
        elif p.kind == '[':
            for s in p.items:
                if isinstance(s, Sym) and s.name == ':as': continue
                pat_syms(s, acc)
    return acc


def walk(x, scope, on_sym):
    """call on_sym(sym) for every symbol occurrence that is a reference (not a binding, not a head special form)"""
    if isinstance(x, Sym):
        if x.name not in scope: on_sym(x)
        return
    if not isinstance(x, Coll) or x.kind in ('str', 'char'): return
    if x.kind == 'pre':
        if x.items and isinstance(x.items[0], Coll) and False: pass
        # quoted forms are data: leave them
        return
    its = x.items
    if x.kind == '(' and its and isinstance(its[0], Sym):
        h = its[0].name
        if h in ('fn', 'fn*'):
            rest = its[1:]
            sc = set(scope)
            if rest and isinstance(rest[0], Sym): sc.add(rest[0].name); rest = rest[1:]
            if rest and isinstance(rest[0], Coll) and rest[0].kind == '[':
                walk_body(rest[1:], pat_syms(rest[0], sc), on_sym)
            else:
                for ar in rest:
                    if isinstance(ar, Coll) and ar.items:
                        walk_body(ar.items[1:], pat_syms(ar.items[0], set(sc)), on_sym)
            return
        if h in ('let', 'let*', 'loop', 'loop*', 'when-let', 'if-let', 'when-some', 'if-some', 'binding'):
            bv = its[1]
            sc = set(scope)
            bi = bv.items
            for j in range(0, len(bi), 2):
                if j + 1 < len(bi): walk(bi[j + 1], sc, on_sym)
                if h != 'binding': pat_syms(bi[j], sc)
            walk_body(its[2:], sc, on_sym)
            return
        if h == 'letfn':
            sc = set(scope)
            for f in its[1].items: sc.add(f.items[0].name)
            for f in its[1].items: walk(Coll('(', [Sym('fn', 0, 0)] + f.items[1:], 0, 0), sc, on_sym)
            walk_body(its[2:], sc, on_sym)
            return
        if h == 'catch':
            sc = set(scope); sc.add(its[2].name)
            walk_body(its[3:], sc, on_sym)
            return
        if h in ('quote',): return
        if h in SPECIAL:
            walk_body(its[1:], scope, on_sym)
            return
    for y in its: walk(y, scope, on_sym)


def walk_body(xs, scope, on_sym):
    for y in xs: walk(y, scope, on_sym)


def top_forms(t):
    fs, _ = read_all(t)
    return fs


def defname(f):
    if isinstance(f, Coll) and f.kind == '(' and len(f.items) > 1 and isinstance(f.items[0], Sym) \
            and f.items[0].name in ('defn', 'defn-', 'def', 'defmacro') and isinstance(f.items[1], Sym):
        return f.items[1].name
    return None


def extract(core, old_core=None, changed=None):
    fs = top_forms(core)
    defs, declared = {}, set()
    for f in fs:
        nm = defname(f)
        if nm: defs.setdefault(nm, f)
        elif isinstance(f, Coll) and f.items and isinstance(f.items[0], Sym) and f.items[0].name == 'declare':
            for s in f.items[1:]:
                if isinstance(s, Sym): declared.add(s.name)
    core_names = set(defs) | declared
    sel = [n for n in changed if n not in NOT_SELECTED] + [n for n in CARRY if n not in changed]
    skipped = []
    keep = []
    for n in sel:
        txt = core[defs[n].a:defs[n].b]
        if re.search(r'(?<![\w.-])(__vs[\w-]*|vs--[\w-]*)', txt): skipped.append(n)
        else: keep.append(n)
    ks = set(keep)
    out = [';; replicas of ' + str(len(keep)) + ' core forms; not carried (a reserved runtime name in the body): '
           + ' '.join(skipped) + '\n', '(declare ' + ' '.join('x--' + n for n in keep) + ')\n',
           '(declare x--rt-items x---c2-get3 x--vs-first x--vs-pr-str)\n']
    prefixed = set()
    for n in keep:
        f = defs[n]
        txt = core[f.a:f.b]
        reps = []
        def on_sym(s):
            nm = s.name
            if nm in SIM: reps.append((s.a, s.b, SIM[nm])); return
            if nm in ks: reps.append((s.a, s.b, 'x--' + nm)); return
            if '/' in nm or nm.startswith(':') or nm in SPECIAL: return
            if re.match(r'^[-+]?\d', nm): return
            if nm in core_names and re.match(r'^[A-Za-z_*!?<>=-][\w*!?<>=+.-]*$', nm) and not re.match(r'^[=<>+*-]+$', nm):
                prefixed.add(nm)
                reps.append((s.a, s.b, 'vs.core/' + nm))
        # the defn's own name, then its body with its params in scope (one arity, or each arity's own)
        reps.append((f.items[1].a, f.items[1].b, 'x--' + n))
        body = f.items[2:]
        if body and isinstance(body[0], Coll) and body[0].kind == 'str': body = body[1:]
        if body and isinstance(body[0], Coll) and body[0].kind == '[':
            walk_body(body[1:], pat_syms(body[0], set()), on_sym)
        else:
            for ar in body:
                if isinstance(ar, Coll) and ar.kind == '(' and ar.items:
                    walk_body(ar.items[1:], pat_syms(ar.items[0], set()), on_sym)
        s = txt
        for a, b, r in sorted(reps, key=lambda z: -z[0]):
            s = s[:a - f.a] + r + s[b - f.a:]
        out.append(s + '\n')
    out.append(SIM_DEFS)
    X = {
        'count': '[m] (x--sim-count m)', 'get': '[m k] (x---c2-get3 m k nil)', 'get3': '[m k d] (x---c2-get3 m k d)',
        'contains?': '[m k] (x--prog--contains?--2 m k)', 'find': '[m k] (x--prog--find--2 m k)',
        'seq': '[m] (x--prog--seq m)',
        'first': '[m] (x--prog--first m)',
        'next': '[m] (x--prog--next m)', 'rest': '[m] (x--prog--rest m)',
        'keys': '[m] (x--prog--keys--1 m)', 'vals': '[m] (x--prog--vals--1 m)',
        'reduce': '[f i m] (x--prog--reduce--3 f i m)', 'reduce2': '[f m] (x--prog--reduce--2 f m)',
        'reduce-kv': '[f i m] (x--prog--reduce-kv f i m)', 'empty?': '[m] (x--prog--empty?--1 m)',
        'not-empty?': '[m] (if (x--prog--not-empty--1 m) true false)', 'empty': '[m] (x--prog--empty--1 m)',
        'meta': '[m] (meta m)', 'with-meta': '[m x] (x--prog--with-meta--2 m x)', '=': '[a b] (x--sim-eq a b)',
        'hash': '[m] (x--sim-hash m)',
        'pr-str': '[m] (x--prog-h-pr-join [m] false)',
        'str': '[m] (x--prog-h-str1 m)',
        'print-str': '[m] (x--prog-h-pr-join [m] true)',
        'map?': '[m] (x--sim-map? m)', 'coll?': '[m] (x--prog--coll?--1 m)',
        'associative?': '[m] (x--prog--associative?--1 m)', 'seqable?': '[m] (x--prog--seqable?--1 m)',
        'counted?': '[m] (x--prog--counted?--1 m)', 'ifn?': '[m] (x--prog--ifn?--1 m)',
        'assoc': '[m k v] (x--prog--assoc--3 m k v)', 'dissoc': '[m k] (x--prog--dissoc--2 m k)',
        'conj': '[m x] (x--prog--conj m x)', 'merge': '[a b] (x--prog--merge--2 a b)',
        'merge-with': '[f a b] (x--prog--merge-with--3 f a b)', 'into': '[a b] (x--prog--into a b)',
        'update': '[m k f] (x--prog--update--3 m k f)', 'update-in': '[m ks f] (x--prog--update-in--3 m ks f)',
        'assoc-in': '[m ks v] (x--prog--assoc-in--3 m ks v)', 'get-in': '[m ks] (x--prog-h-coll-getin m ks nil)',
        'get-in3': '[m ks d] (x--prog-h-coll-getin m ks d)', 'transient': '[m] (x--prog--transient--1 m)',
        'select-keys': '[m ks] (x--prog--select-keys--2 m ks)',
    }
    return out, X, skipped, sorted(prefixed)
