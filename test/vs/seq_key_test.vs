;; seq_key_test.vs — a seq keys a map or a set by its items, as `=` and `hash` read it: the rest list of a call, `rest`,
;; `map`, `sort` (src/vs/kernel/wasm/program_runtime.vs THE SEQ AS A KEY). Before, it keyed by where it sat, and nothing held
;; it there: a later call's rest list stood at the same address, and `(memoize f)` answered another argument's value.
;; Every expected value is Clojure 1.12.1's.
(ns vs.seq-key-test
  (:require [clojure.test :refer [deftest is testing]]))

(def names (vec (concat ["m.vs" "a.txt" (str "a" "x")] ["bb.txx" "ccc.t" "lib/one" "lib/two"] (map #(str "n" %) (range 200)))))
(defn sig [n] (str (count n) ":" n))
(defn wrong [f] (count (remove (fn [n] (= (f n) (sig n))) names)))
(def rest-of "a function read from an atom: its call packs the rest list, no caller builds it" (atom (fn [& r] r)))
(defn seqs "the same two items through every kind of seq" [a b]
  [(@rest-of a b) (apply (fn [x & r] r) 0 [a b]) (list a b) (map identity [a b]) (rest [0 a b]) (next [0 a b]) (seq [a b]) (cons a (lazy-seq [b]))
   (concat [a] [b]) (first (partition 2 [a b])) (take 2 [a b 0]) (drop 1 [0 a b]) (for [x [a b]] x) (sort [b a]) (reverse [b a])])

(deftest memoize-answers-its-own-argument
  (let [n (atom 0) f (memoize (fn [x] (swap! n inc) (sig x)))]
    (is (= [0 0 0] [(wrong f) (wrong f) (wrong f)]))
    (is (= (count names) @n) "each argument computed once"))
  (let [n (atom 0) f (memoize (fn [a b] (swap! n inc) [a b]))]
    (is (every? (fn [i] (= [i (inc i)] (f i (inc i)))) (concat (range 300) (range 300))))
    (is (= 300 @n))))

(deftest a-map-in-an-atom-keyed-by-the-rest-list
  (let [a (atom {}) f (fn [& k] (let [m @a] (if (contains? m k) (get m k) (let [v (apply sig k)] (swap! a assoc k v) v))))]
    (is (= [0 0] [(wrong f) (wrong f)]))
    (is (= (count names) (count @a))))
  (let [a (atom {}) f (fn [& k] (if-let [e (find @a k)] (val e) (let [v (apply sig k)] (swap! a assoc k v) v)))]
    (is (= [0 0] [(wrong f) (wrong f)]))))

(deftest a-seq-is-one-key-with-its-equals
  (let [ks (seqs 1 2) m {[1 2] :v}]
    (is (every? #(= :v (get m %)) ks))
    (is (every? #(= [:v :v] (let [m (assoc {} % :v)] [(get m [1 2]) (get m '(1 2))])) ks))
    (is (every? #(= {[1 2] :w} (assoc m % :w)) ks))
    (is (every? #(= {} (dissoc m %)) ks))
    (is (every? #(= {[1 2] [:v]} (update m % vector)) ks))
    (is (every? #(nil? (get m %)) (seqs 1 3)))))

(deftest sets-and-the-core-fns-over-them
  (let [ks (seqs 1 2)]
    (is (every? #(contains? #{[1 2]} %) ks))
    (is (every? #(= #{} (disj #{[1 2]} %)) ks))
    (is (= [1 1 1 1] [(count (set ks)) (count (distinct ks)) (count (group-by identity ks)) (count (zipmap ks (range)))]))
    (is (true? (= {[1 2] (count ks)} (frequencies ks))) "the map itself is not printed: before, its key named a block that was gone, and printing it trapped")
    (is (true? (= {[1 2] 2 [2 1] 2} (frequencies (partition 2 1 [1 2 1 2 1])))))
    (is (= [["ab" "ba"] ["cd"]] (sort-by count > (vals (group-by sort ["ab" "cd" "ba"])))))))

(deftest inside-another-key
  (let [ks (seqs 1 2)]
    (is (every? #(= :v (get {[[1 2] :x] :v} [% :x])) ks))
    (is (every? #(= :v (get (assoc {} [% :x] :v) [[1 2] :x])) ks))
    (is (every? #(= :v (get {{:k [1 2]} :v} {:k %})) ks))
    (is (every? #(contains? #{#{[1 2]}} #{%}) ks))))

(deftest no-items-and-no-seq
  (is (= [:e :e :e :e] [(get {[] :e} (map inc [])) (get {[] :e} (rest [1])) (get {(map inc []) :e} []) (get {(rest [1]) :e} ())]))
  (is (= [:nil :e] (let [m {nil :nil [] :e}] [(get m (@rest-of)) (get m (rest [1]))])) "a call with no rest arguments: nil, not the empty list")
  (let [n (atom 0) f (memoize (fn [& xs] [(swap! n inc) xs]))]
    (is (= [[1 nil] [2 [nil]] [1 nil] [2 [nil]]] [(f) (f nil) (f) (f nil)]))))

(deftest a-lazy-seq-is-realized-once
  (let [n (atom 0) s (map (fn [x] (swap! n inc) x) [1 2]) m (assoc {} s :v)]
    (is (= [:v :v :v 2] [(get m s) (get m [1 2]) (get m '(1 2)) @n]))
    (is (= [[1 2] 2] [s @n])))
  (let [n (atom 0) s (map (fn [x] (swap! n inc) x) (iterate inc 0)) k (take 5000 s) m {(vec (range 5000)) :v}]
    (is (= [:v :v] [(get m k) (get m k)]))
    (is (= [5000 5000] [(count k) @n]))
    (is (nil? (get m (take 4999 s))))))
