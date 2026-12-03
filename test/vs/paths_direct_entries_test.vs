(ns paths-direct-entries-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Wave 8, the path levers, Stage A (docs/perf-research/impl/PATHS.md): core.vs's entries for nth, get, first / next /
;; rest / seq, deref, reset! and reduce ask the receiver's KIND first — one boolean kernel row a kind — and reach their
;; generic ladder only for a value no direct arm claims. This file pins what each direct arm must keep: the answers and
;; the throws of the ladder it stands in front of. Every assertion holds on the pair before the change (main
;; 9f7d6d5672) and on JVM Clojure 1.12 unless its line says otherwise. No Java interop (a bare probe pair resolves no
;; Java shim); thunks are `(fn [] …)`.

(defrecord R [a b])

(defn- caught
  "[:returned v] when thunk f returns v, [:threw m] when it throws — m the thrown value's ex-message"
  [f]
  (try [:returned (f)] (catch :default e [:threw (ex-message e)])))

(defn- threw? [f] (= :threw (first (caught f))))

(deftest nth-asks-the-receiver-first
  (testing "a string at an integer index: its char, the bounds' throw, the not-found"
    (is (= \a (nth "abc" 0)))
    (is (= \c (nth "abc" 2)))
    (is (= [:threw "Index 3 out of bounds for length 3"] (caught (fn [] (nth "abc" 3)))))
    (is (= [:threw "Index 5 out of bounds for length 3"] (caught (fn [] (nth "abc" 5)))))
    (is (threw? (fn [] (nth "abc" -1))))
    (is (threw? (fn [] (nth "" 0))))
    (is (= \b (nth "abc" 1 :nf)))
    (is (= :nf (nth "abc" 3 :nf)))
    (is (= :nf (nth "abc" -1 :nf)))
    (is (= :nf (nth "" 0 :nf))))
  (testing "a string past ASCII: the index counts chars, a pair is two"
    (let [s (str "h" "é" "llo")]
      (is (= 5 (count s)))
      (is (= \h (nth s 0)))
      (is (= "é" (str (nth s 1))))
      (is (= \l (nth s 2)))
      (is (= \o (nth s 4)))
      (is (threw? (fn [] (nth s 5)))))
    (let [s (str "a" "😀" "z")]
      (is (= 4 (count s)))
      (is (= \a (nth s 0)))
      (is (= \z (nth s 3)))
      (is (= :nf (nth s 4 :nf)))))
  (testing "a long string: every index reads its own char"
    (let [s (apply str (map (fn [i] (if (= 0 (rem i 7)) "a" "b")) (range 1000)))]
      (is (= 143 (loop [i 0 n 0] (if (< i 1000) (recur (inc i) (if (= (nth s i) \a) (inc n) n)) n))))
      (is (= \a (nth s 994)))
      (is (= \b (nth s 999)))
      (is (threw? (fn [] (nth s 1000))))))
  (testing "a string at an index that is no integer keeps the ladder's answer"
    (is (threw? (fn [] (nth "abc" :k))))
    (is (threw? (fn [] (nth "abc" nil))))
    (is (threw? (fn [] (nth "abc" "1")))))
  (testing "a vector"
    (is (= 20 (nth [10 20 30] 1)))
    (is (= [:threw "nth: index out of bounds: 5"] (caught (fn [] (nth [1 2] 5)))))
    (is (= [:threw "nth: index out of bounds: -1"] (caught (fn [] (nth [1 2] -1)))))
    (is (= :nf (nth [1 2] 5 :nf)))
    (is (= :nf (nth [1 2] -1 :nf)))
    (is (nil? (nth [nil 2] 0 :nf)))
    (is (= 999 (nth (vec (range 1000)) 999)))
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth [1 2] :k))))))
  (testing "the other receivers at an integer index"
    (is (= 3 (nth (list 1 2 3) 2)))
    (is (= 3 (nth (range 10) 3)))
    (is (= 3 (nth (map inc [1 2 3]) 1)))
    (is (= 2 (nth (subvec [0 1 2 3] 1 3) 1)))
    (is (nil? (nth nil 0)))
    (is (= :nf (nth nil 3 :nf)))
    (is (= [:threw "nth: unsupported collection type 0xed"] (caught (fn [] (nth {:a 1} 0)))))
    (is (= [:threw "nth: can't apply to number"] (caught (fn [] (nth 42 0)))))))

(deftest get-takes-an-integer-key-straight-to-the-probe
  (testing "a plain map"
    (let [m {1 :one 2 :two 70000 :big 0 nil -3 :neg}]
      (is (= :one (get m 1)))
      (is (= :big (get m 70000)))
      (is (= :neg (get m -3)))
      (is (nil? (get m 5)))
      (is (= :nf (get m 5 :nf)))
      (is (nil? (get m 0 :nf)))
      (is (= :two (m 2)))
      (is (nil? (get m 1.0)))
      (is (nil? (get m "1")))
      (is (nil? (get m :one))))
    (let [m (zipmap (range 1000) (range 1000))]
      (is (= 499500 (loop [i 0 a 0] (if (< i 1000) (recur (inc i) (+ a (get m i))) a))))
      (is (nil? (get m 1000)))
      (is (= :nf (get m -1 :nf)))))
  (testing "a record, a set, a sorted map, a sorted set"
    (is (nil? (get (R. 1 2) 5)))
    (is (= :nf (get (R. 1 2) 5 :nf)))
    (is (= 2 (get #{1 2 3} 2)))
    (is (nil? (get #{1 2 3} 9)))
    (is (= :nf (get #{1 2 3} 9 :nf)))
    (is (= :b (get (sorted-map 1 :a 2 :b) 2)))
    (is (nil? (get (sorted-map 1 :a 2 :b) 3)))
    (is (= 2 (get (sorted-set 1 2 3) 2)))
    (is (nil? (get (sorted-set 1 2 3) 9))))
  (testing "the receivers that are no map"
    (is (= 20 (get [10 20 30] 1)))
    (is (nil? (get [10 20] 5)))
    (is (= :nf (get [10 20] 5 :nf)))
    (is (= \b (get "abc" 1)))
    (is (nil? (get "abc" 7)))
    (is (nil? (get nil 1)))
    (is (= :nf (get nil 1 :nf)))
    (is (nil? (get 5 1)))
    (is (nil? (get (list 1 2 3) 1))))
  (testing "a key by identity is still read through the map's own lookup"
    (let [a (atom 1) f (fn [x] x)
          m (assoc (assoc {1 :one :k :kw} a :atom) f :fn)]
      (is (= :atom (get m a)))
      (is (= :fn (get m f)))
      (is (= :one (get m 1)))
      (is (= :kw (get m :k)))
      (is (nil? (get m (atom 1))))
      (is (= :nf (get m (fn [x] x) :nf)))))
  (testing "the readers that go through the member (get-in, update, select-keys, destructuring)"
    (is (= 1 (get-in {:a {:b 1}} [:a :b])))
    (is (= :x (get-in {1 {2 :x}} [1 2])))
    (is (nil? (get-in {1 {2 :x}} [1 3])))
    (is (= {:a 2} (update {:a 1} :a inc)))
    (is (= {1 2} (update {1 1} 1 inc)))
    (is (= {:a 1} (select-keys {:a 1 :b 2} [:a])))
    (is (= {1 :x} (select-keys {1 :x 2 :y} [1 7])))
    (is (= [1 2 nil] (let [{:keys [a b c]} {:a 1 :b 2}] [a b c])))
    (is (= [5 2] (let [{:keys [a b]} (R. 5 2)] [a b])))
    (is (= 3 (count (assoc {1 :a 2 :b} 3 :c))))
    (is (true? (contains? {1 :a} 1)))
    (is (false? (contains? {1 :a} 2)))))

(deftest seq-entries-ask-the-receiver-first
  (testing "a list"
    (is (= 1 (first (list 1 2 3))))
    (is (nil? (first (list))))
    (is (nil? (first (list nil 2))))
    (is (= [2 3] (next (list 1 2 3))))
    (is (nil? (next (list 1))))
    (is (nil? (next (list))))
    (is (= [2 3] (rest (list 1 2 3))))
    (is (= [] (rest (list 1))))
    (is (= [] (rest (list))))
    (is (list? (rest (list 1 2))))
    (is (nil? (seq (list))))
    (is (= [1 2] (seq (list 1 2))))
    (is (= 0 (first (cons 0 (list 1 2)))))
    (is (= [1 2] (next (cons 0 (list 1 2)))))
    (is (= [2 3] (next (conj (list 2 3) 1))))
    (is (= 3 (first (into (list) [1 2 3]))))
    (is (= 3 (first (reverse [1 2 3]))))
    (is (= 499500 (loop [s (seq (apply list (range 1000))) a 0] (if s (recur (next s) (+ a (first s))) a))))
    (is (= 1000 (loop [s (apply list (range 1000)) n 0] (if (seq s) (recur (rest s) (inc n)) n)))))
  (testing "a list one of whose items cannot sit inline in a node"
    (let [big (apply str (repeat 400 "x"))
          l (list big 2 3)]
      (is (= big (first l)))
      (is (= [2 3] (next l)))
      (is (= [2 3] (rest l)))
      (is (= 3 (count (seq l))))
      (is (list? l))))
  (testing "a vector"
    (is (= 1 (first [1 2 3])))
    (is (nil? (first [])))
    (is (nil? (first [nil 1])))
    (is (= [2 3] (next [1 2 3])))
    (is (nil? (next [1])))
    (is (nil? (next [])))
    (is (= [] (rest [1])))
    (is (= [] (rest [])))
    (is (nil? (seq [])))
    (is (= [1 2 3] (seq [1 2 3])))
    (is (= 2 (first (subvec [1 2 3 4] 1 3))))
    (is (= 4950 (loop [s (seq (vec (range 100))) a 0] (if s (recur (next s) (+ a (first s))) a))))
    (is (counted? (seq [1 2 3]))))
  (testing "a delayed seq"
    (is (= 2 (first (map inc [1 2 3]))))
    (is (= [3 4] (next (map inc [1 2 3]))))
    (is (= [3 4] (rest (map inc [1 2 3]))))
    (is (= 0 (first (range 5))))
    (is (nil? (next (range 1))))
    (is (nil? (first (lazy-seq nil))))
    (is (nil? (seq (lazy-seq nil))))
    (is (= [] (rest (lazy-seq nil))))
    (is (= 1 (first (lazy-seq [1 2]))))
    (is (= [2] (next (lazy-seq (list 1 2)))))
    (is (= 1 (first (filter odd? (range 10)))))
    (is (= 5050 (loop [s (seq (map inc (vec (range 100)))) a 0] (if s (recur (next s) (+ a (first s))) a)))))
  (testing "a string's seq is its chars and is not counted"
    (is (= \a (first "abc")))
    (is (= [\b \c] (next "abc")))
    (is (nil? (seq "")))
    (is (= [\a \b \c] (seq "abc")))
    (is (not (counted? (seq "abc"))))
    (is (= 100 (count (seq (apply str (repeat 100 "q"))))))
    (is (= 100 (loop [s (seq (apply str (repeat 100 "q"))) n 0] (if s (recur (next s) (if (= \q (first s)) (inc n) n)) n)))))
  (testing "a map, a set, nil, and a value with no seq"
    (is (= [:a 1] (first {:a 1})))
    (is (nil? (next {:a 1})))
    (is (= 7 (first #{7})))
    (is (nil? (first nil)))
    (is (nil? (next nil)))
    (is (= [] (rest nil)))
    (is (nil? (seq nil)))
    (is (= [:threw "Don't know how to create ISeq from: java.lang.Long"] (caught (fn [] (first 5)))))
    (is (threw? (fn [] (seq 5))))))

(deftest deref-asks-for-an-atom-first
  (is (= 7 @(atom 7)))
  (is (nil? @(atom nil)))
  (is (= {:a 1} @(atom {:a 1})))
  (is (= 7 @(volatile! 7)))
  (is (= 3 @(delay (+ 1 2))))
  (is (= 5 @(reduced 5)))
  (is (= 9 (let [p (promise)] (deliver p 9) @p)))
  (is (= 42 @@(future 42)))
  (is (threw? (fn [] (deref nil))))
  (is (threw? (fn [] (deref {:a 1}))))
  (is (threw? (fn [] (deref 5))))
  (is (= 4950 (let [a (atom 1)] (loop [i 0 s 0] (if (< i 100) (do (reset! a i) (recur (inc i) (+ s @a))) s))))))

(deftest reset-writes-a-plain-atom-directly
  (testing "an atom and a volatile with no validator and no watch"
    (let [a (atom 0)]
      (is (= 5 (reset! a 5)))
      (is (= 5 @a))
      (is (nil? (reset! a nil)))
      (is (nil? @a))
      (is (= {:k [1 2]} (reset! a {:k [1 2]})))
      (is (= {:k [1 2]} @a))
      (is (= 99999 (loop [i 0] (if (< i 100000) (do (reset! a i) (recur (inc i))) @a)))))
    (let [v (volatile! 0)]
      (is (= 5 (vreset! v 5)))
      (is (= 5 @v))))
  (testing "a validator still decides, and a rejected write leaves the value"
    (let [a (atom 0)]
      (is (= 4 (reset! a 4)))
      (set-validator! a even?)
      (is (= 2 (reset! a 2)))
      (is (= [:threw "Validator rejected reference state"] (caught (fn [] (reset! a 3)))))
      (is (= 2 @a))
      (set-validator! a nil)
      (is (= 3 (reset! a 3)))
      (is (= 3 @a))))
  (testing "a watch still sees every write, old then new"
    (let [a (atom 0) log (atom [])]
      (reset! a 1)
      (add-watch a :w (fn [k r o n] (swap! log conj [k o n])))
      (reset! a 2)
      (reset! a 3)
      (is (= [[:w 1 2] [:w 2 3]] @log))
      (remove-watch a :w)
      (reset! a 4)
      (is (= [[:w 1 2] [:w 2 3]] @log))
      (is (= 4 @a))))
  (testing "an operand that is no atom throws, and the next write still lands"
    (is (threw? (fn [] (reset! nil 1))))
    (is (threw? (fn [] (reset! {:a 1} 1))))
    (is (threw? (fn [] (reset! 5 1))))
    (let [a (atom 0)]
      (is (= 1999 (loop [i 0] (if (< i 2000) (do (reset! a i) (recur (inc i))) @a)))))))

(deftest reduce-tells-a-reduced-from-its-accumulator
  (testing "reduced? of each kind"
    (is (true? (reduced? (reduced 1))))
    (is (true? (reduced? (reduced nil))))
    (is (true? (reduced? (reduced [1]))))
    (is (false? (reduced? 1)))
    (is (false? (reduced? 70000)))
    (is (false? (reduced? 1.5)))
    (is (false? (reduced? nil)))
    (is (false? (reduced? [1])))
    (is (false? (reduced? {:a 1})))
    (is (false? (reduced? #{1})))
    (is (false? (reduced? (list 1))))
    (is (false? (reduced? :k)))
    (is (false? (reduced? "s")))
    (is (false? (reduced? (R. 1 2))))
    (is (= 5 (unreduced (reduced 5))))
    (is (= 5 (unreduced 5)))
    (is (true? (reduced? (ensure-reduced 5)))))
  (testing "a reduced answer ends the walk with its value, whatever the value's kind"
    (is (= 3 (reduce (fn [a x] (if (> x 2) (reduced a) (+ a x))) 0 [1 2 3 4])))
    (is (= :k (reduce (fn [a x] (reduced :k)) 0 [1 2])))
    (is (nil? (reduce (fn [a x] (reduced nil)) 0 [1 2])))
    (is (= [7] (reduce (fn [a x] (reduced [x])) 0 [7 8])))
    (is (= {:x 7} (reduce (fn [a x] (reduced {:x x})) nil [7 8])))
    (is (= 0 (reduce (fn [a x] (reduced x)) :init [0 1])))
    (is (= 6 (reduce (fn [a x] (if (= x 4) (reduced a) (+ a x))) 0 (list 1 2 3 4 5))))
    (is (= 6 (reduce (fn [a x] (if (= x 4) (reduced a) (+ a x))) 0 (map identity [1 2 3 4 5])))))
  (testing "an accumulator of each kind is carried, never taken for a reduced"
    (is (= 499500 (reduce (fn [a x] (+ a x)) 0 (vec (range 1000)))))
    (is (= 499500 (reduce (fn [a x] (+ a x)) (vec (range 1000)))))
    (is (nil? (reduce (fn [a x] nil) nil [1 2 3])))
    (is (= [1 2 3] (reduce (fn [a x] (conj a x)) [] [1 2 3])))
    (is (= {1 1 2 2} (reduce (fn [a x] (assoc a x x)) {} [1 2])))
    (is (= #{1 2} (reduce (fn [a x] (conj a x)) #{} [1 2 1])))
    (is (= (list 3 2 1) (reduce (fn [a x] (conj a x)) (list) [1 2 3])))
    (is (= :k (reduce (fn [a x] :k) :z [1 2])))
    (is (= "123" (reduce (fn [a x] (str a x)) "" [1 2 3]))))
  (testing "every source keeps its walk"
    (is (= 6 (reduce + [1 2 3])))
    (is (= 0 (reduce + [])))
    (is (= :init (reduce (fn [a x] a) :init [])))
    (is (= 7 (reduce (fn [a x] (+ a x)) [7])))
    (is (= 6 (reduce (fn [a x] (+ a x)) 0 (list 1 2 3))))
    (is (= 6 (reduce (fn [a x] (+ a x)) (list 1 2 3))))
    (is (= "cba" (reduce (fn [a c] (str c a)) "" "abc")))
    (is (= 3 (reduce (fn [a e] (+ a (val e))) 0 {:a 1 :b 2})))
    (is (= 6 (reduce (fn [a x] (+ a x)) 0 #{1 2 3})))
    (is (= 10 (reduce (fn [a x] (+ a x)) 0 (range 5))))
    (is (= 9 (reduce (fn [a x] (+ a x)) 0 (map inc [1 2 3]))))
    (is (= 5 (reduce (fn [a x] (+ a x)) 0 (subvec [1 2 3 4] 1 3))))
    (is (= 6 (reduce (fn [a x] (+ a x)) 0 (seq [1 2 3]))))
    (is (= [1 2 3] (reduce conj [] (list 1 2 3))))
    (is (= 0 (reduce (fn [a x] (+ a x)) 0 nil)))))
