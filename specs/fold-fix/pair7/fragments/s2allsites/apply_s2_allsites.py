#!/usr/bin/env python3
"""S2ALLSITES: analyzer.vs f6-pb-subst rewrites EVERY ^{:combiner} source reduce in a top-level form, not the first.

Defect (re-derived on the box 2026-11-15, pair 7 c287ac62 and pair 6K 53fdfd67 alike): f6-pb-subst's hinted branch
takes f6-find-hinted-reduce (the FIRST hinted (reduce rf init src) in the form) and f6-subst-first, so a deftest /
defn holding two hinted reduces dispatches only the first; the second runs serially (par_spawned + par_serial = 0).
fold_par_test.vs s2-hints-and-the-lattice holds four hinted reduces; its counter row reads the fourth -> FAIL (pos? 0).
Fix: walk the form once; every hinted reduce whose f6-source-reduce-fused answers is replaced (its replacement is not
descended); one that does not answer is descended (a hinted reduce may sit inside another's arguments).
Usage: apply_s2_allsites.py <vs-dir> [--reverse]. Idempotent; anchor-checked.
"""
import sys, hashlib, pathlib
OLD = """        (let [h (f6-find-hinted-reduce w)]
          (if (nil? h)
            w
            (let [out (vs.macros/f6-source-reduce-fused h)]
              (if (nil? out)
                w
                (f6-subst-first w h out)))))"""
NEW = """        (f6-subst-all-hinted w)"""
HELPER_ANCHOR = "(defn f6-pb-subst [form w]"
HELPER = """;; S2ALLSITES (2026-11-15): every hinted source reduce in the form, not the first (f6-find-hinted-reduce's
;; first-only answer left a second hinted site serial: fold_par s2 counter row, par_spawned + par_serial = 0).
;; A hinted reduce whose fused form answers is replaced and not descended; one that does not answer is descended.
;; Quote/comment subtrees are not descended (as f6-find-hinted-reduce).
(defn f6-subst-all-hinted [x]
  (cond
    (form-list? x)
    (let [h (if (> (form-count x) 0) (form-nth x 0) nil)]
      (if (and (reader-symbol? h)
               (or (= (reader-symbol-name h) "quote") (= (reader-symbol-name h) "comment")))
        x
        (let [out (if (and (f6-hinted-head? h)
                           (= (form-count x) 4)
                           (not (nil? (vs.macros/f6-hint (form-nth x 1)))))
                    (vs.macros/f6-source-reduce-fused x)
                    nil)]
          (if (nil? out)
            (make-list (loop [i 0 a (reader-accum-new)]
                         (if (< i (form-count x))
                           (recur (+ i 1) (reader-accum-push a (f6-subst-all-hinted (form-nth x i))))
                           a)))
            out))))
    (form-vector? x)
    (make-vector (loop [i 0 a (reader-accum-new)]
                   (if (< i (form-count x))
                     (recur (+ i 1) (reader-accum-push a (f6-subst-all-hinted (form-nth x i))))
                     a)))
    :else x))

"""
def main():
    vs = pathlib.Path(sys.argv[1]); rev = "--reverse" in sys.argv
    p = vs / "src/vs/analyzer.vs"; t = p.read_text(); before = hashlib.sha256(t.encode()).hexdigest()[:16]
    if not rev:
        if NEW in t and HELPER in t: print(f"src/vs/analyzer.vs: {before} (already applied)"); return
        assert t.count(OLD) == 1, "anchor OLD not found exactly once"
        assert t.count(HELPER_ANCHOR) == 1, "helper anchor not found exactly once"
        t = t.replace(OLD, NEW).replace(HELPER_ANCHOR, HELPER + HELPER_ANCHOR)
    else:
        if OLD in t and HELPER not in t: print(f"src/vs/analyzer.vs: {before} (not applied)"); return
        assert t.count(NEW) == 1 and t.count(HELPER) == 1, "applied anchors not found"
        t = t.replace(HELPER, "").replace(NEW, OLD)
    p.write_text(t); after = hashlib.sha256(t.encode()).hexdigest()[:16]
    print(f"src/vs/analyzer.vs: {before} -> {after} ({'reversed' if rev else 'S2ALLSITES applied'})")
main()
