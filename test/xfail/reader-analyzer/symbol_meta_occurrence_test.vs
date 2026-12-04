;; gaps: RAM-03 RAM-04 · constraints: L11/C6 L11/C11
(ns smo
  "RAM-03 / RAM-04, C6 + C11 -- the JVM-measured half of the L11 symbol-meta unit: a
   symbol's reader metadata is the metadata of the OCCURRENCE it was written on, so a fresh symbol of the same name carries none, and a
   `def` / `defn` copies its NAME symbol's metadata to the var. Every expectation is the JVM's (java -cp clojure-1.12.0.jar:
   spec.alpha-0.5.238.jar:core.specs.alpha-0.4.74.jar clojure.main, openjdk 21.0.12.1; `{:test 6, :pass 17, :fail 0, :error 0}` for this file as
   `run_test.clj` runs it):
     (meta 'sm-x) after `(def ^:foo sm-x 1)`                nil        ; (meta (symbol \"sm-x\")) nil
     (meta (quote ^:bar sm-x))                              {:bar true}
     ((fn ret-long [x] x) 18446744073709551616N)             18446744073709551616N   ; no conversion: the tag is the defn's
     (ret-long 18446744073709551616N) / (ret-long 7/2)       0 / 3                   ; (defn ^long ret-long [x] x)
     (:foo (meta #'sm-x)) · (some? (:tag (meta #'ret-long))) · (:arglists (meta #'ret-long))   true · true · ([x])
     (defn ^double ret-double [x] x) · (defn ^long ret-arities ([x] x) ([x y] y)) · (defn- ^long ret-private [x] x)
       (ret-double 7/2) 3.5 · [(ret-arities 7/2) (ret-arities 1 7/2)] [3 3] · (ret-private 7/2) 3
     (def ^long ret-def-fn (fn ret-def-fn [x] x)), (ret-def-fn 7/2)       7/2     ; the name's tag is the var's, the fn is plain
     (meta (quote ^:a ^:b sm-x))                            {:b true, :a true}   ; one occurrence, both marks
     (mapv meta (read-string \"[^:a rs-x ^:b rs-x rs-x]\"))   [{:a true} {:b true} nil]   ; read-string: the same rule
     a deftype whose OTHER type marks a same-named field ^:unsynchronized-mutable runs as a plain deftype.

   MEASURED before the unit (over the member link of the type-object follow-up): `(meta 'sm-x)` answered {:foo true, :bar true} (the
   reader keyed a symbol's metadata by its TEXT: program_runtime.vs `atm`/`symm`, so every `sm-x` of the read carried both marks),
   `(meta (quote ^:bar sm-x))` the same merge, and analyzer.vs num-ret-conv read a fn's `^long` through a FRESH symbol of the fn's name
   (`(reader-symbol fn-name)`), so a local `(fn ret-long [x] x)` anywhere in the program was converted too: FAIL 9 passed, 4 failed.
   The var's metadata is the def's copy of the name's (vs-def-core / def-var-meta-form read the name symbol the def form holds): a guard
   here, green before and after.

   STATE: the producer is in source (program_runtime.vs `atm`/`symm`/`symmf` key a symbol's metadata by its block's offset, the occurrence;
   analyzer.vs num-ret-conv reads the metadata of the fn form's own name symbol), proved at the port by port_direct_symbol_meta.py
   (this directory). BUILDER-BOUND on the next bake (a kernel-module port, taken by the chain's cut): FAIL on a builder carrying the old
   table, and over a member link of it; it moves to vs/test/vs with the landed builder."
  (:require [clojure.test :refer [deftest is]]))

(defn ^long ret-long [x] x)
(defn ^double ret-double [x] x)
(defn ^long ret-arities ([x] x) ([x y] y))
(defn- ^long ret-private [x] x)
(def ^long ret-def-fn (fn ret-def-fn [x] x))
(def ^:foo sm-x 1)

(deftest a-defn-names-tag-converts-that-fns-return-only
  (is (= [0 3] [(ret-long 18446744073709551616N) (ret-long 7/2)]))
  (is (= 18446744073709551616N ((fn ret-long [x] x) 18446744073709551616N)))
  (is (= 7/2 (let [f (fn ret-long [x] x)] (f 7/2)))))

(deftest a-defn-names-tag-covers-every-arity-and-every-defn-form
  (is (= 3.5 (ret-double 7/2)))
  (is (= [3 3] [(ret-arities 7/2) (ret-arities 1 7/2)]))
  (is (= 3 (ret-private 7/2)))
  ;; ^long on a def's name is the var's tag, not a return conversion: the fn the def holds is the plain one (JVM: 7/2)
  (is (= 7/2 (ret-def-fn 7/2))))

(deftest a-fresh-symbol-carries-no-metadata
  (is (nil? (meta 'sm-x)))
  (is (nil? (meta (symbol "sm-x"))))
  (is (= {:bar true} (meta (quote ^:bar sm-x))))
  (is (= {:a true :b true} (meta (quote ^:a ^:b sm-x)))))

(deftest read-string-attaches-to-the-occurrence-too
  (let [f (read-string "[^:a rs-x ^:b rs-x rs-x]")]
    (is (= [{:a true} {:b true} nil] (mapv meta f)))))

(deftest the-var-carries-its-names-metadata
  (is (true? (:foo (meta #'sm-x))))
  (is (some? (:tag (meta #'ret-long))))
  (is (= '([x]) (:arglists (meta #'ret-long)))))

(defprotocol Bump (bump [x]) (get-c [x]))
(deftype M [^:unsynchronized-mutable c] Bump (bump [_] (set! c (inc c)) c) (get-c [_] c))
(deftype N [c] Bump (bump [_] c) (get-c [_] c))

(deftest a-mutable-mark-on-one-types-field-is-that-types
  (let [m (M. 1)] (is (= [2 3 3] [(bump m) (bump m) (get-c m)])))
  (is (= [5 7] [(get-c (N. 5)) (bump (N. 7))])))
