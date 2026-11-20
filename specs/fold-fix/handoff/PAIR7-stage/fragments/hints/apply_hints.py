#!/usr/bin/env python3
"""apply_hints.py <vs-root> — splice the HINTS lane's fragments into a pair-6 tree's
analyzer.vs / macros.vs (the fermi apply_fix.py pattern).

Idempotent: each splice is located by its anchors in the CURRENT text (the old region or
the already-spliced one) and replaced/inserted whole from the fragment files beside this
script; an anchor that is missing or ambiguous stops the run before anything is written.
Prints each file's sha256 before and after.

Splices:
  macros.vs   f6-xf-stage-spell region  -> fragments/macros_stage_spell.vs   (item 1)
  macros.vs   f6-descriptor-u inserted before f6-site-rf                     (Route U wrap)
  analyzer.vs Route U block inserted before f1-emit                          (items 2+3)
  analyzer.vs f1-emit's offer/caps/wrap bindings                             (items 2+3)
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


def frag(name): return open(os.path.join(HERE, "fragments", name)).read()


out = {}

# ── macros.vs ────────────────────────────────────────────────────────────────
p = os.path.join(root, "src/vs/macros.vs"); m0 = open(p).read(); m = m0
s = one(m, "(defn f6-xf-stage-spell [kind fn]\n", "macros spell start")
e = one(m, "(defn f6-xf-spell [kinds fns]\n", "macros spell end")
assert s < e
m = m[:s] + frag("macros_stage_spell.vs") + "\n" + m[e:]
if m.count("(defn f6-descriptor-u [rf hint]") == 0:
    i = one(m, "(defn f6-site-rf [form]\n", "macros descriptor-u insert point")
    m = m[:i] + frag("macros_descriptor_u.vs") + "\n" + m[i:]
one(m, "(defn f6-descriptor-u [rf hint]", "macros descriptor-u present")
out[p] = (m0, m)

# ── analyzer.vs ──────────────────────────────────────────────────────────────
p = os.path.join(root, "src/vs/analyzer.vs"); a0 = open(p).read(); a = a0
if a.count("(defn f6-route-u [spec locals ns orig]") == 0:
    i = one(a, "(defn f1-emit [site locals ns top orig]\n", "analyzer route-u insert point")
    a = a[:i] + frag("analyzer_route_u.vs") + "\n" + a[i:]
one(a, "(defn f6-route-u [spec locals ns orig]", "analyzer route-u present")

old_offer = """        fused (if (and (vs.macros/f6-on?) (not (reader-symbol? helper)))
                (vs.macros/f6-produce spec
                                      (make-vector (accumulator-6 mode f init (form-nth site 3) fns x))
                                      (reader-form-meta-form orig))
                nil)
        _ (if (nil? fused) nil (if (reader-symbol? f) (f6-pa-cap! f ns) nil))
"""
new_offer = """        fused (if (and (vs.macros/f6-on?) (not (reader-symbol? helper)))
                (let [u (f6-route-u spec locals ns orig)]
                  (if (nil? u)
                    (vs.macros/f6-produce spec
                                          (make-vector (accumulator-6 mode f init (form-nth site 3) fns x))
                                          (reader-form-meta-form orig))
                    u))
                nil)
        uhint (let [h (if (reader-symbol? f) (vs.macros/f6-hint f) nil)]
                (if (and (reader-symbol? h) (nil? (vs.macros/f6-combiner-op h))) h nil))
        _ (if (nil? fused) nil (do (if (reader-symbol? f) (f6-pa-cap! f ns) nil)
                                   (if (nil? uhint) nil (f6-pa-cap! uhint ns))
                                   nil))
"""
if a.count(new_offer) == 0:
    one(a, old_offer, "f1-emit offer/caps (old)")
    a = a.replace(old_offer, new_offer)
one(a, new_offer, "f1-emit offer/caps (new)")

old_wrap = """                                          (vs.macros/f6-identity-wrap (vs.macros/f6-descriptor f) fused orig)
"""
new_wrap = """                                          (vs.macros/f6-identity-wrap (if (nil? uhint) (vs.macros/f6-descriptor f) (vs.macros/f6-descriptor-u f uhint)) fused orig)
"""
if a.count(new_wrap) == 0:
    one(a, old_wrap, "f1-emit wrap (old)")
    a = a.replace(old_wrap, new_wrap)
one(a, new_wrap, "f1-emit wrap (new)")
out[p] = (a0, a)

for p, (old, new) in out.items():
    if old != new:
        open(p, "w").write(new)
    print(f"{os.path.relpath(p, root)}: {sha(old.encode())} -> {sha(new.encode())} ({'changed' if old != new else 'same'}, {len(new) - len(old):+d} B)")
