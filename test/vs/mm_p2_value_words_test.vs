;; mm_p2_value_words_test.vs — model-migration Phase 3 P2, Act 2 D2-37 unit 2: the value-block words V16 (a sorted
;; root's ordered index) and V20 (a collection's hash word). After the unit no published value is written by a read:
;; V16's index is built at construction (every write's result carries it; rt-sorted-by builds it), V20's word is
;; memoized per thread by the root's digest (kernel hmemo.vs) instead of cached in the root. These tests pin what a
;; reader sees — the same answers, from every producer, read any number of times — and hold on the shipped pair
;; before the cut as after it (the change is invisible to a program by design).
;;
;; Run: vs test mm_p2_value_words
(ns mm-p2-value-words-test
  (:require [clojure.test :refer [deftest is testing]] [clojure.string] [vs.base.crypto]))

(def cmpf (fn [a b] (compare a b)))
(def rev (fn [a b] (compare b a)))

(defn- build [m n] (reduce (fn [m i] (assoc m i (* 10 i))) m (range n)))

(defn- reads-agree
  "every comparator read of the sorted map m, three times over: lookups (hit and miss), order, rank"
  [m ks]
  (let [once (fn [] [(mapv #(get m % :miss) ks) (get m -7 :miss) (vec (keys m)) (first (subseq m >= 50))])]
    (= (once) (once) (once))))

(deftest v16-every-producer-answers-the-same-reads
  (let [base (build (sorted-map-by cmpf) 200)
        producers {"assoc" base
                   "dissoc" (dissoc base 7)
                   "dissoc-miss" (dissoc base -1)
                   "assoc-existing" (assoc base 7 :x)
                   "update" (update base 7 inc)
                   "merge" (merge base {500 1})
                   "conj-entry" (conj base [501 2])
                   "with-meta" (with-meta base {:m 1})
                   "transient" (persistent! (reduce (fn [t i] (assoc! t i (* 10 i))) (transient (sorted-map-by cmpf)) (range 200)))
                   "into" (into (sorted-map-by cmpf) base)}]
    (doseq [[label m] producers]
      (testing label
        (is (reads-agree m (range -2 210 13)))
        (is (= (vec (keys m)) (sort (keys m))) "in the comparator's order")))
    ;; select-keys is not a sorted producer: clojure.core/select-keys conjes the found entries onto `{}` and keeps only
    ;; the source's meta, so its result is a hash map in hash order (Clojure: (sorted? (select-keys (sorted-map 1 1) [1]))
    ;; is false). What it must answer: exactly the selected keys with their values; and reading it leaves the sorted
    ;; source's own reads unchanged.
    (testing "select-keys"
      (let [ks (range 0 200 3)
            sk (select-keys base ks)]
        (is (not (sorted? sk)))
        (is (= (set ks) (set (keys sk))))
        (is (= (count ks) (count sk)))
        (is (every? #(= (* 10 %) (get sk %)) ks))
        (is (= :miss (get sk 1 :miss)))
        (is (reads-agree base (range -2 210 13)))
        (is (= (vec (keys base)) (sort (keys base))))))))

(deftest v16-a-written-root-keeps-its-own-index
  (testing "the source of a write still answers its own keys — its index was never edited"
    (let [m (build (sorted-map-by cmpf) 50)
          m2 (dissoc m 10)
          m3 (assoc m 1000 :new)]
      (is (= 10 (count (filter #(contains? m %) (range 5 15)))))
      (is (= 50 (count (keys m))))
      (is (= 49 (count (keys m2))))
      (is (= 51 (count (keys m3))))
      (is (= 0 (first (keys m))))
      (is (= 1000 (last (keys m3))))
      (is (nil? (some #{10} (keys m2)))))))

(deftest v16-sorted-by-and-reversed-comparators
  (let [m (into (sorted-map-by rev) (map (fn [i] [i i]) (range 30)))
        s (into (sorted-set-by rev) (range 30))]
    (is (= (range 29 -1 -1) (keys m)))
    (is (= (range 29 -1 -1) (seq s)))
    (is (= (range 29 -1 -1) (seq (disj (conj s 30) 30))))
    (is (= :miss (get m 99 :miss)))
    (is (= (keys m) (keys m)))))

(deftest v20-hash-is-a-function-of-content
  (let [v (vec (range 300))
        l (apply list (range 300))
        m (zipmap (range 300) (range 300))
        s (set (range 300))]
    (testing "read twice, the same word"
      (doseq [x [v l m s]] (is (= (hash x) (hash x)))))
    (testing "equal content built two ways hashes alike"
      (is (= (hash v) (hash (into [] (range 300)))))
      (is (= (hash v) (hash l)) "equal sequentials hash equal across kinds")
      (is (= (hash m) (hash (into {} (map (fn [i] [i i]) (range 300))))))
      (is (= (hash m) (hash (persistent! (reduce (fn [t i] (assoc! t i i)) (transient {}) (range 300))))))
      (is (= (hash s) (hash (into #{} (range 300))))))
    (testing "a write's result hashes as its content, not its source's word"
      (let [h0 (hash v)
            v2 (conj v 300)]
        (is (not= h0 (hash v2)))
        (is (= (hash v2) (hash (vec (range 301)))))
        (is (= h0 (hash v)) "the source's word is unchanged")
        (is (= (hash (assoc m 0 :z)) (hash (assoc (zipmap (range 300) (range 300)) 0 :z))))
        (is (= (hash (dissoc m 5)) (hash (dissoc (zipmap (range 300) (range 300)) 5))))))))

(deftest v20-many-collections-hash-right-past-the-memo-size
  (testing "more distinct roots than the per-thread memo holds (64): every word is each one's own, read twice"
    (let [xs (mapv (fn [i] [i (inc i) (* 2 i)]) (range 500))
          hs (mapv hash xs)]
      (is (= hs (mapv hash xs)))
      (is (= hs (mapv (fn [i] (hash [i (inc i) (* 2 i)])) (range 500))))
      (is (= 500 (count (distinct hs)))))))

(deftest v20-collection-keys-find-their-entries
  (let [ks (map (fn [i] [i {:a i} (list i)]) (range 200))
        m (zipmap ks (range 200))]
    (is (= (range 200) (map #(get m %) ks)))
    (is (= (range 200) (map #(get m [% {:a %} (list %)]) (range 200))))
    (is (= 199 (get m [199 {:a 199} '(199)])))))

(deftest sorted-get-misses-never-free-a-cached-number
  ;; D2-37 unit 2: leg:r.g / leg:r.cp's skey freed $mk_lng's decode of a number key, which is the box cache's (an INT32)
  ;; or the Long cache's — the cached box of the probe's own value, freed on every comparator miss. Pinned by many
  ;; misses of cached-range numbers through comparator maps (a `compare`, a `<` and a boolean comparator), then reads
  ;; of those same numbers.
  (doseq [c [(fn [a b] (compare a b)) (fn [a b] (cond (< a b) -1 (> a b) 1 :else 0)) (fn [a b] (< a b))]]
    (let [m (reduce (fn [m i] (assoc m i (* 10 i))) (sorted-map-by c) (range 200))]
      (dotimes [_ 300] (get m 206 :miss) (contains? m -3) (get m 4000000000 :miss))
      (is (= :miss (get m 206 :miss)))
      (is (= 2060 (* 10 206)))
      (is (= [206 -3 4000000000] [206 -3 4000000000]))
      (is (= 70 (get m 7)))
      (is (= (range 200) (keys m))))))

(deftest v17-big-leaves-answer-char-reads-from-their-builders
  ;; V17: a STRING_LEAF past 10,216 B carries its classification / index table from its builder (program-runtime
  ;; $leaf_seal), never written by a read. Every builder's big leaf answers count / nth / subs by chars, read twice.
  (let [u (apply str (repeat 6000 "é"))                       ;; $pconcat_tab / $scat, non-ASCII: a table
        a (apply str (repeat 12000 "a"))                      ;; ASCII
        mixed (str (apply str (repeat 7000 "ab")) "é" (apply str (repeat 3000 "cd")))
        joined (clojure.string/join "," (repeat 3000 "xé"))
        hex (vs.base.crypto/bytes->hex (mapv (fn [i] (mod i 256)) (range 6000)))]   ;; a corpus builder (rt-strleaf-done; U4: was vs.base.net.bytes/hex)
    (doseq [_ [1 2]]
      (is (= 6000 (count u)))
      (is (= (first "é") (nth u 5999)))
      (is (= "éé" (subs u 3000 3002)))
      (is (= 12000 (count a)))
      (is (= \a (nth a 11000)))
      (is (= 20001 (count mixed)))
      (is (= (first "é") (nth mixed 14000)))
      (is (= \c (nth mixed 14001)))
      (is (= 8999 (count joined)))   ;; 11,999 bytes
      (is (= (first "é") (nth joined 8998)))
      (is (= 12000 (count hex)))
      (is (= "6f" (subs hex 222 224))))))
