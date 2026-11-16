#!/usr/bin/env python3
"""cljsel.py — the text ValueScript's compile-time reader keeps of a .cljc file: every reader conditional replaced by the
branch of the FIRST feature among the given ones that it names (VS: clj, default — src/vs/reader.vs rc-feature? /
vs-cond-select, docs/semantics.md §reader conditionals), `#?@` spliced, `#_` forms and comments dropped.

  cljsel.py select <file> [features]      the selected text on stdout (features comma-separated, default clj,default)
  cljsel.py census <eve-tree> <file>...   a JVM-vocabulary census of the selected text of each file (markdown rows)

A static reading, for counting what the compiler will meet; the compiler is the authority."""
import re, sys, os

WS = ' \t\n\r,'
def skip_ws(s, i):
    n = len(s)
    while i < n:
        c = s[i]
        if c in WS: i += 1
        elif c == ';':
            while i < n and s[i] != '\n': i += 1
        else: break
    return i

def read_form(s, i, feats):
    """read one form at i (after whitespace); return (text-or-None, next-i). None: nothing kept (a discard, an unselected #?)"""
    i = skip_ws(s, i)
    n = len(s)
    if i >= n: return (None, i)
    c = s[i]
    if c == '"':
        j = i + 1
        while j < n:
            if s[j] == '\\': j += 2; continue
            if s[j] == '"': break
            j += 1
        return (s[i:j+1], j + 1)
    if c == '\\':
        m = re.match(r'\\(newline|space|tab|return|backspace|formfeed|u[0-9a-fA-F]{4}|o[0-7]{1,3}|.)', s[i:], re.S)
        return (m.group(0), i + len(m.group(0)))
    if c in '([{':
        close = {'(': ')', '[': ']', '{': '}'}[c]
        out = [c]; j = i + 1; first = True
        while True:
            j = skip_ws(s, j)
            if j >= n: raise ValueError('unclosed %s at %d' % (c, i))
            if s[j] == close: j += 1; break
            t, j = read_form(s, j, feats)
            if t is not None and t != '':
                if not first: out.append(' ')
                out.append(t); first = False
        out.append(close)
        return (''.join(out), j)
    if c in ')]}': raise ValueError('stray %s at %d' % (c, i))
    if c in "'`@~^":
        if c == '~' and i + 1 < n and s[i+1] == '@':
            t, j = read_form(s, i + 2, feats); return ('~@' + (t or ''), j)
        if c == '^':
            m, j = read_form(s, i + 1, feats)
            t, j = read_form(s, j, feats)
            return ('^' + (m or '') + ' ' + (t or ''), j)
        t, j = read_form(s, i + 1, feats); return (c + (t or ''), j)
    if c == '#':
        d = s[i+1] if i + 1 < n else ''
        if d == '_':
            _, j = read_form(s, i + 2, feats); return (None, j)
        if d == '?':
            splice = (i + 2 < n and s[i+2] == '@')
            j = skip_ws(s, i + (3 if splice else 2))
            if s[j] != '(': raise ValueError('reader conditional must be a list at %d' % i)
            j += 1; pairs = []
            while True:
                j = skip_ws(s, j)
                if s[j] == ')': j += 1; break
                f0 = j
                m = re.match(r':[A-Za-z0-9_\-./]+', s[j:])
                if not m: raise ValueError('feature expected at %d: %r' % (j, s[j:j+20]))
                feat = m.group(0)[1:]; j += len(m.group(0))
                # the branch form is read with the same features, but its text is only kept when selected
                k0 = skip_ws(s, j)
                t, j = read_form(s, k0, feats)
                pairs.append((feat, t))
            for feat, t in pairs:
                if feat in feats:
                    if t is None: return (None, j)
                    if splice:
                        t = t.strip()
                        if t and t[0] in '[(' : return (t[1:-1], j)
                        return (t, j)
                    return (t, j)
            return (None, j)
        if d == '"':
            j = i + 2
            while j < n:
                if s[j] == '\\': j += 2; continue
                if s[j] == '"': break
                j += 1
            return (s[i:j+1], j + 1)
        if d in '({':
            t, j = read_form(s, i + 1, feats); return ('#' + (t or ''), j)
        if d == "'":
            t, j = read_form(s, i + 2, feats); return ("#'" + (t or ''), j)
        if d == '^':
            t, j = read_form(s, i + 1, feats); return (t, j)
        # tagged literal / symbolic value (##Inf) / #:ns{}
        m = re.match(r'#[#:A-Za-z0-9_\-./]*', s[i:])
        tag = m.group(0); j = i + len(tag)
        if tag.startswith('##'):   # a symbolic value (##Inf, ##NaN): complete by itself
            return (tag, j)
        t, j = read_form(s, j, feats); return (tag + ' ' + (t or ''), j)
    m = re.match(r'[^\s,()\[\]{}";]+', s[i:])
    return (m.group(0), i + len(m.group(0)))

def select(text, feats=('clj', 'default')):
    out = []; i = 0; n = len(text)
    while True:
        i = skip_ws(text, i)
        if i >= n: break
        t, i = read_form(text, i, feats)
        if t: out.append(t)
    return out   # top-level forms

STATIC = re.compile(r'(?<![\w./$-])((?:[a-z][\w]*\.)*[A-Z][\w$]*)/([A-Za-z_][\w!?*<>=+-]*)')
CTOR = re.compile(r'\((?:new\s+)?((?:[a-z][\w]*\.)*[A-Z][\w$]*)\.(?=[\s)])|\(new\s+((?:[a-z][\w]*\.)*[A-Z][\w$]*)')
METHOD = re.compile(r'\(\.(-?[A-Za-z_][\w]*)')
FQCN = re.compile(r'(?<![\w./-])((?:java|javax|clojure\.lang|sun|jdk)\.[\w.]*[A-Z][\w$]*)')
HINT = re.compile(r'\^(?:"(\[+[A-Z](?:[\w.]+;)?)"|([A-Za-z][\w.$]*))')

def census(tree, files):
    import collections
    agg = collections.defaultdict(lambda: collections.Counter())
    per = {}
    for f in files:
        p = os.path.join(tree, f)
        forms = select(open(p, errors='replace').read())
        txt = '\n'.join(forms)
        # drop strings so docstrings do not count
        nos = re.sub(r'#?"(?:[^"\\]|\\.)*"', '""', txt, flags=re.S)
        c = collections.defaultdict(collections.Counter)
        ns = forms[0] if forms and forms[0].startswith('(ns ') else ''
        nsn = re.sub(r'"(?:[^"\\]|\\.)*"', '""', ns, flags=re.S)
        for m in re.finditer(r'\(:import((?:\s*[\[(][^\])]*[\])])+|\s+[\w.$ ]+)\)', nsn):
            for g in re.finditer(r'[\[(]\s*([\w.]+)\s+([^\])]*)[\])]', m.group(1)):
                for cls in g.group(2).split(): c['import'][g.group(1) + '.' + cls] += 1
        for m in STATIC.finditer(nos):
            c['static'][m.group(1) + '/' + m.group(2)] += 1
        for m in CTOR.finditer(nos):
            c['ctor'][(m.group(1) or m.group(2))] += 1
        for m in METHOD.finditer(nos):
            c['method']['.' + m.group(1)] += 1
        for m in FQCN.finditer(nos):
            c['fqcn'][m.group(1)] += 1
        for m in HINT.finditer(txt):
            c['hint'][m.group(1) or m.group(2)] += 1
        for w in ('defmacro', 'deftype', 'defrecord', 'defprotocol', 'definterface', 'reify', 'proxy', 'gen-class', 'extend-type',
                  'extend-protocol', 'extend', 'locking', 'requiring-resolve', 'resolve', 'ns-resolve', 'eval', 'binding', 'future',
                  'volatile!', 'set!', 'try', 'catch', 'instance?', 'satisfies?', 'aget', 'aset', 'alength', 'aclone', 'byte-array',
                  'long-array', 'int-array', 'double-array', 'object-array', 'make-array', 'into-array', 'amap', 'areduce',
                  'eve-deftype', 'eve/deftype', 'defonce', 'declare', 'letfn', 'case', 'loop', 'defn', 'defn-', 'def'):
            k = len(re.findall(r'\(' + re.escape(w) + r'(?=[\s)])', nos))
            if k: c['form'][w] = k
        per[f] = (len(forms), len(txt), c)
        for kind, cnt in c.items():
            for k, v in cnt.items(): agg[kind][k] += v
    return per, agg

if __name__ == '__main__':
    if sys.argv[1] == 'select':
        feats = tuple(sys.argv[3].split(',')) if len(sys.argv) > 3 else ('clj', 'default')
        for t in select(open(sys.argv[2], errors='replace').read(), feats): print(t); print()
    elif sys.argv[1] == 'census':
        per, agg = census(sys.argv[2], sys.argv[3:])
        for f, (nf, nb, c) in per.items():
            print(f"### {f}: {nf} top-level forms, {nb} B selected")
            for kind in ('import', 'static', 'ctor', 'fqcn', 'method', 'hint', 'form'):
                if c.get(kind):
                    print(f"- {kind}: " + ', '.join(f"`{k}`×{v}" for k, v in sorted(c[kind].items(), key=lambda kv: (-kv[1], kv[0]))))
            print()
        print("### ALL FILES")
        for kind in ('import', 'static', 'ctor', 'fqcn', 'method', 'hint', 'form'):
            if agg.get(kind):
                print(f"- {kind} ({len(agg[kind])} distinct): " + ', '.join(f"`{k}`×{v}" for k, v in sorted(agg[kind].items(), key=lambda kv: (-kv[1], kv[0]))))
