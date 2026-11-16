#!/usr/bin/env python3
"""cut.py <test.vs> <out.vs> <deftest-name>… — a copy of a clojure.test file without the named deftests (top-level forms),
for a run on a pair where those tests trap. Tooling for a pre-build check, not product code."""
import sys
src, out, drop = sys.argv[1], sys.argv[2], set(sys.argv[3:])
t = open(src, encoding="utf-8").read()
forms, i, n, depth, start, instr, esc, incomment = [], 0, len(t), 0, None, False, False, False
while i < n:
    c = t[i]
    if incomment:
        if c == "\n": incomment = False
    elif instr:
        if esc: esc = False
        elif c == "\\": esc = True
        elif c == '"': instr = False
    elif c == ";": incomment = True
    elif c == '"': instr = True
    elif c == "\\": i += 1
    elif c in "([{":
        if depth == 0: start = i
        depth += 1
    elif c in ")]}":
        depth -= 1
        if depth == 0: forms.append((start, i + 1))
    i += 1
res, last, cut = [], 0, []
for a, b in forms:
    head = t[a:b].split(None, 2)
    if head[0] == "(deftest" and head[1] in drop:
        res.append(t[last:a]); last = b; cut.append(head[1])
res.append(t[last:])
open(out, "w", encoding="utf-8").write("".join(res))
print("cut", len(cut), "of", len(drop), ":", " ".join(cut))
