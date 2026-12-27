(ns analyzer-register-refers-test
  "An ns form's `:refer [names]` is put in the context's refers map in one build (vs.analyzer-scope/register-refers,
   nsc-add-refers!). Every source on THE DEFAULT CORE refers cohost.core's ~600 publics, and THE SESSION keeps what each
   compile allocates. MEASURED before (2026-12-21, dev image d3831ba2b7643aee-3ebfb527, `session exec`): one -map-put per
   name rebuilt the whole map each time, and ten 600-refer contexts grew the memory 1,345 -> 1,601 pages."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer-scope :as sc]))

(defn- names [n]
  (loop [i 0 l 0]
    (if (< i n) (recur (inc i) (sc/-strlist-append l (str "nm" i))) l)))

(defn- one-at-a-time [ctx nsname n]
  (loop [k 0]
    (when (< k n)
      (let [r (str "nm" k)]
        (sc/nsc-add-refer! ctx r (str nsname "/" r)))
      (recur (inc k))))
  ctx)

(deftest refers-map-equals-the-one-at-a-time-puts
  (let [l (names 600)
        a (sc/nsc-new nil)
        b (sc/nsc-new nil)]
    ;; a name the context already refers keeps its position; a refer list run twice adds nothing
    (sc/nsc-add-refer! a "nm3" "x/nm3")
    (sc/nsc-add-refer! b "nm3" "x/nm3")
    (one-at-a-time a "cohost.core" 600)
    (sc/register-refers b "cohost.core" l)
    (sc/register-refers b "cohost.core" l)
    (is (= (sc/nsc-refers-text a) (sc/nsc-refers-text b)))
    (is (= "nm3 cohost.core/nm3 nm0 cohost.core/nm0" (subs (sc/nsc-refers-text b) 0 39)))
    (let [c (sc/nsc-new nil)]
      (sc/register-refers c "cohost.core" 0)
      (is (= "" (sc/nsc-refers-text c))))))

(deftest ten-six-hundred-refer-contexts-take-one-build-each
  (let [l (names 600)
        p0 (vs.core/rt-memory-pages)]
    (loop [j 0]
      (when (< j 10)
        (sc/register-refers (sc/nsc-new nil) "cohost.core" l)
        (recur (inc j))))
    (is (<= (- (vs.core/rt-memory-pages) p0) 64))))
