#!/usr/bin/env python3
"""c-speed U2.1 mint preflight: the hazards a per-form, file-order serial mint (and the link after it) meets that THE
SESSION (a dev image already holding every form) hides.
  1. FORWARD-NEW   a form uses a name NEW since <base> that is defined later in the file and not declared before it
                   (the serial session resolves names against the installed pair's core: a new name is unknown there)
  2. FORWARD-ARITY a form calls, ahead of its definition, a defn whose arities changed since <base> (it would resolve against
                   the installed pair's old arities)
  3. DELETED-REF   a name defined at <base> and gone at HEAD still appears (whole word) in a .vs file under vs/src or
                   vs/test (or vs/bench programs the tests compile)
  4. DUP-DEF       a name defined twice in one file at HEAD (the second silently wins in a session)
  5. FORWARD-UNDECLARED a form changed since <base> uses any later-defined name it does not declare first
usage: preflight.py <repo> <base-commit> <file.vs relative to vs/src/vs>..."""
import os, re, subprocess, sys

DELIM = set('()[]{}"; \t\r\n,')

def forms(text):
    """Top-level forms: (start offset, end offset, list of symbol tokens with offsets)."""
    i, n, out = 0, len(text), []
    depth, start, toks = 0, None, []
    while i < n:
        c = text[i]
        if c == ';':
            j = text.find('\n', i); i = n if j < 0 else j + 1; continue
        if c in ' \t\r\n,': i += 1; continue
        if c == '"' or (c == '#' and i + 1 < n and text[i + 1] == '"'):
            i += 2 if c == '#' else 1
            while i < n and text[i] != '"':
                i += 2 if text[i] == '\\' else 1
            i += 1; continue
        if c == '\\':                                  # a char literal: \x, \( , \newline, A
            j = i + 2
            while j < n and text[j] not in DELIM: j += 1
            i = j; continue
        if c in '([{' or (c == '#' and i + 1 < n and text[i + 1] in '({'):
            if c == '#': i += 1
            if depth == 0: start, toks = i, []
            depth += 1; i += 1; continue
        if c in ')]}':
            depth -= 1; i += 1
            if depth == 0 and start is not None: out.append((start, i, toks)); start = None
            continue
        if c in "'`~@^#":
            i += 1
            if c == '~' and i < n and text[i] == '@': i += 1
            if c == '#' and i < n and text[i] == '_': i += 1
            continue
        j = i
        while j < n and text[j] not in DELIM: j += 1
        if depth > 0: toks.append((text[i:j], i))
        i = j
    return out

DEF_HEADS = {'defn', 'defn-', 'def', 'defmacro', 'defonce', 'definline'}

def defs_of(text):
    """name -> list of (form index, arity signature), declares -> {name: first form index}."""
    fs = forms(text)
    defs, decl = {}, {}
    for k, (s, e, toks) in enumerate(fs):
        if not toks: continue
        head = toks[0][0]
        if head == 'declare':
            for t, _ in toks[1:]: decl.setdefault(t, k)
            continue
        if head in DEF_HEADS and len(toks) > 1:
            name = toks[1][0]
            if name.startswith('^'): continue
            defs.setdefault(name, []).append((k, arities(text, s, e) if head != 'def' else None))
    return fs, defs, decl

def arities(text, s, e):
    """The param-vector counts of a defn form (rough: each '[' that opens an arity at depth 1 or 2-after-'(' )."""
    body = text[s:e]
    sig = []
    # single arity: the first top-level vector after the name; multi: each list at depth 1 starting with a vector
    depth, i, n = 0, 0, len(body)
    seen_name = False
    while i < n:
        c = body[i]
        if c == ';':
            j = body.find('\n', i); i = n if j < 0 else j + 1; continue
        if c == '"':
            i += 1
            while i < n and body[i] != '"': i += 2 if body[i] == '\\' else 1
            i += 1; continue
        if c == '\\': i += 2; continue
        if c in '([{':
            depth += 1
            if c == '[' and depth == 2:
                return [vec_count(body, i)]
            if c == '(' and depth == 2:
                k = i + 1
                while k < n and body[k] in ' \t\n': k += 1
                if k < n and body[k] == '[': sig.append(vec_count(body, k))
            i += 1; continue
        if c in ')]}':
            depth -= 1; i += 1; continue
        i += 1
    return sig

def vec_count(body, i):
    depth, j, n, items, cur = 0, i, len(body), [], ''
    toks = []
    while j < n:
        c = body[j]
        if c in '([{': depth += 1
        elif c in ')]}':
            depth -= 1
            if depth == 0: break
        if depth == 1 and c not in '[':
            pass
        j += 1
    inner = body[i + 1:j]
    # count top-level params, treating & as variadic marker
    d, k, cnt, var, tok = 0, 0, 0, False, False
    while k < len(inner):
        c = inner[k]
        if c in '([{':
            if d == 0: cnt += 1
            d += 1
        elif c in ')]}': d -= 1
        elif d == 0 and c not in ' \t\n,':
            m = re.match(r'[^\s,\[\]\(\)\{\}]+', inner[k:])
            t = m.group(0)
            if t == '&': var = True
            elif not t.startswith('^'): cnt += 1
            k += len(t); continue
        k += 1
    return ('%d+' % (cnt - 1)) if var else str(cnt)

def main():
    repo, base, files = sys.argv[1], sys.argv[2], sys.argv[3:]
    bad = 0
    deleted_all = set()
    for f in files:
        path = os.path.join(repo, 'vs/src/vs', f)
        head = open(path, encoding='utf-8').read()
        old = subprocess.run(['git', '-C', repo, 'show', '%s:vs/src/vs/%s' % (base, f)], capture_output=True, text=True).stdout
        fs, hdefs, hdecl = defs_of(head)
        ofs, odefs, _ = defs_of(old)
        otext = {}
        for s1, e1, t1 in ofs:
            if len(t1) > 1 and t1[0][0] in DEF_HEADS: otext.setdefault(t1[1][0], old[s1:e1])
        new = set(hdefs) - set(odefs)
        changed = {n for n in set(hdefs) & set(odefs)
                   if sorted(map(str, hdefs[n][0][1] or [])) != sorted(map(str, odefs[n][0][1] or []))}
        deleted = set(odefs) - set(hdefs)
        deleted_all |= {(f, n) for n in deleted}
        print('FILE %s: forms %d · defs %d · new %d · arity-changed %d · deleted %d' % (f, len(fs), len(hdefs), len(new), len(changed), len(deleted)))
        for n in sorted(changed):
            print('  ARITY %s %s -> %s' % (n, odefs[n][0][1], hdefs[n][0][1]))
        for n, lst in hdefs.items():
            if len(lst) > 1:
                bad += 1; print('  DUP-DEF %s at forms %s' % (n, [k for k, _ in lst]))
        for k, (s0, e0, toks) in enumerate(fs):
            if toks and toks[0][0] == 'declare': continue
            me = toks[1][0] if len(toks) > 1 and toks[0][0] in DEF_HEADS else None
            for t, off in toks:
                name = t[len('vs.core/'):] if t.startswith('vs.core/') else t
                if name == me or name not in hdefs: continue
                dk = hdefs[name][0][0]
                if dk <= k: continue
                if hdecl.get(name, 10 ** 9) < k: continue
                if name in new:
                    bad += 1; print('  FORWARD-NEW %s (form %d, line %d) uses %s (defined at form %d, line %d)'
                                    % (me, k, head.count('\n', 0, off) + 1, name, dk, head.count('\n', 0, fs[dk][0]) + 1))
                elif name in changed:
                    bad += 1; print('  FORWARD-ARITY %s (form %d, line %d) uses %s (arities %s -> %s, defined at form %d)'
                                    % (me, k, head.count('\n', 0, off) + 1, name, odefs[name][0][1], hdefs[name][0][1], dk))
                elif me is not None and otext.get(me) != head[s0:e0]:
                    # a form changed since <base> naming a later definition it does not declare first: the serial session
                    # does not always resolve it through the installed pair (MEASURED 2026-11-07: prog-h-print1, an
                    # existing name, 'Unable to resolve symbol' in prog-h-print-reduced)
                    bad += 1; print('  FORWARD-UNDECLARED %s (form %d, line %d) uses %s (defined at form %d, line %d)'
                                    % (me, k, head.count('\n', 0, off) + 1, name, dk, head.count('\n', 0, fs[dk][0]) + 1))
    # deleted names, whole word, across the .vs tree the build and the tests read
    roots = [os.path.join(repo, 'vs/src'), os.path.join(repo, 'vs/test'), os.path.join(repo, 'vs/bench/1brc'), os.path.join(repo, 'vs/bench/xf')]
    texts = {}
    for r in roots:
        for dp, _, fns in os.walk(r):
            for fn in fns:
                if fn.endswith('.vs'):
                    p = os.path.join(dp, fn)
                    try: texts[p] = open(p, encoding='utf-8', errors='replace').read()
                    except OSError: pass
    for f, n in sorted(deleted_all):
        rx = re.compile(r'(?<![\w\-\*\?!<>=+.])' + re.escape(n) + r'(?![\w\-\*\?!<>=+])')
        hits = []
        for p, t in texts.items():
            for m in rx.finditer(t):
                ln = t.count('\n', 0, m.start()) + 1
                line = t.splitlines()[ln - 1]
                if ';' in line[:m.start() - t.rfind('\n', 0, m.start()) - 1]: continue
                hits.append('%s:%d' % (os.path.relpath(p, repo), ln))
        if hits:
            bad += 1; print('  DELETED-REF %s (deleted from %s) still at %s' % (n, f, ' '.join(hits[:8]) + (' …+%d' % (len(hits) - 8) if len(hits) > 8 else '')))
    print('PREFLIGHT: %d finding(s)' % bad)
    return 1 if bad else 0

if __name__ == '__main__':
    sys.exit(main())
