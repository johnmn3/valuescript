;; gaps: TS-U5.5
(ns u5-certificate-test
  "Unit 5, the pipeline IR and its certificate (docs/type-system/U5-fused-pipelines.md §2.2, §2.8; PLAN.md §5 \"each
   fused pipeline's certificate is the list of laws applied, with their instantiations\"). `(pipeline-explain FORM)`
   answers, quoted, the vector of the IR maps of every site in FORM as the walk plans them at that position — FORM is
   never evaluated. The source's cursor is chosen by its type (a vector by index, a written range by arithmetic, a map
   by the kernel's cursor; a defn parameter, whose type is not known at the generic entry, by the run-time doors);
   fusion is legal by effect rows; an escaping source is refused. Red today: neither pipeline-explain nor the IR exists
   (this file does not compile until step 1 of the spec)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- laws [site] (set (map first (:laws site))))
(defn- kinds [site] (mapv :kind (:stages site)))

;; the explained forms sit in top-level defns: the walk enters a defn's body, never a deftest's or an is's
(defn- c-vec [] (let [v [1 2 3 4]] (pipeline-explain (into [] (comp (map inc) (filter even?)) v))))
(defn- c-vec-map [] (let [v [1 2 3 4]] (pipeline-explain (into [] (map inc) v))))
(defn- c-range [n] (pipeline-explain (reduce + 0 (filter even? (map inc (range n))))))
(defn- c-map [] (let [m {:a 1 :b 2}] (pipeline-explain (reduce + 0 (map (fn [[k x]] x) m)))))
(defn- c-any [v] (pipeline-explain (into [] (map inc) v)))
(defn- c-impure [v] (pipeline-explain (reduce + 0 (map (fn [x] (println x) x) v))))
(defn- c-impure-xf [v] (pipeline-explain (transduce (map (fn [x] (println x) x)) + 0 v)))
(defn- stop-at-40 [a x] (if (> x 40) (reduced a) (+ a x)))
(defn- c-tag [n] (pipeline-explain (reduce (fn [a x] (if (> x 40) (reduced a) (+ a x))) 0 (map inc (range n)))))
(defn- c-frame [n] (pipeline-explain (reduce stop-at-40 0 (map inc (range n)))))
(defn- c-escape [v] (pipeline-explain (let [s (map inc v)] [s (reduce + 0 s)])))

(deftest the-ir-names-source-stages-and-sink
  (testing "a vector source, a filter: indexed, an unsized owned builder"
    (let [[s & more] (c-vec)]
      (is (nil? more))
      (is (= 1 (:vs/pipeline s)))
      (is (= :into (:ctx s)))
      (is (= :vec (get-in s [:source :cursor])))
      (is (= [:map :filter] (kinds s)))
      (is (= :vector (get-in s [:sink :kind])))
      (is (true? (get-in s [:sink :owned])))
      (is (= :none (get-in s [:sink :prealloc])))
      (is (every? (laws s) [:law/cursor :law/into-transient :law/owned-sink :law/reduce-map :law/reduce-filter]))))
  (testing "map keeps the count: the builder is sized from the source"
    (let [[s] (c-vec-map)]
      (is (= :source-count (get-in s [:sink :prealloc])))
      (is (contains? (laws s) :law/prealloc))))
  (testing "a range written in the site is a counter"
    (let [[s] (c-range 10)]
      (is (= :range (get-in s [:source :cursor])))
      (is (= :scalar (get-in s [:sink :kind])))
      (is (= :chunked (get-in s [:legal :context])))
      (is (= :silent-stages (get-in s [:legal :rule])))))
  (testing "a map is read by the kernel's cursor and the destructured entry is never made"
    (let [[s] (c-map)]
      (is (= :map-kv (get-in s [:source :cursor])))
      (is (contains? (laws s) :law/entry-elide)))))

(deftest any-source-dispatches
  (let [[s] (c-any [1 2 3])]
    (is (= :dispatch (get-in s [:source :cursor])))
    (is (= :if-counted (get-in s [:sink :prealloc])))))

(deftest impure-stages
  (testing "a printing map under a chunked reduce is refused"
    (let [[s] (c-impure [1 2 3])]
      (is (= :impure-stage (:refused s)))
      (is (= 0 (:stage s)))))
  (testing "the same stage under transduce is fused: one element at a time in Clojure too"
    (let [[s] (c-impure-xf [1 2 3])]
      (is (nil? (:refused s)))
      (is (= :element (get-in s [:legal :context])))
      (is (= :element-context (get-in s [:legal :rule]))))))

(deftest reduced-is-a-tag-for-a-literal-rf
  (let [[t] (c-tag 100) [f] (c-frame 100)]
    (is (= :tag (:exit t)))
    (is (contains? (laws t) :law/reduced-tag))
    (is (= :frame (:exit f)))
    (is (not (contains? (laws f) :law/reduced-tag)))))

(deftest an-escaping-source-is-refused
  (let [sites (c-escape [1 2 3])]
    (is (= 1 (count sites)))
    (is (= :shared-source (:refused (first sites))))))
