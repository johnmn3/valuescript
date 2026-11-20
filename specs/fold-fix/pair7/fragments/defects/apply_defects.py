#!/usr/bin/env python3
"""apply_defects.py <vs-root> — splice the DEFECTS lane's staged test rewrites into a
tree's test files (lanes/DEFECTS/STATUS.md items 1, 2, 3a — all three verdicts TEST-WRONG,
provenance there). Test files only; nothing here is minted.

  fold_par_test.vs          deftest s1-with-redefs-runs-the-original-form
                              -> the staged s1-with-redefs-matches-the-written-form, and
                              s2's dispatch testing block -> the staged block whose counter
                              row reads spawned + serial (fold_par_test-rewrites.vs)
  agg_splice_barrier_test.vs  deftest p4-answer -> the staged both-throw form
                              (agg_splice_barrier_p4-rewrite.vs)
  pscr_agg_test.vs          deftest collision-kept-separate REMOVED (its property is not
                              expressible on the shipped port surface) and
                              out-of-order-close-traps -> the staged new-surface shape
                              (pscr_agg_test-surface-removals.md)

Form-level and anchor-checked (fermi pattern): every replacement is one balanced form
located by a unique anchor; the staged replacement forms are extracted from the staged
files beside this script at run time (one source of truth). All three files are computed
in memory first — an anchor miss anywhere writes nothing. Idempotent: a file already
carrying the rewrites is reported 'same'. Prints sha256 before/after per file.
"""
import hashlib, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
root = sys.argv[1]


def sha(b): return hashlib.sha256(b).hexdigest()[:16]


PAIRS = {'(': ')', '[': ']', '{': '}'}


def form_end(text, start):
    """Index just past the balanced form whose opening bracket is at text[start].
    String, comment and char-literal aware."""
    assert text[start] in PAIRS
    stack = [PAIRS[text[start]]]
    i, n = start + 1, len(text)
    while i < n:
        ch = text[i]
        if ch == ';':
            j = text.find('\n', i)
            i = n if j < 0 else j + 1
            continue
        if ch == '"':
            i += 1
            while i < n:
                if text[i] == '\\':
                    i += 2
                    continue
                if text[i] == '"':
                    i += 1
                    break
                i += 1
            continue
        if ch == '\\':
            i += 2
            continue
        if ch in PAIRS:
            stack.append(PAIRS[ch])
        elif ch in ')]}':
            if stack[-1] != ch:
                raise ValueError(f"unbalanced form at offset {i}")
            stack.pop()
            if not stack:
                return i + 1
        i += 1
    raise ValueError("unterminated form")


def code_starts(text, anchor):
    """Start indices of anchor occurrences that begin at a code position — not inside
    a string, a comment, or a char literal. (The staged agg rewrite quotes the old
    deftest in its header comment; that mention is not an occurrence.)"""
    out = []
    i, n = 0, len(text)
    while i < n:
        ch = text[i]
        if ch == ';':
            j = text.find('\n', i)
            i = n if j < 0 else j + 1
            continue
        if ch == '"':
            i += 1
            while i < n:
                if text[i] == '\\':
                    i += 2
                    continue
                if text[i] == '"':
                    i += 1
                    break
                i += 1
            continue
        if ch == '\\':
            i += 2
            continue
        if text.startswith(anchor, i):
            out.append(i)
        i += 1
    return out


def find_form(text, anchor, what):
    """(start, end) of the balanced form at the unique code-position anchor occurrence."""
    starts = code_starts(text, anchor)
    if len(starts) != 1:
        sys.exit(f"ANCHOR {what}: {len(starts)} code occurrences of {anchor[:60]!r} (want 1) — nothing written")
    s = starts[0]
    return s, form_end(text, s)


def extract(text, anchor, what):
    s, e = find_form(text, anchor, what)
    return text[s:e]


# the staged new-surface out-of-order-close-traps, verbatim from
# pscr_agg_test-surface-removals.md item 2 (combiner spec 0/0; open!'s shape is the
# aggregation helper's own: [nf (prog-h-tuple-shape nf 5) 2 slo shi])
NEW_TRAPS = """(deftest out-of-order-close-traps
  (let [t1 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)
        t2 (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 0 0)]
    (is (thrown? Exception (vs.ThreadUnsafePscr/close! t1))
        "closing the outer frame while the inner is open traps")
    (vs.ThreadUnsafePscr/close! t2)
    (vs.ThreadUnsafePscr/close! t1)))"""

jobs = []  # (path, old_text, new_text)


def load(rel):
    p = os.path.join(root, rel)
    return p, open(p).read()


# ── fold_par_test.vs ─────────────────────────────────────────────────────────
p, t = load("vs/test/vs/fold_par_test.vs")
staged = open(os.path.join(HERE, "fold_par_test-rewrites.vs")).read()
if "(deftest s1-with-redefs-matches-the-written-form" not in t:
    repl = extract(staged, "(deftest s1-with-redefs-matches-the-written-form", "staged s1 replacement")
    s, e = find_form(t, "(deftest s1-with-redefs-runs-the-original-form", "fold_par s1 original")
    t = t[:s] + repl + t[e:]
if "(is (pos? (+ (js/kr.par_spawned) (js/kr.par_serial))))" not in t:
    repl = extract(staged, '(testing "the site really dispatched: a plain reduce spelling dispatches',
                   "staged s2 testing block")
    s, e = find_form(t, '(testing "the site really dispatched: a plain reduce spelling spawns nothing,',
                     "fold_par s2 original block")
    t = t[:s] + repl + t[e:]
jobs.append((p, t))

# ── agg_splice_barrier_test.vs ───────────────────────────────────────────────
p, t = load("vs/test/vs/agg_splice_barrier_test.vs")
if "thrown? ClassCastException (oracle row-p4 lines-v)" not in t:
    staged = open(os.path.join(HERE, "agg_splice_barrier_p4-rewrite.vs")).read()
    repl = extract(staged, "(deftest p4-answer", "staged p4-answer")
    s, e = find_form(t, "(deftest p4-answer", "agg p4-answer original")
    t = t[:s] + repl + t[e:]
jobs.append((p, t))

# ── pscr_agg_test.vs ─────────────────────────────────────────────────────────
p, t = load("vs/test/vs/pscr_agg_test.vs")
if "(deftest collision-kept-separate" in t:
    s, e = find_form(t, "(deftest collision-kept-separate", "pscr collision-kept-separate")
    t = t[:s] + t[e:]
    if t[s:s + 2] == "\n\n":
        t = t[:s] + t[s + 1:]
if "(vs.core/prog-h-tuple-shape 4 5)" not in t:
    s, e = find_form(t, "(deftest out-of-order-close-traps", "pscr out-of-order-close-traps original")
    t = t[:s] + NEW_TRAPS + t[e:]
jobs.append((p, t))

for pth, new in jobs:
    old = open(pth).read()
    if old != new:
        open(pth, "w").write(new)
    print(f"{os.path.relpath(pth, root)}: {sha(old.encode())} -> {sha(new.encode())} "
          f"({'changed' if old != new else 'same'}, {len(new) - len(old):+d} B)")
