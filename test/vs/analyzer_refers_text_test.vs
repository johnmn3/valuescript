(ns analyzer-refers-text-test
  "The refers text an ns form's load hands vs.core (vs.analyzer-scope/nsc-refers-text, analyzer.vs ns-load-form) is
   built in one pass. Every source on THE DEFAULT CORE refers cohost.core's ~600 publics, so its ns form's compile builds
   a 1,200-slot text. MEASURED before (2026-12-21, dev image d3831ba2b7643aee, `session exec`): the text grew by one
   `str` per slot and one call for 600 refers grew the memory 1,281 -> 1,601 pages; usermanager's harvest session, which
   keeps what each compile allocates, ran the 2 GiB slab out at its 131st of 144 files."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer-scope :as sc]))

(defn- ctx-with [n]
  (let [ctx (sc/nsc-new nil)]
    (loop [i 0]
      (when (< i n)
        (sc/nsc-add-refer! ctx (str "nm" i) (str "cohost.core/nm" i))
        (recur (inc i))))
    ctx))

(deftest refers-text-names-each-refer-and-its-var
  (is (= "" (sc/nsc-refers-text (sc/nsc-new nil))))
  (is (= "nm0 cohost.core/nm0" (sc/nsc-refers-text (ctx-with 1))))
  (is (= "nm0 cohost.core/nm0 nm1 cohost.core/nm1 nm2 cohost.core/nm2" (sc/nsc-refers-text (ctx-with 3)))))

(deftest refers-text-of-six-hundred-refers-is-built-in-one-pass
  (let [ctx (ctx-with 600)
        p0 (vs.core/rt-memory-pages)
        t (sc/nsc-refers-text ctx)
        p1 (vs.core/rt-memory-pages)]
    (is (= 14179 (count t)))
    (is (<= (- p1 p0) 16))))
