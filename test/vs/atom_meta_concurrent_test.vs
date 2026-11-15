;; Act 8 (V10, D8-1 U2): an atom's meta is written inside a swap.
(ns atom-meta-concurrent-test
  "V10 (Act 8, D8-1 U2): 2 workers each run 2,000 (alter-meta! a assoc k i) on ONE atom with distinct keys; the final
   meta map must hold all 4,000 keys. alter-meta! is a read (meta) + f + reset-meta!: outside a swap, two workers read
   one map and one assoc is lost. On `vs test` the futures share one thread; the racing leg is
   vs/wasm-threads/tests/progs/a8_v10_atom_meta_contention.vs (`vs mesh <it> --workers 2`). vs-test-timeout: 300"
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(defn a8-meta-run [a base]
  (fn [] (loop [i 0] (if (< i 2000) (do (alter-meta! a assoc (+ base i) i) (recur (inc i))) :done))))

(deftest v10-two-workers-alter-meta-one-atom
  (let [a (atom 0)
        fs [(thread-future (a8-meta-run a 0)) (thread-future (a8-meta-run a 100000))]
        rs (mapv thread-join fs)]
    (is (= [:done :done] rs))
    (testing "all 4,000 keys landed"
      (is (= 4000 (count (meta a))))
      (is (= 1999 (get (meta a) 1999)))
      (is (= 1999 (get (meta a) 101999))))
    (testing "the value is untouched by meta writes"
      (is (= 0 @a)))))
