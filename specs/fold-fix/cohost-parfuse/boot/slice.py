#!/usr/bin/env python3
"""slice.py — the first N top-level forms of a Clojure source file, as a file.

  python3 -I slice.py <core.clj> <N> <out.clj>     forms 0..N-1 (form 0 is the ns form)
  python3 -I slice.py <core.clj> --count            the number of top-level forms
  python3 -I slice.py <core.clj> --table            one line per form: index, line, head, name

A balanced scan: strings, regex literals, character literals, line comments,
#_ discards (kept as text, they are part of the next form's span) and the
collection delimiters. No reader macro semantics beyond that are needed to
find top-level boundaries in clojure/core.clj."""
import sys

def spans(text):
    i, n, depth, start = 0, len(text), 0, None
    out = []
    while i < n:
        c = text[i]
        if c == ';':
            j = text.find('\n', i); i = n if j < 0 else j + 1; continue
        if c == '\\':
            if start is None: start = i
            i += 2
            while i < n and (text[i].isalnum() or text[i] == '-'): i += 1
            if depth == 0: out.append((start, i)); start = None
            continue
        if c == '"' or (c == '#' and i + 1 < n and text[i+1] == '"'):
            if start is None: start = i
            i += 2 if c == '#' else 1
            while i < n and text[i] != '"':
                i += 2 if text[i] == '\\' else 1
            i += 1
            if depth == 0: out.append((start, i)); start = None
            continue
        if c in '([{':
            if start is None: start = i
            depth += 1; i += 1; continue
        if c in ')]}':
            depth -= 1; i += 1
            if depth == 0: out.append((start, i)); start = None
            continue
        if c.isspace() or c == ',':
            i += 1; continue
        if start is None: start = i
        if depth == 0:
            while i < n and not text[i].isspace() and text[i] not in '()[]{}";,': i += 1
            out.append((start, i)); start = None
            continue
        i += 1
    return out

def main():
    path, arg = sys.argv[1], sys.argv[2]
    text = open(path).read()
    sp = spans(text)
    if arg == '--count':
        print(len(sp)); return
    if arg == '--table':
        for k, (a, b) in enumerate(sp):
            line = text.count('\n', 0, a) + 1
            toks = text[a:b].replace('(', ' ').replace('[', ' ').replace('^', ' ').split()
            head = toks[0] if toks else ''
            name = toks[1] if len(toks) > 1 and head.startswith('def') else ''
            print(k, line, head, name)
        return
    n = int(arg)
    open(sys.argv[3], 'w').write(text[:sp[n-1][1]] + '\n')
    print(f"{sys.argv[3]}: forms 0..{n-1} of {len(sp)}")

main()
