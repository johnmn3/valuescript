;; j1: a genuine Java spelling — a java.io.File constructor token and a method
;; call. The prelude MUST still compose (interop + File's file) after the fix.
(ns j1)

(def f (java.io.File. "x"))
(println (.getPath f))
