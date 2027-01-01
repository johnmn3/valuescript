(ns hash-refused-test
  "THE FOLD'S SCRATCH (program_runtime.vs wide_in; 2026-12-26). `hash` folds a collection over a small scratch block, one
   for each collection on the way down. A child whose page cannot be loaded throws out of the fold, and the blocks of the
   way down were never given back: `(hash v)` kept one block a call and one more for every collection around v, for good.
   Now the fold gives its block back whether it ends or throws.

   The counts are exact: the freed blocks are given back at once here (the tally's flush strict, not batched). Batched,
   the live count swings by a few thousand blocks and shows a leak only once it is larger than that."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(def FLUSH-MODE 960)      ; header-map.vs TALLY_FLUSH_MODE_OFF: 0 strict · 1 batched
(defn- live [] (reduce + (:live (m/classes))))
(defn- refused [f] (try (f) :answered (catch Throwable e (if (seq (str (.getMessage e))) :refused :no-message))))
(defn- growth "the blocks n and then 4n more calls of f leave" [n f]
  (let [mode (wasm-memory-read-u32 0 FLUSH-MODE) run (fn [n] (dotimes [_ n] (refused f)))]
    (wasm-memory-write-u32 0 FLUSH-MODE 0)
    (try (run 50)
         (let [a (live) _ (run n) b (live) _ (run (* 4 n)) c (live)] [(- b a) (- c b)])
         (finally (wasm-memory-write-u32 0 FLUSH-MODE mode)))))

(defn- slot-of "where vector v's element i is named" [v i] (+ (wasm-memory-read-u32 0 (+ (vs.core/rt-addr v) 273 16)) 265 (* i 64)))
(defn- far "a vector whose element 0 is named on a page nobody holds, its image blank" []
  (let [v [{:x 1} 7] s (slot-of v 0)]
    (dotimes [k 4] (wasm-memory-write-u32 0 (+ s (* 4 k)) (+ 1234567 k)))
    (dotimes [k 8] (wasm-memory-write-u32 0 (+ s 32 (* 4 k)) 0))
    v))
(deftype Pair [a b])

(deftest a-hash-that-throws-keeps-nothing
  (let [v (far) p (Pair. 1 v)
        in-vector [v] deep [[1 v]] in-map {:k v} map-deep {:k [1 {:l v}]} in-list (list 1 v) in-seq (map identity [1 v])]
    (doseq [[what f] [["itself" (fn [] (hash v))]
                      ["in a vector" (fn [] (hash in-vector))]
                      ["two deep" (fn [] (hash deep))]
                      ["in a map" (fn [] (hash in-map))]
                      ["four deep" (fn [] (hash map-deep))]
                      ["in a list" (fn [] (hash in-list))]
                      ["in a lazy seq" (fn [] (hash in-seq))]
                      ["in a struct" (fn [] (hash p))]
                      ["in a map entry" (fn [] (hash (first (seq in-map))))]
                      ["hash-ordered-coll" (fn [] (hash-ordered-coll [1 v]))]
                      ["hash-unordered-coll" (fn [] (hash-unordered-coll [1 v]))]
                      ["hash-unordered-coll of entries" (fn [] (hash-unordered-coll (seq in-map)))]]]
      (testing what
        (is (= :refused (refused f)))
        (let [[a b] (growth 200 f)]
          (is (< b 40) (str "blocks kept over 200 calls " a ", over 800 more " b)))))))

(deftest the-count-sees-what-is-kept
  (let [kept (atom [])
        [a b] (growth 200 (fn [] (swap! kept conj (vec (range 3)))))]
    (is (>= b 800) (str "a value kept a call: " a " blocks over 200 calls, " b " over 800 more"))))

(deftest hashes-are-what-they-were
  (is (= [(hash [1 2 3]) (hash [1 2 3]) (hash (list 1 2 3))] [(hash (list 1 2 3)) (hash (map inc (range 3))) (hash (range 1 4))]))
  (is (= [(hash #{1 2 3}) (hash {:a 1 :b [2 {:c 3}]})] [(hash #{3 2 1}) (hash (hash-map :b (list 2 (array-map :c 3)) :a 1))]))
  (is (= (hash {:a 1 :b 2}) (hash-unordered-coll (seq {:b 2 :a 1}))))
  (is (= (hash [1 "x" nil :k 2.5 \c]) (hash-ordered-coll (list 1 "x" nil :k 2.5 \c))))
  (is (= (hash (Pair. 1 [2])) (hash (Pair. 1 (list 2)))))
  (is (not= (hash [1 2]) (hash [2 1])))
  (is (= (hash []) (hash ()))))
