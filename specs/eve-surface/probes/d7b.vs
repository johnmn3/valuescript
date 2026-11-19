;; D7 (EVE-IN-LANDING-PLAN §4): a named fn's SELF-REFERENCE used as a VALUE at macro time. $clolift lowers it to
;; (vs--closure "<cid>" cap…); a linked program's link rewrites the cid text to the lifted def's row, THE SESSION left
;; the text, so the closure block carried a cid no invoke chain reaches and the call threw that text (`E … clo-3f67…`).
;; eve.deftype-proto.macros/sister-eligible? hands its named recursive `syms` to mapcat: every eve/deftype stopped so.
;; JVM Clojure 1.12.0: D7b [[a b c] [1 [2 3]] a [a b c]]
(ns d7b.main)
(defmacro q []
  (list 'quote
        [((fn s [x] (if (sequential? x) (vec (mapcat s x)) [x])) '(a (b c)))
         ((fn s [x] (if (sequential? x) (mapv s x) x)) '(1 (2 3)))
         ((fn s [x] (if (sequential? x) (let [g s] (g (first x))) x)) '((a)))
         (let [k 1] ((fn s [x] (if (sequential? x) (vec (mapcat s x)) [x])) '(a (b (c)))))]))
(println "D7b" (q))
