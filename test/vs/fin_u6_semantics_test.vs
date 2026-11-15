(ns fin-u6-semantics-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.edn :as fu6edn]))

;; UP1 finish, unit 6 — small semantics as Clojure's (analyzer.vs rest-map-source, ed-map, ed-seq-walk, ed-replace,
;; WITH-REDEFS, unknown-alias?; program-runtime leg_kwp; core.vs prog-h-edn-tagged). Every expectation is JVM Clojure
;; 1.12.0's, read on the work's box. Before (MEASURED on the UP1 final collation's builder, 570ba338): (f {:a 7}) of
;; [& {:keys [a]}] "No value supplied for key", :or lazy, [[k v] & ks] of a map "nth not supported", ('a m) not callable,
;; with-redefs never reaching a direct call, clojure.edn's #inst / #uuid "No reader function".

(defn fu6-k [& {:keys [a]}] a)
(defn fu6-kw [x & {:keys [a] :as m}] [x a m])

(deftest fu6-keyword-arguments
  (is (= 7 (fu6-k {:a 7})))
  (is (= 7 (fu6-k :a 7)))
  (is (= [1 3 {:a 3}] (fu6-kw 1 :a 2 {:a 3})))
  (is (= [1 nil nil] (fu6-kw 1)))
  (is (= [1 nil nil] (fu6-kw 1 nil)))
  (is (= [1 nil [:a 2]] (fu6-kw 1 [:a 2])))
  (is (= [{:x 1 :y 2} {:x 1 :y 2}] [((fn [a & {:as m}] m) 1 :x 1 {:y 2}) ((fn [a & {:as m}] m) 1 {:x 1 :y 2})])))

(deftest fu6-destructuring
  (testing ":or is get's not-found argument"
    (is (= "E" (with-out-str (let [{:keys [b] :or {b (do (print "E") 0)}} {:b 5}] b))))
    (is (nil? (let [{:keys [b] :or {b 9}} {:b nil}] b)))
    (is (= 9 (let [{:keys [b] :or {b 9}} {}] b))))
  (testing "a pattern with & walks the value as a seq"
    (is (= [:a 1 '([:b 2])] (let [[[k v] & ks] (sorted-map :a 1 :b 2)] [k v ks])))
    (is (= [\a '(\b \c)] (let [[x & r] "abc"] [x r])))
    (is (= [1 nil] (let [[a & r] [1]] [a r])))
    (is (= [1 2 [1 2]] (let [[a b & r :as all] [1 2]] [a b all]))))
  (testing "a seq bound by a map pattern is read as a map"
    (is (= 2 (let [{:keys [b]} (list :b 2)] b)))))

(deftest fu6-symbol-as-fn
  (is (= 5 ('a {'a 5})))
  (is (= :d ('a {} :d)))
  (is (= [1 2] (vec (map 'k [{'k 1} {'k 2}])))))

(defn fu6-f [] 1)
(defn fu6-g [] 1)

(deftest fu6-with-redefs
  (is (= 42 (with-redefs [fu6-f (fn [] 42)] (fu6-f))))
  (is (= 1 (fu6-f)))
  (is (= 42 (with-redefs-fn {#'fu6-g (fn [] 42)} (fn [] (fu6-g)))))
  (is (= 1 (fu6-g))))

(defrecord fu6rec [x])

(deftest fu6-record-create
  (is (= 1 (:x (fu6rec/create {:x 1})))))

(deftest fu6-edn-default-tags
  (is (uuid? (fu6edn/read-string "#uuid \"550e8400-e29b-41d4-a716-446655440000\"")))
  (is (inst? (fu6edn/read-string "#inst \"2020-01-01T00:00:00Z\"")))
  (is (= :x (fu6edn/read-string {:readers {'inst (fn [_] :x)}} "#inst \"2020-01-01T00:00:00Z\""))))

;; pmap is a lazy seq of f over its colls in step (macros.vs expand-pmap). Before (MEASURED on the b9 builder): the colls
;; past the first were dropped, and an infinite coll was realized whole (out of memory).
(deftest fu6-pmap
  (is (= [5 7 9] (vec (pmap + [1 2 3] [4 5 6]))))
  (is (= [12 15] (vec (pmap + [1 2] [4 5] [7 8]))))
  (is (= 1 (first (take 2 (pmap inc (range))))))
  (is (= [2 3 4] (vec (pmap inc [1 2 3]))))
  (is (seq? (pmap inc [1]))))

;; a vector's transient after its persistent! is spent (core.vs prog-h-tr-spent?). Before (MEASURED on the b9 builder):
;; conj! answered [1], a second persistent! [].
(deftest fu6-spent-vector-transient
  (let [t (transient [])] (persistent! t) (is (thrown? IllegalAccessError (conj! t 1))))
  (let [t (transient [])] (persistent! t) (is (thrown? IllegalAccessError (persistent! t))))
  (let [t (transient [1])] (persistent! t) (is (thrown? IllegalAccessError (assoc! t 0 2))))
  (let [t (transient [1])] (persistent! t) (is (thrown? IllegalAccessError (pop! t))))
  (let [t (transient [1 2])] (is (= [1 2 3] (persistent! (conj! t 3))))))

;; peek / pop of a lazy seq or a Cons is Clojure's ClassCastException (core.vs prog-h-not-stack). Before (MEASURED on the
;; b9 builder): (peek (range 10)) answered 0.
(deftest fu6-peek-pop-demand-a-stack
  (is (thrown? ClassCastException (peek (range 10))))
  (is (thrown? ClassCastException (pop (map inc [1 2]))))
  (is (thrown? ClassCastException (peek (cons 1 [2]))))
  (is (= [3 1 nil] [(peek [1 2 3]) (peek '(1 2)) (peek nil)]))
  (is (= [[1 2] '(2)] [(pop [1 2 3]) (pop '(1 2))])))
