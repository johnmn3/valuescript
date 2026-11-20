#!/usr/bin/env python3
# apply_pscr_rewrite.py — PSCRFIX2: supersede the out-of-order-close-traps
# deftest in vs/test/vs/pscr_agg_test.vs with the PSCRFIX2 rewrite
# (fragments/pscr_out_of_order_close_rewrite.vs).
#
# WHY: DEFECTS' staged replacement (apply_defects.py's NEW_TRAPS) asserts
# (is (thrown? Exception (close! t1))) on the new surface. Measured on pair 6
# (PSCRFIX/PSCRFIX2 probe D), close! of a non-live frame is pscr_frameof's
# HARD wasm trap (`unreachable`) — it aborts the program, so that assertion
# kills the test process instead of passing. The PSCRFIX2 rewrite keeps the
# property (frames are LIFO, C-8; the trap is pinned at program level by
# probe D) and asserts in process only what is observable there.
#
# RIDE ORDER: run AFTER apply_defects.py (which deletes
# collision-kept-separate and splices NEW_TRAPS). This applier accepts either
# predecessor text — the original old-surface deftest or NEW_TRAPS — and is
# idempotent on its own output.
#
# Usage: python3 apply_pscr_rewrite.py <repo-root>
#   (repo root = the dir containing vs/test/vs/pscr_agg_test.vs, the same
#   root convention as apply_defects.py)
import hashlib
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REL = "vs/test/vs/pscr_agg_test.vs"
MARKER = "PSCRFIX2, measured on pair 6"
OLD_COMMENT = (";; an out-of-order close traps (frames are LIFO, C-8) — port surface,\n"
               ";; reads on the assembled pair\n")


def sha(b):
    return hashlib.sha256(b).hexdigest()


def form_end(text, s):
    """End index (exclusive) of the balanced form starting at s.
    String- and comment-aware; brackets of all three kinds nest."""
    depth = 0
    i = s
    n = len(text)
    while i < n:
        c = text[i]
        if c == '"':
            i += 1
            while i < n and text[i] != '"':
                i += 2 if text[i] == "\\" else 1
            i += 1
            continue
        if c == ";":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    raise SystemExit("ABORT: unbalanced form at offset %d" % s)


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: apply_pscr_rewrite.py <repo-root>")
    root = sys.argv[1]
    p = os.path.join(root, REL)
    t = open(p).read()
    frag = open(os.path.join(HERE, "pscr_out_of_order_close_rewrite.vs")).read()
    if not frag.endswith("\n"):
        frag += "\n"

    anchor = "(deftest out-of-order-close-traps"
    if t.count(anchor) != 1:
        raise SystemExit("ABORT: %s: expected exactly 1 %r, found %d"
                         % (REL, anchor, t.count(anchor)))
    s = t.index(anchor)
    e = form_end(t, s)
    cur = t[s:e]

    if MARKER in t:
        print("%s: %s -> %s (same, already applied)" % (REL, sha(t.encode())[:12], sha(t.encode())[:12]))
        return 0

    if "16908544" in cur:
        kind = "original old-surface deftest"
    elif "thrown? Exception" in cur and "prog-h-tuple-shape" in cur:
        kind = "DEFECTS NEW_TRAPS (post-apply_defects)"
    else:
        raise SystemExit("ABORT: %s: out-of-order-close-traps is neither the "
                         "original nor NEW_TRAPS — refusing to splice" % REL)

    # extend the span over the stale 2-line comment when it sits directly above
    start = s
    if t[:s].endswith(OLD_COMMENT):
        start = s - len(OLD_COMMENT)

    new = t[:start] + frag.rstrip("\n") + t[e:]
    if new == t:
        print("%s: %s -> %s (same)" % (REL, sha(t.encode())[:12], sha(new.encode())[:12]))
        return 0
    open(p, "w").write(new)
    print("%s: %s -> %s (changed, %+d B; predecessor: %s)"
          % (REL, sha(t.encode())[:12], sha(new.encode())[:12], len(new) - len(t), kind))
    return 0


if __name__ == "__main__":
    sys.exit(main())
