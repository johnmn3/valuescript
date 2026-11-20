;; v1: the poison shape, minimal — a vs.ThreadUnsafePscr call (the fold walk's
;; lowered output names it) beside a (slurp …). Before the fix this composes
;; the whole Java prelude (interop + clojure.java.io + chain); after the fix
;; it must compose NOTHING.
(ns v1)

(defn g [lf c]
  (vs.ThreadUnsafePscr/open! 4 (vs.core/prog-h-tuple-shape 4 5) 2 16908544 0))

(def t (slurp "x.txt"))
(println t)
