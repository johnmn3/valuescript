;; step_protocol_test.vs — c-speed U2.1 SP: THE STEP PROTOCOL (core.vs; the brief docs/vs-in-vs/closing-briefs/
;; c-speed-unit2-transducer-core.md §2.1, as vs/bench/runs-2026-11-06/u2/U2.1-CHANGES.md §0 item 4 corrects it). A reducing
;; fn is called at a FIXED arity (0 the init, 1 the completion, 2 a step), never through an argument pack; `reduced` is a
;; one-slot 'RDCD' frame, tested by one typekey load; the contexts are Clojure's: :transduce calls (xf rf)'s completion
;; exactly once, also after an early reduced; :reduce never calls f's 1-arity; :into puts persistent! (and the target's
;; metadata) INSIDE rf's 1-arity, so halt-when's payload passes through; :run is run!. Every expectation is JVM Clojure's
;; (u2/reviews/completion-1.md read each against core.clj; F4's partitions are lazy seqs, not vectors). Proven form by form in
;; THE SESSION over the dev image 5402ddae60e45ed8 before the probe pair (u2/u2.1/core.md, .work/core-lane/sp10).
(ns step-protocol-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest the-brief-fixtures
  (testing "F1-F3: partition-all and halt-when under transduce and into"
    (is (= [[1 2] [3]] (transduce (partition-all 2) conj [1 2 3])))
    (is (= 5 (transduce (halt-when odd?) conj [2 4 5 6])))
    (is (= [[1 2] [3]] (into [] (partition-all 2) [1 2 3]))))
  (testing "F4: reduce over the coll arity's partitions — lazy seqs, by a fn with no 1-arity"
    (is (= '[(1 2) (3)] (reduce (fn [a x] (conj a x)) [] (partition-all 2 [1 2 3]))))
    (is (false? (vector? (first (reduce (fn [a x] (conj a x)) [] (partition-all 2 [1 2 3]))))))
    (is (seq? (first (reduce (fn [a x] (conj a x)) [] (partition-all 2 [1 2 3]))))))
  (testing "F5-F7: the no-init arity"
    (is (= 0 (reduce + [])))
    (is (= 7 (reduce (fn [a b] (throw (ex-info "called" {}))) [7])))
    (let [called (atom 0)]
      (is (= 5 (reduce (fn [a b] (swap! called inc) (+ a b)) (filter odd? [2 4 5]))))
      (is (= 0 @called))))
  (testing "F8-F10: into keeps the target's metadata, and a list or sorted target takes conj"
    (is (= {:m 1} (meta (into (with-meta [] {:m 1}) (map inc) [1]))))
    (is (= [2] (into (with-meta [] {:m 1}) (map inc) [1])))
    (is (= '(3 2 1) (into '(1) (map inc) [1 2])))
    (is (= #{2 3} (into (sorted-set) (map inc) [2 1])))
    (is (sorted? (into (sorted-set) (map inc) [2 1])))))

(deftest into-completes-inside-rf
  (testing "the completion review's fixtures: halt-when's payload never meets persistent! or with-meta"
    (is (= 5 (into [] (halt-when odd?) [2 4 5 6])))
    (is (= 1 (into (with-meta [] {:m 1}) (halt-when odd?) [1])))
    (is (= 3 (into [] (halt-when odd?) [2 4 3 6])))
    (is (= [[2 4] 5] (into [] (halt-when odd? (fn [r i] [r i])) [2 4 5]))))
  (testing "editable targets fill through their transient; others conj"
    (is (= {1 1, 2 4, 3 9} (into {} (map (fn [x] [x (* x x)])) [1 2 3])))
    (is (= #{2 3} (into #{} (map inc) [1 2 2])))
    (is (= '(3 2) (into nil (map inc) [1 2])))
    (is (= {:k 2} (meta (into (with-meta {:a 1} {:k 2}) (map (fn [x] [x x])) [5]))))
    (is (= {1 1, 2 2, 3 3} (into (sorted-map) (map (fn [x] [x x])) [3 1 2])))
    (is (= [2 3 10] (into (subvec [1 2 3] 1) (map inc) [9])))))

(deftest completion-is-counted
  (let [n (atom 0)
        rf (fn ([] []) ([a] (swap! n inc) a) ([a x] (conj a x)))]
    (testing ":transduce calls (xf rf)'s completion exactly once, also after an early reduced"
      (reset! n 0) (is (= [2 3 4] (transduce (map inc) rf [] [1 2 3]))) (is (= 1 @n))
      (reset! n 0) (is (= [1] (transduce (take 1) rf [] [1 2 3]))) (is (= 1 @n))
      (reset! n 0) (is (= [[1 2] [3]] (transduce (partition-all 2) rf [] [1 2 3]))) (is (= 1 @n)))
    (testing "halt-when answers its payload without calling rf's completion"
      (reset! n 0) (is (= 3 (transduce (halt-when odd?) rf [] [2 3]))) (is (= 0 @n)))
    (testing ":reduce never calls f's 1-arity"
      (reset! n 0) (is (= [1 2 3] (reduce rf [] [1 2 3]))) (is (= 0 @n))))
  (let [n (atom 0)
        xf (fn [rf] (fn ([] (rf)) ([r] (swap! n inc) (rf r)) ([r x] (rf r x))))]
    (testing ":into runs a stage's completion exactly once"
      (reset! n 0) (is (= [1 2 3] (into [] xf [1 2 3]))) (is (= 1 @n))
      (reset! n 0) (is (= [1] (into [] (comp xf (take 1)) [1 2 3]))) (is (= 1 @n)))
    (testing "a user stage composed with a descriptor"
      (reset! n 0) (is (= [2 3 4] (transduce (comp (map inc) xf) conj [] [1 2 3]))) (is (= 1 @n)))))

(deftest a-user-fn-without-a-1-arity
  (is (= [[1 2] [3]] (reduce (fn [a x] (conj a (vec x))) [] (partition-all 2 [1 2 3]))))
  (is (= 6 (reduce (fn [a x] (+ a x)) 0 [1 2 3])))
  (is (= 9 (transduce (map inc) (completing (fn [a x] (+ a x))) 0 [1 2 3]))))

(deftest partition-all-and-halt-when-in-each-context
  (testing ":transduce"
    (is (= [[1 2] [3]] (transduce (partition-all 2) conj [] [1 2 3])))
    (is (= 3 (transduce (halt-when odd?) conj [] [2 3 4]))))
  (testing ":into"
    (is (= [[1 2] [3]] (into [] (partition-all 2) [1 2 3])))
    (is (= 3 (into [] (halt-when odd?) [2 3 4]))))
  (testing ":reduce (the coll arity's partitions)"
    (is (= '[(1 2) (3)] (reduce conj [] (partition-all 2 [1 2 3])))))
  (testing ":run"
    (let [o (atom [])]
      (is (nil? (run! (fn [p] (swap! o conj p)) (partition-all 2 [1 2 3]))))
      (is (= '[(1 2) (3)] @o)))))

(deftest the-no-init-arity-after-a-filter
  (is (= 0 (reduce + (filter odd? [2 4]))))
  (is (= 5 (reduce (fn [a b] (throw (ex-info "called" {}))) (filter odd? [2 5]))))
  (is (= 8 (reduce + (filter odd? [3 5])))))

(deftest reduced-in-every-context
  (testing "reduce: a reduced answer is its value"
    (is (= 3 (reduce (fn [a x] (if (= x 3) (reduced a) (+ a x))) 0 [1 2 3 4])))
    (is (= 1 (reduce (fn [a x] (if (= x 2) (reduced a) (+ a x))) [1 2 3])))
    (is (= :stop (reduce (fn [a x] (reduced :stop)) (list 1 2 3))))
    (is (= 0 (reduce (fn [a x] (reduced a)) (range 5))))
    (is (= 10 (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) 0 (range)))))
  (testing "transduce and into"
    (is (= [1 2] (into [] (take 2) [1 2 3])))
    (is (= 2 (transduce (map inc) (completing (fn [a x] (if (> x 2) (reduced a) (+ a x)))) 0 [1 2 3])))
    (is (= [0 1 2] (transduce (comp (mapcat (fn [x] (range))) (take 3)) conj [] [1]))))
  (testing "run! stops on a reduced"
    (let [o (atom 0)]
      (is (nil? (run! (fn [x] (swap! o inc) (when (= x 2) (reduced x))) [1 2 3])))
      (is (= 2 @o))))
  (testing "nested: reduce unwraps one level"
    (let [r (reduce (fn [a x] (reduced (reduced x))) 0 [1 2])]
      (is (reduced? r))
      (is (= 1 @r))))
  (testing "the four fns"
    (is (= 5 (unreduced 5)))
    (is (= 6 (unreduced (reduced 6))))
    (is (reduced? (ensure-reduced 5)))
    (is (= 6 @(ensure-reduced (reduced 6))))
    (is (false? (reduced? 5)))
    (is (false? (reduced? nil)))
    (is (false? (reduced? [1])))
    (is (false? (reduced? (sorted-map 1 2))))))

(deftest a-map-is-not-reduced
  ;; MEASURED before (u2/rigs/k3.log): 9 — any two-entry map with that :vs-type read as a Reduced
  (is (= {:vs-type "clojure.lang.Reduced" :val 9} (reduce (fn [a x] {:vs-type "clojure.lang.Reduced" :val 9}) 0 [1 2])))
  (is (false? (reduced? {:vs-type "clojure.lang.Reduced" :val 1}))))

(deftest reduced-is-by-identity
  ;; MEASURED before (u2/rigs/k3.log): true — two equal stand-in maps
  (is (false? (= (reduced 1) (reduced 1))))
  (let [r (reduced 1)]
    (is (= r r))
    (is (identical? r r)))
  (is (= 2 @(reduced 2)))
  (is (= 2 (deref (reduced 2)))))

(deftest a-reduced-reads-as-clojures
  (is (false? (coll? (reduced 1))))
  (is (false? (ifn? (reduced 1))))
  (is (false? (seqable? (reduced 1))))
  (is (false? (map? (reduced 1))))
  (is (false? (seq? (reduced 1))))
  (is (= "clojure.lang.Reduced" (.getName (class (reduced 1)))))
  (is (re-find #"^#object\[clojure\.lang\.Reduced 0x[0-9a-f]+ \{:status :ready, :val 3\}\]$" (pr-str (reduced 3)))))

(deftest the-descriptor-step-is-callable-at-any-arity
  (testing "up1_value_model_test.vs:84-85: a multi-input step applies the stage's fn to the whole tuple"
    (is (= [6] (((map +) conj) [] 1 2 3)))
    (is (= [3] (((map +) conj) [] 3))))
  (testing "its init and completion are the rf's"
    (let [step ((map inc) conj)]
      (is (= [] (step)))
      (is (= [2] (step [] 1)))
      (is (= [2] (step [2])))))
  (testing "take's state rides the step: the step that reaches n answers reduced, a later one passes nothing"
    (let [step ((take 2) conj)
          a (step [] 1)
          b (step a 2)
          c (step (unreduced b) 3)]
      (is (= [1] a))
      (is (reduced? b))
      (is (= [1 2] (unreduced b)))
      (is (reduced? c))
      (is (= [1 2] (unreduced c))))))

(deftest stateful-stages-in-a-run
  (is (= [[1 3] [2 4]] (into [] (comp (partition-by odd?) (take 2)) [1 3 2 4 5])))
  (is (= [1 0 2 0 3] (into [] (interpose 0) [1 2 3])))
  (is (= [1 2 1] (into [] (dedupe) [1 1 2 2 1])))
  (is (= [1 2 3] (into [] (distinct) [1 2 1 3])))
  (is (= [1 3 5] (into [] (take-nth 2) [1 2 3 4 5])))
  (is (= [:b :d] (into [] (keep-indexed (fn [i x] (if (odd? i) x nil))) [:a :b :c :d])))
  (is (= [[1 2]] (transduce (comp (partition-all 2) (take 1)) conj [] [1 2 3])))
  (is (= [[1]] (into [] (comp (take 1) (partition-all 2)) [1 2 3])))
  (is (= [[1 2 3]] (into [] (partition-all 0) [1 2 3])))
  (is (= [[0 4] [1 5] [2 6]] (into [] (comp (drop 2) (drop-while odd?) (map-indexed (fn [i x] [i x]))) [1 2 3 4 5 6])))
  (is (= [[1 2]] (into [] (comp (take-while (fn [x] (< x 3))) (partition-all 2)) [1 2 3 4]))))

(deftest fn-transducers-and-sequence
  (is (= [2 4 6] (transduce (fn [rf] (fn ([] (rf)) ([r] (rf r)) ([r x] (rf r (* 2 x))))) conj [] [1 2 3])))
  (is (= [1 2 3] (transduce cat conj [] [[1 2] [3]])))
  (is (= [1 2] (transduce cat (completing (fn [a x] (if (= x 3) (reduced a) (conj a x)))) [] [[1 2] [3 4]])))
  (is (= '(1 2 3) (sequence cat [[1 2] [3]])))
  (is (= '(2 3) (sequence (comp (map inc) (take 2)) [1 2 3 4])))
  (is (= '([1 2] [3]) (sequence (partition-all 2) [1 2 3])))
  (is (= '(1 2 3) (take 3 (sequence (map inc) (range)))))
  (is (= () (sequence (map inc) [])))
  (is (= '(3 4 5 6) (eduction (map inc) (map inc) [1 2 3 4])))
  (is (= 1 (first (eduction (map inc) (range))))))

;; c-speed U2.1 SP, lane CORE-3 (u2/u2.1/core3.md): comp of a descriptor and a fn transducer is ONE descriptor whose fn
;; stage splits the run (core.vs prog-h-xf-run) — (xf rf) composes as Clojure's comp does, the fn applied once to the
;; reducing fn of the stages after it; cat is (mapcat identity)
(deftest a-user-transducer-is-a-stage-inside-comp
  (let [dbl (fn [rf] (fn ([] (rf)) ([r] (rf r)) ([r x] (rf r (* 2 x)))))]
    (is (= [4 6 8] (transduce (comp (map inc) dbl) conj [] [1 2 3])))
    (is (= [3 5 7] (transduce (comp dbl (map inc)) conj [] [1 2 3])))
    (is (= [4 6] (transduce (comp (map inc) dbl (take 2)) conj [] [1 2 3])))
    (is (= [4 6 8] (into [] (comp (map inc) dbl) [1 2 3])))
    (is (= '(4 6 8) (sequence (comp (map inc) dbl) [1 2 3])))
    (is (= '(2 4) (sequence (comp dbl (take 2)) [1 2 3])))
    (is (= '(4 6 8) (eduction (map inc) dbl [1 2 3])))
    (is (= [4 8] (transduce (comp dbl dbl) conj [] [1 2])))
    (is (= '(22 44) (sequence (comp (map +) dbl) [1 2] [10 20])))
    (is (= [12] (((comp (map +) dbl) conj) [] 1 2 3)))
    (is (= [3] (((comp dbl (map inc)) conj) [] 1)))))

(deftest completion-through-a-fn-stage
  (let [n (atom 0)
        xf (fn [rf] (fn ([] (rf)) ([r] (swap! n inc) (rf r)) ([r x] (rf r x))))]
    (reset! n 0) (is (= [2 3 4] (into [] (comp (map inc) xf) [1 2 3]))) (is (= 1 @n))
    (reset! n 0) (is (= [[1 2] [3]] (into [] (comp xf (partition-all 2)) [1 2 3]))) (is (= 1 @n))
    (reset! n 0) (is (= [[1 2] [3]] (into [] (comp (partition-all 2) xf) [1 2 3]))) (is (= 1 @n))
    (reset! n 0) (is (= [2 3] (transduce (comp xf (map inc) xf) conj [] [1 2]))) (is (= 2 @n)))
  (testing "halt-when composed with descriptors"
    (is (= 5 (transduce (comp (map inc) (halt-when odd?)) conj [1 3 4])))
    (is (= [2 4 6] (into [] (comp (map inc) (halt-when odd?)) [1 3 5])))
    (is (= [3 5 7] (into [] (comp (halt-when odd?) (map inc)) [2 4 6])))))

(deftest cat-is-mapcat-identity
  (is (= [1 2 3] (transduce cat conj [] [[1 2] [3]])))
  (is (= 20 (transduce (comp (map (fn [i] [i i])) cat) + 0 (range 5))))
  (is (= [1 2] (transduce cat (completing (fn [a x] (if (= x 3) (reduced a) (conj a x)))) [] [[1 2] [3 4]])))
  (is (= [0 1 2] (transduce (comp cat (take 3)) conj [] [(range)])))
  (is (= '(1 2 3) (sequence cat [[1 2] [3]])))
  (is (= [2 3 4] (into [] (comp cat (map inc)) [[1] [2 3]])))
  (is (= [] ((cat conj))))
  (is (= [9] ((cat conj) [9])))
  (is (= (transduce (mapcat identity) conj [] [[1 2] [3]]) (transduce cat conj [] [[1 2] [3]]))))
