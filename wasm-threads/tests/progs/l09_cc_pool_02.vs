(ns l09-cc-pool-02
  "L09 CC-POOL-02 (mesh leg of test/core-census/cc_pool_02_test.vs): the CORE spelling of `thread-pcalls` (no :refer of
   vs.thread's: the bare name is vs.core's prog--thread-pcalls--N / spread row, audit N7) answers an ordered vector, and
   each body ran on a pool worker (th/thread-worker? true) while the calling thread is not one. Prints `cc-pool-02: PASS`
   or `cc-pool-02: FAIL <labels>`. Run with --workers 2."
  (:require [vs.thread :as th]))
(when (zero? (th/worker-id))
  (let [bad (atom [])
        chk (fn [label ok] (when-not ok (reset! bad (conj @bad label))))]
    (thread-configure-pool {:threads ["w1" "w2"]})
    (chk "ordered" (= [1 2 3] (thread-pcalls (fn [] 1) (fn [] 2) (fn [] 3))))
    (chk "caller-not-a-worker" (false? (th/thread-worker?)))
    (let [on-worker (atom [])
          body (fn [] (let [_ (swap! on-worker conj (th/thread-worker?))] 1))]
      (thread-pcalls body body body)
      (chk "every-body-on-a-worker" (= [true true true] @on-worker)))
    (println "cc-pool-02:" (if (empty? @bad) "PASS" (str "FAIL " (pr-str @bad))))))
