#!/usr/bin/env python3
"""apply_loopcall.py <vs-root> — splice the LOOPCALL fix (lanes/LOOPCALL/DIAGNOSIS.md §5)
into a pair-6 tree's src/vs/jit_wasm.vs and src/vs/wasm/backend.vs.

THE LAND-TOGETHER RULE: the typing fragments (1: w5-rung-call-mt, 2: w5-rung-mt-static —
admit ops 1-3 at argc 1) and the emit fragments (3: w5-emit-rung-neg + its dispatch guard,
4: d-rung-neg + its dispatch guard) land together or not at all. With typing alone landed,
w5-emit-rung-fold at argc 1 emits the operand alone and (- x) silently compiles to x.
This script computes every splice in memory and writes NOTHING unless all six anchors
verify (each exactly once, old or new form); only then are both files written.

Idempotent (fermi pattern): a splice already in its new form is left alone and reported
'same'. Prints each file's sha256 before and after.
"""
import hashlib, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
root = sys.argv[1]


def sha(b): return hashlib.sha256(b).hexdigest()[:16]


def frag(name): return open(os.path.join(HERE, "fragments", name)).read()


def splice(text, old, new, what):
    """Replace the unique old form with new; no-op if new is already uniquely present.
    Fragments 3b/4b have new = guard + old (the old line survives inside the new form),
    so 'already applied' there reads: new present once and the ONLY old occurrence is
    the one inside it. A second free-standing old is corruption, not idempotency."""
    if text.count(new) == 1:
        if old in new:
            if text.count(old) == 1:
                return text
        elif text.count(old) == 0:
            return text
    n = text.count(old)
    if n != 1:
        sys.exit(f"ANCHOR {what}: {n} occurrences of the old form (want 1), "
                 f"{text.count(new)} of the new form — nothing written")
    if text.count(new) != 0:
        sys.exit(f"ANCHOR {what}: new form partially present beside the old — nothing written")
    return text.replace(old, new)


def insert_before(text, anchor, payload, marker, what):
    """Insert payload once, immediately before the unique anchor."""
    if text.count(marker) == 1:
        return text
    if text.count(marker) > 1:
        sys.exit(f"ANCHOR {what}: fragment marker present {text.count(marker)} times — nothing written")
    n = text.count(anchor)
    if n != 1:
        sys.exit(f"ANCHOR {what}: {n} occurrences of the insert anchor (want 1) — nothing written")
    i = text.index(anchor)
    return text[:i] + payload + "\n" + text[i:]


# ── jit_wasm.vs ──────────────────────────────────────────────────────────────
p = os.path.join(root, "src/vs/jit_wasm.vs"); j0 = open(p).read(); j = j0

# fragment 1 — typing, w5-rung-call-mt: ops 1-3 admitted at argc >= 1
j = splice(j,
           "(and (>= op 1) (<= op 3)) (if (>= argc 2) (w5-rung-fold-mt node argc env) -1)",
           "(and (>= op 1) (<= op 3)) (if (>= argc 1) (w5-rung-fold-mt node argc env) -1)",
           "jit fragment 1 (w5-rung-call-mt argc gate)")

# fragment 2 — typing, static twin w5-rung-mt-static: same gate, two-line anchor
j = splice(j,
           "(and (>= op 1) (<= op 3))\n                              (if (>= argc 2)",
           "(and (>= op 1) (<= op 3))\n                              (if (>= argc 1)",
           "jit fragment 2 (w5-rung-mt-static argc gate)")

# fragment 3a — the unary emit arm, beside w5-emit-rung-step (mint order: the caller
# w5-emit-rung-call stands below both)
j = insert_before(j, "(defn w5-emit-rung-step [mb node env op]",
                  frag("jit_rung_neg.vs").rstrip("\n"),
                  "(defn w5-emit-rung-neg [mb node env]", "jit fragment 3a (w5-emit-rung-neg defn)")

# fragment 3b — the dispatch guard: op 2 at argc 1 must NOT reach w5-emit-rung-fold
j = splice(j,
           "      (and (>= op 1) (<= op 3)) (w5-emit-rung-fold mb node env op)",
           "      (and (= op 2) (= (ir-call-argc node) 1)) (w5-emit-rung-neg mb node env)\n"
           "      (and (>= op 1) (<= op 3)) (w5-emit-rung-fold mb node env op)",
           "jit fragment 3b (w5-emit-rung-call neg guard)")

# ── wasm/backend.vs ──────────────────────────────────────────────────────────
p2 = os.path.join(root, "src/vs/wasm/backend.vs"); b0 = open(p2).read(); b = b0

# fragment 4a — the DSL twin's unary arm, beside d-rung-step (d-rung-call stands below)
b = insert_before(b, "(defn d-rung-step",
                  frag("backend_rung_neg.vs").rstrip("\n"),
                  "(defn d-rung-neg", "backend fragment 4a (d-rung-neg defn)")

# fragment 4b — the DSL dispatch guard
b = splice(b,
           "      (and (>= op 1) (<= op 3)) (d-rung-fold cx node env op)",
           "      (and (= op 2) (= (jw/ir-call-argc node) 1)) (d-rung-neg cx node env)\n"
           "      (and (>= op 1) (<= op 3)) (d-rung-fold cx node env op)",
           "backend fragment 4b (d-rung-call neg guard)")

# land-together, verified in the spliced text before any write: typing AND emit, both files
if "(>= argc 1) (w5-rung-fold-mt node argc env)" not in j or "(defn w5-emit-rung-neg" not in j:
    sys.exit("LAND-TOGETHER: jit typing/emit pair incomplete in the spliced text — nothing written")
if "(defn d-rung-neg" not in b or "(d-rung-neg cx node env)" not in b:
    sys.exit("LAND-TOGETHER: backend emit pair incomplete in the spliced text — nothing written")

for pth, old, new in ((p, j0, j), (p2, b0, b)):
    if old != new:
        open(pth, "w").write(new)
    print(f"{os.path.relpath(pth, root)}: {sha(old.encode())} -> {sha(new.encode())} "
          f"({'changed' if old != new else 'same'}, {len(new) - len(old):+d} B)")
