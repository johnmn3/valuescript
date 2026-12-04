;; declare_value_ref.vs — EM4's seed (2026-10-18 ET): one namespace's (declare seq) breaks clojure.core's seq passed AS
;; A VALUE in every other namespace of the program. A direct (seq …) call is right; the value throws
;; NullPointerException (an unbound var's nil called, by the look of it). Without the declare (a plain defn seq in
;; the library) the value is right. Found as eve.core's (declare seq) breaking the kernel's own trace in EM4's
;; in-program differential (impl-host holds seq as a value).
;;   VS_CLJ_ROOTS=declare_value_ref vs compile declare_value_ref.vs -o d.wasm && wasmtime run -W threads=y \
;;     -W shared-memory=y -W exceptions=y d.wasm
;;   this base's builder: :value [:threw "...NullPointerException..."] · :direct (1 2) · :lib [:declares-seq 3]
;;   Clojure 1.12 (JVM): :value (1 2) · :direct (1 2) · :lib [:declares-seq 3]
;; Root cause (EM4 held half, 2026-10-20 ET): the analyzer reads a clojure.core name BARE; the declare's `(def seq)`
;; registers em4.declares-seq/seq as a nil VALUE row (the defn is a linked fn, which never rewrites it); the bare read
;; missed the registry and vars.vs vr-get-tail answered that row by its tail. Post-Branch-A builder 4fdc2474: still
;; :value [:threw …NullPointerException…]. Fixed in the kernel (vr-get-tail answers only a language namespace's row):
;; declare_value_ref/rows_direct_tail.py; this program reads (1 2) on the first builder that carries it.
(ns em4.declare-value-ref
  (:require [em4.declares-seq]))

(def f {:seq seq})
(println :value (try ((f :seq) [1 2]) (catch Exception x [:threw (pr-str x)])))
(println :direct (seq [1 2]))
(println :lib (em4.declares-seq/seq 3))
