(ns sequence-keys-test
  "A sequence is a map key and a set member by its items, as `=` and `hash` read it: a lazy sequence, a list, a vector and a
   view of either that hold equal items are ONE key. Until 2026-12-26 the key of a lazy sequence was its address, so
   (count (frequencies (partition 2 1 [1 2 1 2 1]))) answered 4. Every answer here is Clojure 1.12's: the file runs there
   as it stands. (That such a key comes back as a vector, as a list's does, is
   test/xfail/collections/key_kind_test.vs.)"
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.set :as set]
            [clojure.string :as str]))

;; ── the everyday idioms ──────────────────────────────────────────────────────────────────────────────────────────────
(deftest the-idioms
  (is (= {[1 2] 2 [2 1] 2} (frequencies (partition 2 1 [1 2 1 2 1]))))
  (is (= 2 (count (frequencies (partition 2 1 [1 2 1 2 1])))))
  (is (= [["abc" "cab" "bca"] ["x"]] (vals (group-by sort ["abc" "cab" "x" "bca"]))))
  (is (= {[1 2] 3} (frequencies (map sort [[1 2] [2 1] '(2 1)]))))
  (is (= [[1 2] [3 4]] (distinct (partition 2 [1 2 3 4 1 2]))))
  (is (= [[1 2] [3 4] [1 2]] (dedupe (partition 2 [1 2 1 2 3 4 1 2]))))
  (is (= #{[1 2] [3]} (set (partition-all 2 [1 2 3]))))
  (is (= {[1 2] [:a :c] [3] [:b]}
         (reduce (fn [m [k v]] (update m (seq k) (fnil conj []) v)) {} [[[1 2] :a] [[3] :b] ['(1 2) :c]])))
  (is (= :b (get (zipmap (partition 2 [1 2 3 4]) [:a :b]) [3 4])))
  (is (= [[1 2] [3 4]] (keys (zipmap (partition 2 [1 2 3 4]) [:a :b]))))
  (is (= #{[1] [2] [3]} (set/union #{(map identity [1]) (list 2)} #{[1] (filter odd? [2 3])})))
  (is (= #{[1]} (set/intersection #{(map identity [1]) [2]} #{[1] [3]})))
  (is (= #{[2]} (set/difference #{(map identity [1]) [2]} #{[1] [3]}))))

(deftest memoize-calls-once
  (let [n (atom 0)
        f (memoize (fn [x y] (swap! n inc) (reduce + y x)))]
    (is (= [13 13 13 23] [(f (map inc [0 1]) 10) (f (range 1 3) 10) (f [1 2] 10) (f (list 1 2) 20)]))
    (is (= 2 @n))))

;; ── every kind of sequence, against a list and a vector of the same items, both ways ─────────────────────────────────
(def kinds
  "[what makes it, the sequence, its items as a vector]; each sequence is made anew by its fn"
  [["partition" #(first (partition 2 [1 2 3 4])) [1 2]]
   ["map" #(map inc [0 1]) [1 2]]
   ["map over two" #(map + [0 1] (list 1 1)) [1 2]]
   ["map-indexed" #(map-indexed (fn [i x] (+ i x)) [1 1]) [1 2]]
   ["mapcat" #(mapcat list [1] [2]) [1 2]]
   ["filter" #(filter odd? [1 2 3]) [1 3]]
   ["remove" #(remove odd? [1 2 4]) [2 4]]
   ["keep" #(keep {1 :a 3 :c} [1 2 3]) [:a :c]]
   ["for" #(for [x [1 2] y [:a]] [x y]) [[1 :a] [2 :a]]]
   ["range" #(range 3) [0 1 2]]
   ["range from" #(range 1 7 2) [1 3 5]]
   ["take" #(take 2 [1 2 3]) [1 2]]
   ["take of iterate" #(take 3 (iterate inc 1)) [1 2 3]]
   ["take of cycle" #(take 3 (cycle [1 2])) [1 2 1]]
   ["take-while" #(take-while pos? [1 2 0 3]) [1 2]]
   ["drop" #(drop 1 [1 2 3]) [2 3]]
   ["drop-while" #(drop-while neg? [-1 2 3]) [2 3]]
   ["butlast" #(butlast [1 2 3]) [1 2]]
   ["reverse" #(reverse [1 2 3]) [3 2 1]]
   ["rseq" #(rseq [1 2 3]) [3 2 1]]
   ["sort" #(sort [3 1 2]) [1 2 3]]
   ["sort-by" #(sort-by - [3 1 2]) [3 2 1]]
   ["rest of a vector" #(rest [1 2 3]) [2 3]]
   ["rest of a list" #(rest (list 1 2 3)) [2 3]]
   ["next" #(next [1 2 3]) [2 3]]
   ["concat" #(concat [1] (list 2) (range 1)) [1 2 0]]
   ["interleave" #(interleave [1 2] [:a :b]) [1 :a 2 :b]]
   ["interpose" #(interpose 0 [1 2]) [1 0 2]]
   ["repeat" #(repeat 2 :x) [:x :x]]
   ["repeatedly" #(repeatedly 2 (fn [] "s")) ["s" "s"]]
   ["keys" #(keys {:a 1 :b 2}) [:a :b]]
   ["vals" #(vals {:a 1 :b 2}) [1 2]]
   ["cons" #(cons 1 [2]) [1 2]]
   ["cons on a lazy one" #(cons 0 (map inc [0 1])) [0 1 2]]
   ["lazy-seq" #(lazy-seq [1 2]) [1 2]]
   ["seq of a vector" #(seq [1 2]) [1 2]]
   ["seq of a subvec" #(seq (subvec [0 1 2 3] 1 3)) [1 2]]
   ["seq of a string" #(seq "ab") [\a \b]]
   ["seq of a map" #(seq {:a 1}) [[:a 1]]]
   ["sequence of a transducer" #(sequence (map inc) [0 1]) [1 2]]
   ["seq of a long array" #(seq (long-array [1 2])) [1 2]]
   ["seq of a double array" #(seq (double-array [1 2])) [1.0 2.0]]
   ["seq of an object array" #(seq (object-array [:a nil])) [:a nil]]
   ["map over an array" #(map inc (int-array [0 1])) [1 2]]
   ["split-lines" #(str/split-lines "a\nb") ["a" "b"]]
   ["re-seq" #(re-seq #"[a-z]+" "ab cd") ["ab" "cd"]]
   ["distinct" #(distinct [1 1 2]) [1 2]]
   ["flatten" #(flatten [1 [2 [3]]]) [1 2 3]]
   ["list" #(list 1 2) [1 2]]
   ["list*" #(list* 1 [2 3]) [1 2 3]]])

(defn- answers
  "what the key operations answer for the sequence s, where v is the vector of its items and s2 the same sequence made anew"
  [s s2 v]
  (let [l (apply list v)
        other (conj v :other)
        m {s :hit}
        ks #{s}]
    [(contains? ks s2) (contains? ks v) (contains? ks l) (contains? #{v} s2) (contains? #{l} s2) (contains? ks other)
     (get m s2) (get m v) (get m l) (get {v :hit} s2) (get {l :hit} s2) (get m other :none)
     (m s2) (ks v) (count (set [s s2 v l other]))
     (count (conj ks s2 v l)) (count (assoc m s2 1 v 2 l 3)) (get (assoc m s2 1 v 2) l)
     (count (dissoc m s2)) (count (dissoc m v)) (count (dissoc {v 1} s2)) (count (dissoc m other))
     (count (disj ks s2)) (count (disj ks l)) (count (disj #{v} s2)) (count (disj ks other))
     (= m {s2 :hit}) (= m {v :hit}) (= ks #{s2}) (= #{v} ks) (= (hash ks) (hash #{v}))
     (count (hash-set s s2)) (count (merge m {s2 1} {l 2})) (get (hash-map s2 :hit) v)]))

(deftest every-kind-of-sequence
  (doseq [[what make v] kinds]
    (testing what
      (is (= [true true true true true false
              :hit :hit :hit :hit :hit :none
              :hit v 2
              1 1 2
              0 0 0 1
              0 0 0 1
              true true true true true
              1 1 :hit]
             (answers (make) (make) v))
          what))))

(deftest a-transient-too
  (let [m (persistent! (-> (transient {}) (assoc! (map inc [0 1]) :a) (assoc! (range 1 3) :b) (assoc! [3] :c)))
        s (persistent! (-> (transient #{}) (conj! (map inc [0 1])) (conj! (range 1 3)) (conj! (list 1 2))))]
    (is (= {[1 2] :b [3] :c} m))
    (is (= 2 (count m)))
    (is (= 1 (count s)))
    (is (= 1 (count (persistent! (dissoc! (transient m) (take 2 [1 2 3]))))))
    (is (= 0 (count (persistent! (disj! (transient s) (take 2 [1 2 3]))))))))

(deftest a-large-map
  (let [m (into {} (map (fn [i] [(range i) i]) (range 60)))
        ks (into #{} (map (fn [i] (map inc (range i))) (range 60)))]
    (is (= 60 (count m) (count ks)))
    (is (every? (fn [i] (= i (get m (vec (range i))) (get m (map identity (range i))))) (range 60)))
    (is (= 60 (count (into m (map (fn [i] [(vec (range i)) i]) (range 60))))))
    (is (every? (fn [i] (contains? ks (vec (range 1 (inc i))))) (range 60)))
    (is (= 0 (count (reduce (fn [m i] (dissoc m (filter nat-int? (range i)))) m (range 60)))))))

;; ── what is not the same key ─────────────────────────────────────────────────────────────────────────────────────────
(deftest what-stays-apart
  (testing "an empty sequence is (), not nil"
    (is (contains? #{()} (filter odd? [2])))
    (is (contains? #{[]} (rest [1])))
    (is (contains? #{(map inc [])} ()))
    (is (= 1 (count (set [() [] (map inc nil) (rest [1]) (take 0 [1])]))))
    (is (not (contains? #{nil} (rest [1]))))
    (is (not (contains? #{(map inc nil)} nil)))
    (is (contains? #{nil} (seq [])))
    (is (= {nil 1 [] 2} {(seq []) 1 (rest [1]) 2})))
  (testing "nil inside"
    (is (contains? #{[nil]} (map identity [nil])))
    (is (= 3 (count (set [(map identity [nil]) (map identity []) (map identity [nil nil]) [nil] [] [nil nil]])))))
  (testing "a set, a map, a string and a number with the same items"
    (is (not (contains? #{#{1 2}} (map identity [1 2]))))
    (is (not (contains? #{(map identity [1 2])} #{1 2})))
    (is (not (contains? #{{} #{}} (map inc []))))
    (is (not (contains? #{{:a 1}} (seq {:a 1}))))
    (is (not (contains? #{"ab"} (seq "ab"))))
    (is (not (contains? #{(seq "ab")} "ab")))
    (is (not (contains? #{["a" "b"]} (seq "ab"))))
    (is (not (contains? #{1} (range 1 2)))))
  (testing "order, length and the kind of a number count"
    (is (= 4 (count (set [(range 2) (reverse (range 2)) (range 3) (map double (range 2))]))))
    (is (contains? #{[0.0 1.0]} (map double (range 2)))))
  (testing "a Java array is still itself, its seq is not"
    (let [a (long-array [1 2]) b (long-array [1 2])]
      (is (= [true false false] [(contains? #{a} a) (contains? #{a} b) (contains? #{a} (seq a))]))
      (is (= [true 1] [(contains? #{(seq a)} (seq b)) (count (set [(seq a) (seq b) [1 2]]))]))))
  (testing "a function and an atom are still themselves"
    (let [a (atom (range 2)) b (atom (range 2)) f (fn [] 1) g (fn [] 1)]
      (is (= [true false 2] [(contains? #{a} a) (contains? #{a} b) (count (set [a b a]))]))
      (is (= [true false 2] [(contains? #{f} f) (contains? #{f} g) (count (set [f g f]))])))))

;; ── inside another collection ────────────────────────────────────────────────────────────────────────────────────────
(deftest nested
  (testing "in a vector, a list, a map's value, a map's key, a set, another sequence"
    (is (= 1 (count (set [[(range 3)] [(range 3)] [[0 1 2]] (list (list 0 1 2)) (map identity [(range 3)])]))))
    (is (= :v (get {[(map inc [1])] :v} [(map inc [1])])))
    (is (= :v (get {[:k (rest [1 2])] :v} [:k '(2)])))
    (is (= :v (get {(list :k (rest [1 2])) :v} [:k [2]])))
    (is (= 1 (count (set [{(range 3) 1} {(range 3) 1} {[0 1 2] 1}]))))
    (is (= 1 (count (set [{:a (range 3)} {:a (range 3)} {:a [0 1 2]}]))))
    (is (= 1 (count (set [#{(range 3)} #{(range 3)} #{[0 1 2]}]))))
    (is (= 2 (count (set [{:a (range 3)} {:a (range 2)} {:a [0 1]}]))))
    (is (contains? #{[[1] [2]]} (map list [1 2])))
    (is (contains? #{(map #(map inc [%]) [0 1])} [[1] [2]]))
    (is (contains? #{(partition 2 (partition 2 (range 8)))} [[[0 1] [2 3]] [[4 5] [6 7]]])))
  (testing "through a path"
    (is (= 5 (get-in {(range 2) {(range 3) 5}} [[0 1] (map identity [0 1 2])])))
    (is (= {[0 1] {[0] 2}} (update-in {(range 2) {(range 1) 1}} [(map identity [0 1]) [0]] inc)))
    (is (= {[1 2] :a} (select-keys {[1 2] :a [3] :b} [(map inc [0 1])])))
    (is (= [[1 2] :v] (find {[1 2] :v} (map inc [0 1]))))))

;; ── a literal whose key runs the program's code while the map or the set is built ─────────────────────────────────────
(defrecord Holder [xs])

(defn- own-literals [x] (let [m {:a x :b 2 :c 3} s #{:a :b x}] (if (contains? s :b) (get m :a) :wrong)))

(defn- wide-literals [x]
  (let [m {:a x :b 2 :c 3 :d 4 :e (str x) :f [x]} s #{:p x "q" [x] :r}]
    (if (= [6 5 "q"] [(count m) (count s) (s "q")]) (get m :a) :wrong)))

(deftest a-literal-with-sequence-keys
  (dotimes [_ 3]
    (is (= {[1 2] :p :a 1 [3] :q}
           {(map own-literals [1 2]) :p :a 1 (map own-literals [3]) :q}))
    (is (= {[1 2] :p :a 1 [3] :q :b 2 [4 5] :r :c 3 [] :s :d 4 [6] :t :e 5}
           {(map own-literals [1 2]) :p :a 1 (map own-literals [3]) :q :b 2 (map own-literals [4 5]) :r :c 3
            (map own-literals []) :s :d 4 (map own-literals [6]) :t :e 5}))
    (is (= #{[1 2] :a [3] :b} #{(map own-literals [1 2]) :a (map own-literals [3]) :b})))
  (testing "the sequence builds literals of four pairs and more, one of them with such a key of its own"
    (dotimes [_ 3]
      (is (= {[1 2] :p :b 2 :c 3 [3] :q :e 5} {(map wide-literals [1 2]) :p :b 2 :c 3 (map wide-literals [3]) :q :e 5}))
      (is (= #{[1 2] :b :c [3] "e"} #{(map wide-literals [1 2]) :b :c (map wide-literals [3]) "e"}))
      (is (= {[4 5] :p :b 2 :c 3 :d 4}
             {(map (fn [x] (+ (count {(map wide-literals [x]) 1 :b x :c 3 :d 4}) (- x 1))) [1 2]) :p :b 2 :c 3 :d 4}))))
  (testing "a record's field"
    (is (contains? #{(->Holder (range 2))} (->Holder [0 1])))
    (is (= 1 (count (set [(->Holder (map own-literals [0 1])) (->Holder (list 0 1))]))))
    (is (= :v (get {{:xs (->Holder (range 2))} :v} {:xs (->Holder [0 1])})))))

;; ── the map afterwards ───────────────────────────────────────────────────────────────────────────────────────────────
(deftest the-map-afterwards
  (let [m (assoc {} (map inc [0 1]) :a (range 2) :b (list 9) :c)]
    (is (= [[1 2] [0 1] [9]] (keys m)))
    (is (= [:a :b :c] (vals m)))
    (is (= [2 3] (map inc (first (keys m)))))
    (is (= [[1 2] [9]] (keys (dissoc m [0 1]))))
    (is (= [[[1 2] :z] [[0 1] :b] [[9] :c]] (seq (assoc m [1 2] :z))))
    (is (= 13 (reduce-kv (fn [n k v] (reduce + n k)) 0 m)))))

(deftest a-set-gives-its-member-back-as-it-was
  (let [s #{(map inc [0 1])}]
    (is (= "#{(1 2)}" (pr-str s)))
    (is (seq? (first s)))
    (is (= [0 1 2] (conj (first s) 0)) "conj onto a sequence puts in front")
    (is (seq? (first (conj s [1 2]))) "an equal member keeps the one that is there")
    (is (vector? (first (conj #{[1 2]} (map inc [0 1])))))))

(deftest a-key-is-realised-once
  (let [n (atom 0)
        s (map (fn [x] (swap! n inc) x) (list 1 2))
        m {s :v}]
    (is (= [:v :v true 1] [(get m s) (get m [1 2]) (contains? #{s} s) (count (set [s s]))]))
    (is (= [1 2] s))
    (is (= 2 @n))))

;; ── a sequence whose items throw ─────────────────────────────────────────────────────────────────────────────────────
(defn- broken [] (map (fn [x] (if (= x 2) (throw (ex-info "item two" {:x x})) x)) (list 1 2 3)))

(deftest items-that-throw
  (let [m {[1 2 3] :v}
        s #{[1 2 3]}
        said (fn [f] (try (f) :nothing (catch clojure.lang.ExceptionInfo e [(ex-message e) (ex-data e)])))]
    (is (= ["item two" {:x 2}] (said #(get m (broken)))))
    (is (= ["item two" {:x 2}] (said #(assoc m (broken) 1))))
    (is (= ["item two" {:x 2}] (said #(contains? s (broken)))))
    (is (= ["item two" {:x 2}] (said #(conj s (broken)))))
    (is (= ["item two" {:x 2}] (said #(set [[1 2 3] (broken)]))))
    (is (= ["item two" {:x 2}] (said #(frequencies [[1 2 3] (broken)]))))
    (is (= ["item two" {:x 2}] (said #(conj s [(broken)]))))
    (testing "in a literal, and the literals after it are right"
      (dotimes [_ 20]
        (is (= ["item two" {:x 2}] (said (fn [] #{:a (broken) :b}))))
        (is (= ["item two" {:x 2}] (said (fn [] {:a 1 [1 2 3] 2 (broken) 3})))))
      (is (= {[1 2] :p :a 1 [3] :q} {(map own-literals [1 2]) :p :a 1 (map own-literals [3]) :q}))
      (is (= #{[1 2] :a} #{(map own-literals [1 2]) :a})))
    (testing "and the map and the set are as they were"
      (is (= [{[1 2 3] :v} :v] [m (get m (map inc [0 1 2]))]))
      (is (= [#{[1 2 3]} true] [s (contains? s (map inc [0 1 2]))])))))

;; ── the maps made of such keys ───────────────────────────────────────────────────────────────────────────────────────
(deftest printing-the-map
  (is (= {[1 2] 2 [2 1] 2} (read-string (pr-str (frequencies (partition 2 1 [1 2 1 2 1]))))))
  (is (= {[\a \b \c] ["abc" "cab" "bca"]} (read-string (pr-str (group-by sort ["abc" "cab" "bca"])))))
  (is (= {[[1] [2]] 1} (read-string (pr-str {(map list [1 2]) 1})))))

(deftest one-entry-for-equal-items
  (is (= [1 2] [(count (hash-map (range 2) 1 [0 1] 2)) (get (hash-map (range 2) 1 [0 1] 2) (list 0 1))]))
  (is (= [1 1] [(count (hash-map [0 1] 2 (range 2) 1)) (get (hash-map [0 1] 2 (range 2) 1) (list 0 1))]))
  (is (= {[0 1] 2} (assoc {(range 2) 1} [0 1] 2) (assoc {[0 1] 1} (range 2) 2)))
  (is (= {[0 1] 2} (zipmap [(range 2) [0 1]] [1 2]) (into {} [[(range 2) 1] [[0 1] 2]])))
  (is (= {[0 1] 3} (merge-with + {(range 2) 1} {[0 1] 2}))))

(deftest map-functions
  (is (= {[0 1] 3 [9] 2 [8] 4} (merge {(range 2) 1 [9] 2} {[0 1] 3 (map identity [8]) 4})))
  (is (= {[0 1] 3 [9] 2} (merge {[0 1] 1 [9] 2} {(range 2) 3})))
  (is (= {[0 1] 1} (select-keys {(range 2) 1 (range 3) 2} [[0 1] [7]])))
  (is (= {2 1 3 2} (update-keys {(range 2) 1 (range 3) 2} count)))
  (is (= {[0] :a [0 1] :b} (update-keys {1 :a 2 :b} range)))
  (is (= {[0 1] 2 [0 1 2] 3} (update-vals {(range 2) 1 (range 3) 2} inc)))
  (is (= {[0 1] :new [5] :five} (into {[0 1] :old} [[(range 2) :new] [(filter odd? [4 5]) :five]])))
  (is (= {[0 1] :a} (set/map-invert {:a (range 2)})))
  (is (= [true true false false]
         [(= {(range 2) 1} {[0 1] 1}) (= {[0 1] 1} {(range 2) 1}) (= {(range 2) 1} {[0 1] 2}) (= {(range 2) 1} {(range 3) 1})]))
  (is (= (hash {(range 2) 1}) (hash {[0 1] 1}) (hash {(list 0 1) 1}))))

(deftest called-as-values
  (let [m {(range 2) :hit :pad 1} v {[0 1] :hit :pad 1}]
    (is (= [:hit :hit :hit :hit] (map get [m m v v] [(range 2) [0 1] (range 2) (list 0 1)])))
    (is (= [:hit :hit] [(apply get [v (range 2)]) (apply get m [[0 1] :none])]))
    (is (= [true true false] [(apply contains? [v (range 2)]) (apply contains? [m [0 1]]) (apply contains? [m (range 3)])]))
    (is (= [:hit :hit] [(get-in {:a v} [:a (range 2)]) (some v [(range 3) (range 2)])]))
    (is (= [:hit :hit :hit] [(val (find v (range 2))) (val (find m [0 1])) (apply v [(range 2)])]))
    (is (= [2 2 [:hit]] [(count (apply assoc m [[0 1] :b])) (count (apply assoc v [(range 2) :b])) (map v (list (range 2)))]))
    (is (= {:pad 1} (apply dissoc m [[0 1]]) (apply dissoc v [(range 2)]) (reduce dissoc v [(range 2)])))
    (is (= {[0 1] :hit! :pad 1} (update m [0 1] #(keyword (str (name %) "!"))) (update v (range 2) #(keyword (str (name %) "!")))))))

;; `=`, printing and merge-with look one map's keys up in the other by the compiler's own key maker (leg:k.tkr), a map's
;; writes by $k7tokey: a key written by the one is read by the other, both ways round
(deftest one-map-read-by-the-other
  (doseq [n [1 3 20]]
    (let [with (fn [f] (reduce (fn [m i] (assoc m (f i) i)) {} (range n)))
          lazy (with (fn [i] (range (inc i)))) vecs (with (fn [i] (vec (range (inc i))))) lists (with (fn [i] (apply list (range (inc i)))))
          in-a-vector (with (fn [i] [:k (map inc (range i))])) vectors (with (fn [i] [:k (mapv inc (range i))]))
          twice (into {} (map (fn [i] [(vec (range (inc i))) (* 2 i)]) (range n)))]
      (is (= [true true true true true true]
             [(= lazy vecs) (= vecs lazy) (= lists lazy) (= lazy lists) (= in-a-vector vectors) (= vectors in-a-vector)]))
      (is (= [false false] [(= lazy (dissoc vecs [0])) (= vecs (assoc lazy (range 1) :other))]))
      (is (= vecs (read-string (pr-str lazy)) (read-string (pr-str vecs))))
      (is (= vectors (read-string (pr-str in-a-vector))))
      (is (= twice (merge-with + lazy vecs) (merge-with + vecs lazy) (merge-with + lists lazy)))
      (is (= #{lazy} #{vecs}))
      (is (= [:in :in] [(get {lazy :in} vecs) (get {vecs :in} lazy)])))))

;; each level of a nested sequence is copied once: with two copies a level this would not end
(deftest a-deep-key
  (let [deep (fn [n wrap] (reduce (fn [k _] (wrap k)) 1 (range n)))
        lazy (fn [k] (map identity [k]))]
    (is (= [:v :v] [(get {(deep 40 list) :v} (deep 40 vector)) (get {(deep 40 vector) :v} (deep 40 lazy))]))
    (is (= [:v nil] [(get {(deep 40 lazy) :v} (deep 40 list)) (get {(deep 40 lazy) :v} (deep 39 list))]))
    (testing "vectors and maps around one sequence"
      (doseq [wrap [(fn [k] [k]) (fn [k] {:a k}) (fn [k] [0 nil [k]]) (fn [k] (list [k]))] n [1 2 30]]
        (let [around (fn [n k] (reduce (fn [k _] (wrap k)) k (range n)))]
          (is (= [:v :v nil] (map #(get {(around n (map inc [0 1])) :v} %) [(around n [1 2]) (around n (list 1 2)) (around n [1 3])]))))))))

(deftest nil-among-the-items
  (is (= [true true true] (map #(contains? #{[nil]} %) [(map identity [nil]) (seq (object-array [nil])) (rest [0 nil])])))
  (is (= [true true true] (map #(contains? #{(map identity [1 nil])} %) [[1 nil] (list 1 nil) (next [0 1 nil])])))
  (is (= 1 (count (set [[nil 1] (list nil 1) (cons nil [1]) (map identity [nil 1]) (seq [nil 1]) (vector (first []) 1)]))))
  (is (not (contains? #{(map identity [nil])} [false]))))

(deftest ordinary-writes-after-keys-that-threw
  (let [quiet (fn [f] (dotimes [_ 25] (try (f) (catch clojure.lang.ExceptionInfo e :thrown))))
        a 1]
    ;; Clojure's map of eight pairs or fewer does not read a key it need not compare, so whether these throw is not said here
    (quiet (fn [] {(broken) a}))
    (quiet (fn [] {:a a (broken) 2 :c 3}))
    (quiet (fn [] {:a a :b 2 :c 3 (broken) 4 :e 5}))
    (quiet (fn [] #{:a a (broken) "s"}))
    (quiet (fn [] (hash-map :a a (broken) 2)))
    (let [m (reduce (fn [m i] (assoc m i (str i))) {} (range 10000))]
      (is (= 10000 (count m)))
      (is (every? (fn [i] (= (str i) (get m i))) (range 10000))))
    (is (= {:a 1 [0 1] 2 :c 3 :d 4 :e 5} {:a a (range 2) 2 :c 3 :d 4 :e 5}))))
