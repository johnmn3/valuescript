;; gaps: TS-U5.5
(ns u5-sources-certificate-test
  "Unit 5, steps 1 and 3: what `pipeline-explain` says of a source the walk reads with no type table
   (docs/type-system/U5-fused-pipelines.md §2.2, §2.4, §8). A `(range …)` written in the site is `:cursor :range`,
   counted unless it has no end; an `(iterate g x)` is `:cursor :gen`, never counted; a three-argument range whose
   parts are not all small Long literals stays `:dispatch`, and an iterate under a mapcat step is no site at all (the
   plain-source gate, as before). A site the ordered engine may take says `:par true`; one that stops early, or reads
   a generator, never does. A refused candidate is recorded with its reason, and a form no walk reaches answers
   `:not-walked`. A take transducer behind another stage says how its count is held (§8, THE TAKE THAT IS NOT
   POSITIVE): `:guard :positive` for a count read at run time, a refusal for a literal 0 and for a reduced eduction.
   Red today: `pipeline-explain` does not exist (this file does not compile until step 1)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- laws [site] (set (map first (:laws site))))
(defn- kinds [site] (mapv :kind (:stages site)))

;; the explained forms sit in top-level defns: the walk enters a defn's body, never a deftest's or an is's
(defn- x-range [n] (pipeline-explain (reduce + 0 (map inc (range n)))))
(defn- x-range-lit [] (pipeline-explain (reduce + 0 (take 3 (map inc (range 3 20 4))))))
(defn- x-range-step [n] (pipeline-explain (reduce + 0 (map inc (range 0 n 2)))))
(defn- x-range-inf [] (pipeline-explain (transduce (take 3) + 0 (range))))
(defn- x-stepless [n] (pipeline-explain (reduce + 0 (range n))))
(defn- x-first [n] (pipeline-explain (first (filter odd? (map inc (range n))))))
(defn- x-gen [n] (pipeline-explain (reduce + 0 (take n (iterate inc 0)))))
(defn- x-gen-mapcat [n] (pipeline-explain (transduce (comp (mapcat (fn [x] [x x])) (take n)) + 0 (iterate inc 0))))
(defn- x-thread [n] (pipeline-explain (->> (range n) (map inc) (filter even?) (reduce +))))
(defn- x-two [n] (pipeline-explain [(reduce + 0 (map inc (range n))) (count (filter even? (range n)))]))
(defn- x-unknown [xf v] (pipeline-explain (transduce xf + 0 v)))
(defn- x-evaluated [a] (pipeline-explain (reduce + 0 (map (fn [x] (swap! a inc) x) (range 3)))))
(defn- x-take-bound [n v] (pipeline-explain (transduce (comp (map inc) (take n)) + 0 v)))
(defn- x-take-lit [v] (pipeline-explain (transduce (comp (map inc) (take 3)) + 0 v)))
(defn- x-take-zero [v] (pipeline-explain (transduce (comp (map inc) (take 0)) + 0 v)))
(defn- x-take-front [n v] (pipeline-explain (transduce (comp (take n) (map inc)) + 0 v)))
(defn- x-take-eduction [n v] (pipeline-explain (reduce + 0 (eduction (map inc) (take n) v))))

(deftest a-written-range-is-a-counter
  (testing "a bound end"
    (let [[s & more] (x-range 10)]
      (is (nil? more))
      (is (= 1 (:vs/pipeline s)))
      (is (= 1 (:site s)))
      (is (= :reduce (:ctx s)))
      (is (= :range (get-in s [:source :cursor])))
      (is (= :static (get-in s [:source :counted])))
      (is (= [:map] (kinds s)))
      (is (= :scalar (get-in s [:sink :kind])))
      (is (= :none (:exit s)))
      (is (true? (:par s)))
      (is (every? (laws s) [:law/reduce-map :law/cursor]))))
  (testing "three Long literals (under a take: a site the engine may take binds a stepped range as before)"
    (let [[s] (x-range-lit)]
      (is (= :range (get-in s [:source :cursor])))
      (is (= :static (get-in s [:source :counted])))
      (is (= [:map :take] (kinds s)))))
  (testing "a three-argument range with a bound part keeps the run-time doors"
    (let [[s] (x-range-step 10)]
      (is (= :dispatch (get-in s [:source :cursor])))
      (is (= :run-time (get-in s [:source :counted])))))
  (testing "no end: a counter that is not counted, and never split"
    (let [[s] (x-range-inf)]
      (is (= :range (get-in s [:source :cursor])))
      (is (false? (get-in s [:source :counted])))
      (is (= [:take] (kinds s)))
      (is (nil? (:par s)))
      (is (= :element (get-in s [:legal :context])))))
  (testing "a step-less reduce is a site: no stage"
    (let [[s] (x-stepless 10)]
      (is (= :range (get-in s [:source :cursor])))
      (is (= [] (kinds s)))
      (is (nil? (:par s))))))

(deftest an-early-stop-is-not-split
  (let [[s] (x-first 10)]
    (is (= :first (:ctx s)))
    (is (= :range (get-in s [:source :cursor])))
    (is (= [:map :filter] (kinds s)))
    ;; first's loop exits with the value (§2.7: take-while, first, some, every?), so no RDCD frame is built: :tag. This
    ;; row said :frame when it was written at step 3, before step 6 made the first sink's exit the loop's own (MEASURED
    ;; s5 on pair 82ff6974: :exit :tag with :law/reduced-tag, 4 = 4 blocks; the same on 5a89a0fd 2026-12-14)
    (is (= :tag (:exit s)))
    (is (nil? (:par s)))
    (is (contains? (laws s) :law/sink-first))))

(deftest a-written-iterate-is-a-loop-local
  (testing "a take chain"
    (let [[s] (x-gen 5)]
      (is (= :gen (get-in s [:source :cursor])))
      (is (false? (get-in s [:source :counted])))
      (is (= [:take] (kinds s)))
      (is (nil? (:par s)))
      (is (= :chunked (get-in s [:legal :context])))))
  (testing "under a mapcat step it is no site: the chain is the library's"
    (is (= [] (x-gen-mapcat 5)))))

(deftest the-walk-order-and-the-laws
  (testing "a threaded two-arity reduce: thread-last, then reduce2"
    (let [[s] (x-thread 10)]
      (is (= :reduce2 (:ctx s)))
      (is (= :first-element (get-in s [:sink :init])))
      (is (= [:map :filter] (kinds s)))
      (is (every? (laws s) [:law/thread-last :law/reduce2 :law/reduce-map :law/reduce-filter :law/cursor]))))
  (testing "two sites in one form are numbered in walk order"
    (let [sites (x-two 10)]
      (is (= [1 2] (mapv :site sites)))
      (is (= [:reduce :count] (mapv :ctx sites))))))

(deftest refusals-and-what-is-never-evaluated
  (testing "a transducer the walk cannot read"
    (let [[s & more] (x-unknown (map inc) [1 2 3])]
      (is (nil? more))
      (is (= :unknown-step (:refused s)))))
  (testing "the explained form is not evaluated"
    (let [a (atom 0)
          [s] (x-evaluated a)]
      (is (= :impure-stage (:refused s)))
      (is (= 0 @a))))
  (testing "a form no walk reaches says so"
    (is (= [{:vs/pipeline 1 :refused :not-walked}] (pipeline-explain (reduce + 0 (map inc [1 2 3])))))))

(deftest a-take-behind-a-stage-is-guarded-or-refused
  (testing "a bound count: the loop runs behind one test of the count a call"
    (let [[s & more] (x-take-bound 2 [1 2 3])]
      (is (nil? more))
      (is (= :transduce (:ctx s)))
      (is (= [:map :take] (kinds s)))
      (is (= :positive (:guard (second (:stages s)))))))
  (testing "a literal count above 0, and a take in front of every stage: no guard"
    (let [[s] (x-take-lit [1 2 3])]
      (is (= [:map :take] (kinds s)))
      (is (nil? (:guard (second (:stages s))))))
    (let [[s] (x-take-front 2 [1 2 3])]
      (is (= [:take :map] (kinds s)))
      (is (nil? (:guard (first (:stages s)))))))
  (testing "a literal 0 behind a stage is the library's"
    (let [[s & more] (x-take-zero [1 2 3])]
      (is (nil? more))
      (is (= :take-not-positive (:refused s)))
      (is (= 1 (:stage s)))))
  (testing "a reduced eduction with a count read at run time is the library's"
    (let [[s & more] (x-take-eduction 2 [1 2 3])]
      (is (nil? more))
      (is (= :take-count (:refused s)))
      (is (= 1 (:stage s))))))
