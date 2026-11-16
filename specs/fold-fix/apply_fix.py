#!/usr/bin/env python3
"""apply_fix.py <vs-root> — splice the fold-walk fix into a tree's analyzer.vs / macros.vs / core.vs.

Idempotent: each splice is located by its anchors in the CURRENT text (the old region or the already-spliced one) and
replaced whole from the fragment files beside this script; an anchor that is missing or ambiguous stops the run before
anything is written. Prints each file's sha256 before and after.
"""
import hashlib, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
root = sys.argv[1]


def sha(b): return hashlib.sha256(b).hexdigest()[:16]


def one(text, needle, what):
    n = text.count(needle)
    if n != 1:
        sys.exit(f"ANCHOR {what}: {n} occurrences of {needle[:70]!r} (want 1)")
    return text.index(needle)


def frag(name): return open(os.path.join(HERE, name)).read()


out = {}

# analyzer.vs: the F6 DIRECT region, up to agg-walk-top; and agg-walk-top's call of f6-direct-top
p = os.path.join(root, "src/vs/analyzer.vs"); a0 = open(p).read(); a = a0
s = one(a, ";; ── F6 DIRECT — the compiler finds the fold by walking the form ──\n", "analyzer start")
e = one(a, "(defn agg-walk-top [form ns]\n", "analyzer end")
assert s < e
a = a[:s] + frag("analyzer_f6.vs") + a[e:]
old_call = 'wd (f6-direct-top form w (str (vs.analyzer-scope/nsc-name ns) "/"))'
new_call = 'wd (f6-direct-top form w ns)'
if a.count(new_call) == 0:
    one(a, old_call, "agg-walk-top call"); a = a.replace(old_call, new_call)
one(a, new_call, "agg-walk-top new call")
# agg-note-def!: the walk's own rewritten form of the def it is walking is not a second definition
guard = frag("analyzer_note_guard.vs")
if a.count("THE WALK'S OWN REWRITE IS NOT A SECOND DEFINITION") == 0:
    anchor = "                  (= (str (form-nth old 1)) (str form)) nil\n"
    i = one(a, anchor, "agg-note-def! clause")
    a = a[:i] + guard + a[i:]
one(a, "THE WALK'S OWN REWRITE IS NOT A SECOND DEFINITION", "agg-note-def! guard")
out[p] = (a0, a)

# macros.vs: -agg-loop (with its header comment), up to agg-emit-site's header comment
p = os.path.join(root, "src/vs/macros.vs"); m0 = open(p).read(); m = m0
if m.count(";; THE LINE ARM (the direct fold walk's arm A', 2026-11-14)") == 1:
    s = one(m, ";; THE LINE ARM (the direct fold walk's arm A', 2026-11-14)", "macros start (spliced)")
else:
    s = one(m, ";; the P1 loop over the site's source: the WINDOW arm (O2.2, -agg-window-arm above:\n", "macros start")
e = one(m, ";; agg-emit-site: the lowered form for a recognised site. `site` is the\n", "macros end")
assert s < e
m = m[:s] + frag("macros_aggloop.vs") + "\n" + m[e:]
# macros.vs: the F6 classifier region whole (macros_f6.vs: f6-mode … f6-source-reduce-fused), ported to what this
# namespace can call — f6-hint reads a symbol's reader meta form, string? / identical? / quot / max are gone, recipes
# and spell markers are strings compared by -val-eq. (Builds 3 and 4 spliced f6-hint alone: 3 made the hint readable
# and the classifier behind it stopped every hinted compile at `X … string?`; 4 put the original back.)
fs = one(m, "(def f6-mode (atom 0))\n", "f6 region start")
fe = one(m, "(declare inferPurity)\n\n\n\n;; ── M08 · clojure.test", "f6 region end")
assert fs < fe
m = m[:fs] + frag("macros_f6.vs") + m[fe:]
# macros.vs: -f1-let-covered?'s evenness test without quot (a quot call compiled into this namespace is not served:
# `VS_F5=0 vs compile` of main's vanilla_1brc.vs stopped at `X 2 0 1505 quot` on pair 1f029f78)
old_even = "(= (* 2 (quot (vs.form-runtime/formCount bs) 2)) (vs.form-runtime/formCount bs))"
if m.count("(defn- -f1-even? [n]") == 0:
    one(m, old_even, "-f1-let-covered? quot")
    m = m.replace(old_even, "(-f1-even? (vs.form-runtime/formCount bs))")
    anchor = ";; the let family: binding inits are covered in order; a binding of the param's own name (or a\n"
    i = one(m, anchor, "-f1-let-covered? comment")
    m = m[:i] + (";; n is even — by subtraction: a quot call compiled into this namespace is not served (MEASURED 2026-11-14 on pair\n"
                 ";; 1f029f78: `VS_F5=0 vs compile` of main's vanilla_1brc.vs stopped at `X 2 0 1505 quot`, from the test this replaces)\n"
                 "(defn- -f1-even? [n]\n  (loop [k n] (if (< k 2) (-val-eq k 0) (recur (- k 2)))))\n\n") + m[i:]
one(m, "(-f1-even? (vs.form-runtime/formCount bs))", "-f1-even? use")
assert m.count("(quot ") == 0, m.count("(quot ")
# macros.vs: the names the line arm writes bare join -agg-core-shadowed?'s roster (a unit that rebinds one is refused)
old_ros = '             "persistent!" "transient" "reduce" "map" "filter" "remove" "keep"]\n'
new_ros = '             "persistent!" "transient" "reduce" "map" "filter" "remove" "keep" "long" "<" "="]\n'
if m.count(new_ros) == 0:
    one(m, old_ros, "-agg-core-shadowed? roster"); m = m.replace(old_ros, new_ros)
one(m, new_ros, "-agg-core-shadowed? roster (new)")
# macros.vs: the tier-1 helper's row as nf stage! calls then add! (macros_helper_row.vs), not the fused nine-operand call
if m.count("(defn- -agg-helper-row [ops n tab t]") == 0:
    hd = one(m, ";; the generated tier-1 helper: (defn <step>__agg [tab name t] …)", "helper comment")
    m = m[:hd] + frag("macros_helper_row.vs") + m[hd:]
    b0 = one(m, "        ;; SPEED-UNIT-2 item E: one fused add-row! call carries every field's operand (t, or the field's\n", "fused body start")
    b1 = one(m, "                             a)))]\n    (-list4 (-sym \"defn\") (-sym (str step-name \"__agg\"))", "fused body end")
    m = m[:b0] + "        body (-agg-helper-row ops n tab t)]\n    (-list4 (-sym \"defn\") (-sym (str step-name \"__agg\"))" + m[b1 + len("                             a)))]\n    (-list4 (-sym \"defn\") (-sym (str step-name \"__agg\"))"):]
one(m, "        body (-agg-helper-row ops n tab t)]\n", "helper body call")
out[p] = (m0, m)

# core.vs: the fold's line source, after line-range-first and before THE FILE RANGE
p = os.path.join(root, "src/vs/core.vs"); c0 = open(p).read(); c = c0
e = one(c, ";; ══ THE FILE RANGE + DEFERRED TEXT (W7, Landing E) ═", "core end")
if c.count(";; ══ THE FOLD'S LINE SOURCE (the direct fold walk") == 1:
    s = one(c, ";; ══ THE FOLD'S LINE SOURCE (the direct fold walk", "core start (spliced)")
else:
    s = e
assert s <= e
c = c[:s] + frag("core_fold.vs") + c[e:]
out[p] = (c0, c)

for p, (old, new) in out.items():
    if old != new:
        open(p, "w").write(new)
    print(f"{os.path.relpath(p, root)}: {sha(old.encode())} -> {sha(new.encode())} ({'changed' if old != new else 'same'}, {len(new) - len(old):+d} B)")
