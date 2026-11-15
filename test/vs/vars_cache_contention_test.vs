;; vars_cache_contention_test.vs — G1 V02's proof shape (D6-33): concurrent var lookups across
;; cache fills. The identity cache (vars.vs) is filled by the first compiled read of each var;
;; under the mesh, several workers' first reads land together, and every read — cached or not —
;; must answer the Var's live root. 4 workers x 500 iterations: each reads two shared vars
;; literally (the compiled reads that fill and hit the cache) and re-roots its own var each
;; iteration (a root write the cache must never stale: it names Vars, not values).
;; Run: vs mesh vs/test/vs/vars_cache_contention_test.vs --workers 4
(ns vs.test.vars-cache-contention-test
  (:require [clojure.test :refer [deftest is]]))

(def shared-a 1)
(def shared-b 2)
(def w0 0)
(def w1 0)
(def w2 0)
(def w3 0)

(deftest vars-cache-concurrent-lookups-across-fills
  (let [sums (atom [])
        worker (fn [own]
                 (let [acc (atom 0)]
                   (dotimes [i 500]
                     (alter-var-root own (fn [_] i))
                     (swap! acc + (+ shared-a shared-b)))
                   (swap! sums conj @acc)))]
    (let [f1 (future (worker #'w0))
          f2 (future (worker #'w1))
          f3 (future (worker #'w2))
          f4 (future (worker #'w3))]
      (deref f1)
      (deref f2)
      (deref f3)
      (deref f4))
    ;; every worker read the shared roots 500 times: 500 x (1 + 2) each
    (is (= [1500 1500 1500 1500] (vec (sort @sums))))
    ;; each worker's last re-root is the value its Var holds
    (is (= 499 w0))
    (is (= 499 w1))
    (is (= 499 w2))
    (is (= 499 w3))))
