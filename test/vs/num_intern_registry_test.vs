(ns num-intern-registry-test
  "R24 (model migration, Act 6 lane claude/mm-a6-r24) — the number intern table
   (program_runtime.vs $nintern: the one block of a number a collection key holds) is an atom's
   value and every insert is a swap: two workers building maps keyed by collections holding
   numbers concurrently must lose no key and split no number — an equal key built apart finds
   its entry, the read-back keys share the one interned number blocks, and 0.0 / -0.0 are one
   key, as `=` reads them. Run on the mesh: vs mesh vs/test/vs/num_intern_registry_test.vs --workers 2"
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

(defn- nk [tag i]
  ;; a composite key holding three kinds of interned number: a double, a long, a bigint
  [tag (double i) (* 1000000007 i) (+ 123456789012345678901234567890N i)])

(defn- build [tag n]
  (let [ks (mapv (fn [i] (nk tag i)) (range n))]
    [(zipmap ks ks) ks]))

(def shared-keys (mapv (fn [i] (nk "shared" i)) (range 64)))

(deftest r24-two-workers-lose-no-number-interning
  (testing "2 workers intern numbers through composite keys concurrently; nothing is lost or split"
    (let [f1 (thread-future (fn [] (build "w1" 200)))
          f2 (thread-future (fn [] (build "w2" 200)))
          s1 (thread-future (fn [] (zipmap shared-keys shared-keys)))
          s2 (thread-future (fn [] (zipmap shared-keys shared-keys)))
          [m1 k1] (thread-join f1)
          [m2 k2] (thread-join f2)
          x (thread-join s1)
          y (thread-join s2)]
      ;; every key finds its own entry again
      (is (every? (fn [k] (= k (get m1 k))) k1))
      (is (every? (fn [k] (= k (get m2 k))) k2))
      ;; an equal key built apart finds the entry too (the intern canonicalizes by value)
      (is (every? (fn [i] (= (nk "w1" i) (get m1 (nk "w1" i)))) (range 200)))
      (is (= 200 (count m1)))
      (is (= 200 (count m2)))
      ;; shared keys: the read-back keys hold the ONE interned blocks — the double and the
      ;; bigint limbs are identical across the two workers' maps
      (is (every? true? (map (fn [a b] (and (identical? (nth a 1) (nth b 1))
                                            (identical? (nth a 3) (nth b 3))))
                             (sort-by (fn [k] (nth k 1)) (keys x))
                             (sort-by (fn [k] (nth k 1)) (keys y)))))
      ;; -0.0 and 0.0 intern as one number (as `=` reads them): one entry, found by either
      ;; (a map LITERAL holding both throws Duplicate key — the two keys are one key)
      (is (= 1 (count (assoc {[0.0] :zero} [-0.0] :zero))))
      (is (= :zero (get {[0.0] :zero} [-0.0]))))))
