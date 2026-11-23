#!/usr/bin/env python3
"""formdiff.py <old.vs> <new.vs> <ns> <out.req>
Top-level forms of two versions of one source file; writes a session request file (forms separated by "\n;;;;\n",
the shape specs/fold-fix/probes/c11/ses-drive.py sends): (in-ns '<ns>), a (declare …) of every top-level def name of the
new file that is not itself sent, then every form of the new file whose text differs from the old file's form of that
name (or that is new), in file order. Prints the changed names on stderr."""
import re, sys

def forms(t):
    out, i, n = [], 0, len(t)
    depth, start = 0, None
    while i < n:
        c = t[i]
        if c == ';':
            while i < n and t[i] != '\n': i += 1
            continue
        if c == '\\':                      # a char literal: \x, \newline, \( …
            i += 2
            while i < n and t[i].isalnum(): i += 1
            continue
        if c == '"':
            i += 1
            while i < n and t[i] != '"':
                i += 2 if t[i] == '\\' else 1
            i += 1
            continue
        if c in '([{':
            if depth == 0: start = i
            depth += 1
        elif c in ')]}':
            depth -= 1
            if depth == 0 and start is not None:
                out.append(t[start:i + 1]); start = None
        i += 1
    return out

HEAD = re.compile(r'^\((?:defn-?|def|defmacro|declare|defonce|defmulti|defmethod|defprotocol|defrecord|deftype)\s+(?:\^\S+\s+)?([^\s\[\]()]+)')
def name_of(f):
    m = HEAD.match(f)
    return m.group(1) if m else None

old_t, new_t = open(sys.argv[1]).read(), open(sys.argv[2]).read()
ns, out = sys.argv[3], sys.argv[4]
old = {}
for f in forms(old_t):
    k = name_of(f)
    if k: old.setdefault(k, []).append(f)
send, names = [], []
for f in forms(new_t):
    k = name_of(f)
    if k is None or f.startswith('(ns ') or f.startswith('(declare '): continue
    names.append(k)
    if f not in old.get(k, []):
        send.append((k, f))
sent = {k for k, _ in send}
decl = sorted({k for k in names if k not in sent})
with open(out, 'w') as o:
    nsf = [f for f in forms(new_t) if f.startswith('(ns ')]
    o.write((nsf[0] if nsf else "(in-ns '%s)" % ns) + "\n;;;;\n")
    for f in forms(new_t):                 # the file's own declares (ground names, forward refs), as written
        if f.startswith('(declare '): o.write(f + '\n;;;;\n')
    for i in range(0, len(decl), 200):
        o.write('(declare ' + ' '.join(decl[i:i + 200]) + ')\n;;;;\n')
    # a declare leaves a VALUE def's Var unbound in the session (MEASURED: (declare agg-defs) then the splice's first
    # deref of agg-defs trapped `unreachable`), so every unchanged value def of the file is sent again after the declares
    for f in forms(new_t):
        k = name_of(f)
        if k and k not in sent and (f.startswith('(def ') or f.startswith('(defonce ')): o.write(f + '\n;;;;\n')
    for k, f in send:
        o.write(f + '\n;;;;\n')
print('changed %d: %s' % (len(send), ' '.join(k for k, _ in send)), file=sys.stderr)
