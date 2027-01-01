;; ONE TABLE OF THE EVERYDAY FUNCTIONS OVER THE NUMBERS WHERE THE REPRESENTATION CHANGES. A raw scalar ends at 65,535, an INT32
;; box at 2^31, a double is exact for integers to 2^53; a number a site holds unboxed is boxed anew for each call. Every
;; function here is asked with one number written out, given (plain, ^long, ^double), summed and carried by a loop, and must
;; answer what it answers for a small one. Every expected value is Clojure 1.12.0's (this file ran on it unchanged).
;; Why it exists: (str 100000 " rows") answered the number 100000 in a compiled program from the doors at the call
;; (2026-12-09) to 2026-12-25 (pair 7e9b17a4afec7c58). No test started a text of two arguments with such a number: they
;; start with a text, or with a number below 65,536, which has no box.
(ns boundary-numbers-test
  (:require [clojure.test :refer [deftest testing is]]))

(defn given [n]
  [(str n " x") (str n 1) (str n :k) (str n nil) (str n n) (str "x" n) (str n " " n)
   (get n 0) (get n 0 :nf) (get n :a :nf) (:a n) (:a n :nf) (get-in n [:a] :nf)
   (contains? #{n} n) (get {n :v} n :nf) (get (assoc {} n :v) n :nf) (= n (:k (assoc {:k 0} :k n))) (= [n n] (conj [n] n))
   (count (conj #{n} n)) (count (distinct [n n])) (get (frequencies [n n]) n)
   (= n n) (== n n) (< n n) (compare n n) (= [n] [n]) (= {n n} {n n}) (= n (max n n)) (= n (nth [n] 0)) (= (str n) (pr-str n))
   (if n :t :f) (some? n) (number? n)])
(defn given-long [^long n]
  [(str n " x") (str n 1) (str n :k) (str n nil) (str n n) (str "x" n) (str n " " n)
   (get n 0) (get n 0 :nf) (get n :a :nf) (:a n) (:a n :nf) (get-in n [:a] :nf)
   (contains? #{n} n) (get {n :v} n :nf) (get (assoc {} n :v) n :nf) (= n (:k (assoc {:k 0} :k n))) (= [n n] (conj [n] n))
   (count (conj #{n} n)) (count (distinct [n n])) (get (frequencies [n n]) n)
   (= n n) (== n n) (< n n) (compare n n) (= [n] [n]) (= {n n} {n n}) (= n (max n n)) (= n (nth [n] 0)) (= (str n) (pr-str n))
   (if n :t :f) (some? n) (number? n)])
(defn given-double [^double n]
  [(str n " x") (str n 1) (str n :k) (str n nil) (str n n) (str "x" n) (str n " " n)
   (get n 0) (get n 0 :nf) (get n :a :nf) (:a n) (:a n :nf) (get-in n [:a] :nf)
   (contains? #{n} n) (get {n :v} n :nf) (get (assoc {} n :v) n :nf) (= n (:k (assoc {:k 0} :k n))) (= [n n] (conj [n] n))
   (count (conj #{n} n)) (count (distinct [n n])) (get (frequencies [n n]) n)
   (= n n) (== n n) (< n n) (compare n n) (= [n] [n]) (= {n n} {n n}) (= n (max n n)) (= n (nth [n] 0)) (= (str n) (pr-str n))
   (if n :t :f) (some? n) (number? n)])
(defn summed [a b]
  (let [n (+ a b)]
    [(str n " x") (str n 1) (str n :k) (str n nil) (str n n) (str "x" n) (str n " " n)
     (get n 0) (get n 0 :nf) (get n :a :nf) (:a n) (:a n :nf) (get-in n [:a] :nf)
     (contains? #{n} n) (get {n :v} n :nf) (get (assoc {} n :v) n :nf) (= n (:k (assoc {:k 0} :k n))) (= [n n] (conj [n] n))
     (count (conj #{n} n)) (count (distinct [n n])) (get (frequencies [n n]) n)
     (= n n) (== n n) (< n n) (compare n n) (= [n] [n]) (= {n n} {n n}) (= n (max n n)) (= n (nth [n] 0)) (= (str n) (pr-str n))
     (if n :t :f) (some? n) (number? n)]))
(defn looped [a]
  (loop [n a i 0]
    (if (< i 2)
      (recur (inc n) (inc i))
      [(str n " x") (str n 1) (str n :k) (str n nil) (str n n) (str "x" n) (str n " " n)
       (get n 0) (get n 0 :nf) (get n :a :nf) (:a n) (:a n :nf) (get-in n [:a] :nf)
       (contains? #{n} n) (get {n :v} n :nf) (get (assoc {} n :v) n :nf) (= n (:k (assoc {:k 0} :k n))) (= [n n] (conj [n] n))
       (count (conj #{n} n)) (count (distinct [n n])) (get (frequencies [n n]) n)
       (= n n) (== n n) (< n n) (compare n n) (= [n] [n]) (= {n n} {n n}) (= n (max n n)) (= n (nth [n] 0)) (= (str n) (pr-str n))
       (if n :t :f) (some? n) (number? n)])))

(defn wanted [t]
  [(str t " x") (str t "1") (str t ":k") t (str t t) (str "x" t) (str t " " t)
   nil :nf :nf nil :nf :nf
   true :v :v true true
   1 1 2
   true true false 0 true true true true true
   :t true true])

(def the-longs
  [[0 "0"]
   [1 "1"]
   [-1 "-1"]
   [65534 "65534"]
   [65535 "65535"]
   [65536 "65536"]
   [65537 "65537"]
   [100000 "100000"]
   [-65535 "-65535"]
   [-65536 "-65536"]
   [2147483647 "2147483647"]
   [2147483648 "2147483648"]
   [-2147483648 "-2147483648"]
   [-2147483649 "-2147483649"]
   [9007199254740993 "9007199254740993"]
   [9223372036854775807 "9223372036854775807"]])
(def the-doubles
  [[0.0 "0.0"]
   [0.5 "0.5"]
   [-0.5 "-0.5"]
   [1.0 "1.0"]
   [65535.0 "65535.0"]
   [65535.5 "65535.5"]
   [65536.0 "65536.0"]
   [65536.5 "65536.5"]
   [-65536.0 "-65536.0"]
   [1.0E10 "1.0E10"]])

(deftest a-long-given-summed-and-carried-by-a-loop
  (doseq [[n t] the-longs]
    (is (= (wanted t) (given n)))
    (is (= (wanted t) (given-long n)))
    (is (= (wanted t) (summed n 0)))
    (when (< -9223372036854775807 n) (is (= (wanted t) (looped (- n 2)))))))

(deftest a-double-given-summed-and-carried-by-a-loop
  (doseq [[n t] the-doubles]
    (is (= (wanted t) (given n)))
    (is (= (wanted t) (given-double n)))
    (is (= (wanted t) (summed n 0)))
    (is (= (wanted t) (looped (- n 2))))))

(defn wanted-written [t]
  [(str t " x") (str t "1") :nf nil :nf :v true true 0 :hit])

(deftest a-number-written-out
  (is (= (wanted-written "1")
    [(str 1 " x") (str 1 1) (get 1 0 :nf) (:a 1) (:a 1 :nf)
     (get {1 :v} 1 :nf) (= [1] (conj [] 1)) (= 1 1) (compare 1 1)
     (let [n (+ 1 0)] (case n 1 :hit :miss))]))
  (is (= (wanted-written "-1")
    [(str -1 " x") (str -1 1) (get -1 0 :nf) (:a -1) (:a -1 :nf)
     (get {-1 :v} -1 :nf) (= [-1] (conj [] -1)) (= -1 -1) (compare -1 -1)
     (let [n (+ -1 0)] (case n -1 :hit :miss))]))
  (is (= (wanted-written "65535")
    [(str 65535 " x") (str 65535 1) (get 65535 0 :nf) (:a 65535) (:a 65535 :nf)
     (get {65535 :v} 65535 :nf) (= [65535] (conj [] 65535)) (= 65535 65535) (compare 65535 65535)
     (let [n (+ 65535 0)] (case n 65535 :hit :miss))]))
  (is (= (wanted-written "65536")
    [(str 65536 " x") (str 65536 1) (get 65536 0 :nf) (:a 65536) (:a 65536 :nf)
     (get {65536 :v} 65536 :nf) (= [65536] (conj [] 65536)) (= 65536 65536) (compare 65536 65536)
     (let [n (+ 65536 0)] (case n 65536 :hit :miss))]))
  (is (= (wanted-written "100000")
    [(str 100000 " x") (str 100000 1) (get 100000 0 :nf) (:a 100000) (:a 100000 :nf)
     (get {100000 :v} 100000 :nf) (= [100000] (conj [] 100000)) (= 100000 100000) (compare 100000 100000)
     (let [n (+ 100000 0)] (case n 100000 :hit :miss))]))
  (is (= (wanted-written "-65536")
    [(str -65536 " x") (str -65536 1) (get -65536 0 :nf) (:a -65536) (:a -65536 :nf)
     (get {-65536 :v} -65536 :nf) (= [-65536] (conj [] -65536)) (= -65536 -65536) (compare -65536 -65536)
     (let [n (+ -65536 0)] (case n -65536 :hit :miss))]))
  (is (= (wanted-written "2147483648")
    [(str 2147483648 " x") (str 2147483648 1) (get 2147483648 0 :nf) (:a 2147483648) (:a 2147483648 :nf)
     (get {2147483648 :v} 2147483648 :nf) (= [2147483648] (conj [] 2147483648)) (= 2147483648 2147483648) (compare 2147483648 2147483648)
     (let [n (+ 2147483648 0)] (case n 2147483648 :hit :miss))]))
  (is (= (wanted-written "1.5")
    [(str 1.5 " x") (str 1.5 1) (get 1.5 0 :nf) (:a 1.5) (:a 1.5 :nf)
     (get {1.5 :v} 1.5 :nf) (= [1.5] (conj [] 1.5)) (= 1.5 1.5) (compare 1.5 1.5)
     (let [n (+ 1.5 0)] (case n 1.5 :hit :miss))]))
  (is (= (wanted-written "65535.5")
    [(str 65535.5 " x") (str 65535.5 1) (get 65535.5 0 :nf) (:a 65535.5) (:a 65535.5 :nf)
     (get {65535.5 :v} 65535.5 :nf) (= [65535.5] (conj [] 65535.5)) (= 65535.5 65535.5) (compare 65535.5 65535.5)
     (let [n (+ 65535.5 0)] (case n 65535.5 :hit :miss))]))
  (is (= (wanted-written "65536.0")
    [(str 65536.0 " x") (str 65536.0 1) (get 65536.0 0 :nf) (:a 65536.0) (:a 65536.0 :nf)
     (get {65536.0 :v} 65536.0 :nf) (= [65536.0] (conj [] 65536.0)) (= 65536.0 65536.0) (compare 65536.0 65536.0)
     (let [n (+ 65536.0 0)] (case n 65536.0 :hit :miss))]))
  (is (= (wanted-written "-0.5")
    [(str -0.5 " x") (str -0.5 1) (get -0.5 0 :nf) (:a -0.5) (:a -0.5 :nf)
     (get {-0.5 :v} -0.5 :nf) (= [-0.5] (conj [] -0.5)) (= -0.5 -0.5) (compare -0.5 -0.5)
     (let [n (+ -0.5 0)] (case n -0.5 :hit :miss))])))

;; numbers below 2^31 only: (nth 3000000000 0) stops the program with a wasm trap no catch sees (docs/semantics.md, Open
;; faults with numbers); its row comes here with that fix
(defn nth-of [n] [(try (nth n 0) (catch Exception e :refused)) (try (nth n 0 :nf) (catch Exception e :refused))])
(deftest a-number-has-no-nth
  (doseq [n [0 1 -1 65535 65536 100000 -65536 2147483647 0.5 65535.5 65536.5]]
    (is (= [:refused :refused] (nth-of n))))
  (is (= [:refused :refused :refused]
         [(try (nth 100000 0) (catch Exception e :refused))
          (try (nth 1.5 0) (catch Exception e :refused))
          (let [n (+ 65535 1)] (try (nth n 0) (catch Exception e :refused)))])))

;; AN EQUAL NUMBER OF ANOTHER CLASS IS ANOTHER VALUE. assoc answers the map itself when the key holds the value already, and
;; asked that of numbers by value over the classes: the write was lost. MEASURED before (2026-12-25, the same pair):
;; (assoc {:a 1} :a 1.0) and (update {:a 1} :a double) answered {:a 1}
(defrecord Held [a])
(def nine (zipmap [:a :b :c :d :e :f :g :h :i] (range 9)))

(deftest a-write-of-an-equal-number-of-another-class
  (testing "a map"
    (is (= ["1.0" "1" "65536.0" "3.0E9"]
           (mapv (fn [[a b]] (pr-str (:a (assoc {:a a} :a b)))) [[1 1.0] [1.0 1] [65536 65536.0] [3000000000 3.0E9]])))
    (is (= ["-0.0" "0.0"] [(pr-str (:a (assoc {:a 0.0} :a -0.0))) (pr-str (:a (assoc {:a -0.0} :a 0.0)))]))
    (is (= ["1N" "1" "1.50M"] [(pr-str (:a (assoc {:a 1} :a 1N))) (pr-str (:a (assoc {:a 1N} :a 1))) (pr-str (:a (assoc {:a 1.5M} :a 1.50M)))])))
  (testing "update, merge, a path"
    (is (= "{:a 1.0}" (pr-str (update {:a 1} :a double))))
    (is (= "{:a 1.0}" (pr-str (merge {:a 1} {:a 1.0}))))
    (is (= "{:a 1.0}" (pr-str (merge-with (fn [a b] b) {:a 1} {:a 1.0}))))
    (is (= ["{:a {:b 1.0}}" "{:a {:b 1.0}}"] [(pr-str (assoc-in {:a {:b 1}} [:a :b] 1.0)) (pr-str (update-in {:a {:b 1}} [:a :b] double))])))
  (testing "an atom"
    (let [a (atom {:a 1})]
      (swap! a assoc :a 1.0)
      (is (= "{:a 1.0}" (pr-str @a)))
      (swap! a update :a long)
      (is (= "{:a 1}" (pr-str @a))))
    (is (= "1.0" (pr-str (reset! (atom 1) 1.0)))))
  (testing "a map of nine, an array map, a sorted map, a record, a vector"
    (is (= "8.0" (pr-str (:i (assoc nine :i 8.0)))))
    (is (= "8.0" (pr-str (:i (assoc (apply array-map (mapcat identity nine)) :i 8.0)))))
    (is (= "{:a 1.0}" (pr-str (assoc (sorted-map :a 1) :a 1.0))))
    (is (= ["1.0" "1.0"] [(pr-str (:a (assoc (->Held 1) :a 1.0))) (pr-str (:z (assoc (assoc (->Held 1) :z 1) :z 1.0)))]))
    (is (= "[1 2.0]" (pr-str (assoc [1 2] 1 2.0)))))
  (testing "a transient"
    (is (= "{:a 1.0}" (pr-str (persistent! (assoc! (transient {:a 1}) :a 1.0)))))
    (is (= "[1.0 2]" (pr-str (persistent! (assoc! (transient [1 2]) 0 1.0))))))
  (testing "a loop's map"
    (is (= "{:a 1.0}" (pr-str (loop [i 0 m {:a 1}] (if (< i 2) (recur (inc i) (assoc m :a (* 1.0 (:a m)))) m)))))
    (is (= "{:a 1.0, :b 1.0}" (pr-str (reduce (fn [m k] (assoc m k 1.0)) {:a 1 :b 1} [:a :b])))))
  (testing "an equal value with metadata of its own"
    (is (= {:x 1} (meta (:a (assoc {:a [1]} :a (with-meta [1] {:x 1}))))))
    (is (= {:x 1} (meta (:a (assoc {:a {:k 1}} :a (with-meta {:k 1} {:x 1}))))))))

(deftest an-equal-number-is-another-key
  (is (= [:nf :nf :nf] [(get {1 :l} 1.0 :nf) (get {1.0 :d} 1 :nf) (get {65536 :l} 65536.0 :nf)]))
  (is (= [2 2 4] [(count (conj #{1} 1.0)) (count (distinct [1 1.0 1])) (count (frequencies [1 1.0 65536 65536.0]))]))
  (is (= [false false false] [(= 1 1.0) (= {:a 1} {:a 1.0}) (compare-and-set! (atom 1) 1.0 2)])))

(deftest a-write-of-the-value-held-answers-the-map
  (let [m {:a 1 :b "x" :c :k}]
    (is (= [true true] [(identical? m (assoc m :a 1)) (identical? m (assoc m :c :k))]))))

;; two writes or more in one call, or threaded: core.vs prog-h-ac-open opens the chain and asks the same question itself
(deftest a-chain-of-writes-keeps-each-number
  (is (= "{:a 1.0, :b 2}" (pr-str (assoc {:a 1} :a 1.0 :b 2))))
  (is (= "{:a 1.0, :b 2.0}" (pr-str (assoc {:a 1 :b 2} :a 1.0 :b 2.0))))
  (is (= "{:a 1.0, :b 1.0}" (pr-str (-> {:a 1 :b 1} (assoc :b 1.0) (assoc :a 1.0)))))
  (is (= ["-0.0" "1.50M" "1N"] [(pr-str (:a (assoc {:a 0.0} :a -0.0 :b 1))) (pr-str (:a (assoc {:a 1.5M} :a 1.50M :b 1))) (pr-str (:a (assoc {:a 1} :a 1N :b 1)))]))
  (is (= {:x 1} (meta (:a (assoc {:a [1]} :a (with-meta [1] {:x 1}) :b 2)))))
  (let [m {:a 1 :c :k}]
    (is (identical? m (assoc m :a 1 :c :k)))))
