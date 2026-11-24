;; fold_merge_table_test.vs — THE MERGE THROUGH THE TABLE (core.vs prog-h-fold-site-m; analyzer.vs f6-direct-engine;
;; program_runtime.vs pscr_absorb; 2026-11-24). A fold site (reduce MERGE {} (pmap CHUNK-FN (partition-all N SRC)))
;; whose MERGE combines two maps of stat vectors field by field may merge its partials into one scratch table instead
;; of calling MERGE a partial. Nothing a program can observe may change, so this file is the cases where the table
;; must step aside and the written merge must be what answers: values that are not vectors of Longs (Doubles, a
;; ratio, nil, a shorter vector), keys that are not plain strings (keywords, numbers, a string led by ':' or by a
;; control byte, "" is plain), an INIT that is not an empty plain map (entries, metadata), no chunk at all, an
;; overflowing sum, a merge the grammar does not read, and MERGE rebound while the site runs.
;; It is plain Clojure; every expected value is JVM Clojure 1.12.0's (the file runs there unchanged: 0 failures,
;; 2026-11-24).
(ns fold-merge-table-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; a row is "key;value" — value read by clojure.core/read-string so a test can put any number there
(defn parse-row [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (read-string (subs line (inc i)))]))

(defn add-row [acc [k t]]
  (if-let [s (get acc k)]
    (assoc! acc k [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc k [t t t 1])))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-row lines))))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m k s2]
               (if-let [s1 (get m k)]
                 (assoc m k [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m k s2)))
             m1 m2))

;; the fold as one loop over the rows
(defn plain [ls]
  (reduce (fn [m l]
            (let [[k t] (parse-row l)
                  s (get m k)]
              (assoc m k (if s [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))] [t t t 1]))))
          {} ls))

(defn site [n ls] (reduce merge-stats {} (pmap fold-chunk (partition-all n ls))))
(defn site-init [init n ls] (reduce merge-stats init (pmap fold-chunk (partition-all n ls))))

(def long-lines (vec (for [i (range 400)] (str "k" (mod i 37) ";" (- (mod (* i 7) 101) 50)))))

(deftest longs-merge-as-the-written-fold
  (doseq [n [1 3 16 64 400 1000]]
    (is (= (plain long-lines) (site n long-lines)) (str "chunk " n)))
  (is (= 37 (count (site 16 long-lines))))
  (is (= [-50 -41 46 11] (get (site 16 long-lines) "k0")))
  (is (= [-49 -61 39 10] (get (site 16 long-lines) "k36")))
  (is (every? (fn [v] (every? (fn [x] (instance? Long x)) v)) (vals (site 16 long-lines)))))

(deftest values-the-table-does-not-read
  (testing "Doubles"
    (let [ls (vec (for [i (range 60)] (str "d" (mod i 5) ";" (* 0.5 i))))]
      (is (= (plain ls) (site 7 ls)))
      (is (= [0.0 165.0 27.5 12] (get (site 7 ls) "d0")))
      (is (instance? Double (nth (get (site 7 ls) "d0") 1)))))
  (testing "a Double in one chunk only"
    (let [ls ["a;1" "a;2" "b;3" "a;4" "a;2.5" "b;6" "a;7" "b;8"]]
      (is (= (plain ls) (site 3 ls)))
      (is (= [1 16.5 7 5] (get (site 3 ls) "a")))
      (is (= [3 17 8 3] (get (site 3 ls) "b")))))
  (testing "a ratio and a bigint"
    (let [ls ["a;1/2" "a;3" "b;100000000000000000000" "b;1" "a;5"]]
      (is (= (plain ls) (site 2 ls)))
      (is (= [1/2 17/2 5 3] (get (site 2 ls) "a")))
      (is (= [1 100000000000000000001N 100000000000000000000N 2] (get (site 2 ls) "b"))))))

(defn merge-chunks [ms] (reduce merge-stats {} ms))

(deftest partials-of-other-shapes
  ;; the merge is handed maps the chunk fn did not build by the row step: each must merge as the written merge does
  (let [a {"x" [1 5 9 2] "y" [0 0 0 1]}
        b {"x" [-3 4 7 1] "z" [2 2 2 1]}]
    (is (= {"x" [-3 9 9 3] "y" [0 0 0 1] "z" [2 2 2 1]} (merge-chunks [a b])))
    (is (= {:x [1 2 3 4]} (merge-chunks [{:x [1 2 3 4]}])) "a keyword key stays a keyword")
    (is (= {:x [0 5 9 6] "x" [1 1 1 1]} (merge-chunks [{:x [1 2 3 4]} {"x" [1 1 1 1]} {:x [0 3 9 2]}])))
    (is (= {7 [1 2 3 4]} (merge-chunks [{7 [1 2 3 4]}])) "a number key stays a number")
    (is (= {":x" [1 2 3 4] :x [5 6 7 8]} (merge-chunks [{":x" [1 2 3 4]} {:x [5 6 7 8]}])) "\":x\" and :x are two keys")
    (is (= {"" [1 2 3 4]} (merge-chunks [{"" [1 2 3 4]}])))
    (is (= {(str (char 3) "c") [1 4 3 8]} (merge-chunks [{(str (char 3) "c") [1 2 3 4]} {(str (char 3) "c") [2 2 3 4]}])))
    (is (= a (merge-chunks [a {}])))
    (is (= a (merge-chunks [{} a nil])) "a nil partial adds nothing")
    (is (= {"x" nil} (merge-chunks [{"x" nil}])) "a new key takes the value as it is")
    (is (= {"x" [1 2 3]} (merge-chunks [{"x" [1 2 3]}])) "a short vector under a new key is taken as it is")
    (is (thrown? IndexOutOfBoundsException (merge-chunks [{"x" [1 2 3 4]} {"x" [1 2 3]}])))
    (is (thrown? Exception (merge-chunks [{"x" [1 2 3 4]} {"x" :not-a-vector}])))))

(deftest the-init
  (testing "an init with entries"
    (let [init {"k0" [-1000 0 1000 0] "new" [1 1 1 1]}
          r (site-init init 16 long-lines)]
      (is (= [-1000 -41 1000 11] (get r "k0")))
      (is (= [1 1 1 1] (get r "new")))
      (is (= 38 (count r)))))
  (testing "an init's metadata is the answer's"
    (is (= {:tag 1} (meta (site-init (with-meta {} {:tag 1}) 16 long-lines))))
    (is (nil? (meta (site 16 long-lines)))))
  (testing "no row: the init itself"
    (let [init {}
          init2 (with-meta {} {:t 2})]
      (is (identical? init (site-init init 4 [])))
      (is (identical? init2 (site-init init2 4 [])))
      (is (= {} (site 4 [])))))
  (testing "a sorted init keeps its order"
    (is (= ["k0" "k1" "k10" "k11"] (take 4 (keys (site-init (sorted-map) 16 long-lines)))))))

(deftest an-overflowing-sum-throws-as-written
  (let [big (str "a;" Long/MAX_VALUE)]
    (is (thrown? ArithmeticException (site 1 [big "a;1"])))
    (is (thrown? ArithmeticException (site 1 ["b;1" big "b;2" "a;1" "a;1"])))
    (is (= [9223372036854775807 9223372036854775807 9223372036854775807 1] (get (site 1 [big "b;1"]) "a")))
    (is (= [-1 9223372036854775806 9223372036854775807 2] (get (site 1 [big "a;-1"]) "a")))))

;; a merge the grammar does not read: the first map's entry wins
(defn keep-first [m1 m2]
  (reduce-kv (fn [m k s2] (if (contains? m k) m (assoc m k s2))) m1 m2))
(defn site-first [n ls] (reduce keep-first {} (pmap fold-chunk (partition-all n ls))))

;; a merge of two fields with other combiners
(defn add2 [acc [k t]]
  (if-let [s (get acc k)]
    (assoc! acc k [(+ (nth s 0) t) (max t (nth s 1))])
    (assoc! acc k [t t])))
(defn fold2 [lines] (persistent! (reduce add2 (transient {}) (map parse-row lines))))
(defn merge2 [m1 m2]
  (reduce-kv (fn [m k s2]
               (if-let [s1 (get m k)]
                 (assoc m k [(+ (nth s1 0) (nth s2 0)) (max (nth s1 1) (nth s2 1))])
                 (assoc m k s2)))
             m1 m2))
(defn site2 [n ls] (reduce merge2 {} (pmap fold2 (partition-all n ls))))

(deftest other-merges
  (is (= [-50 -50 -50 1] (get (site-first 16 long-lines) "k0")) "keep-first: the first chunk's entry")
  (is (= [-41 46] (get (site2 16 long-lines) "k0")))
  (is (= 37 (count (site2 5 long-lines)))))

(deftest a-rebound-merge-is-the-one-called
  (is (= {"k0" :mine}
         (with-redefs [merge-stats (fn [a b] {"k0" :mine})]
           (site 16 long-lines))))
  (is (= (plain long-lines) (site 16 long-lines)) "and the site is itself again"))
