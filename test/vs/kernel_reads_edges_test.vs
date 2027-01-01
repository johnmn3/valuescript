;; Is this value text (a STRING_LEAF whose first byte is not 1 answers at once); are two
;; addresses one (22 bytes as three words). What a program sees of both at the edges
(ns kernel-reads-edges-test
  (:require [clojure.test :refer [deftest is testing]] [clojure.string :as str]))
(def soh (str (char 1)))
(deftest an-empty-text-whose-block-held-a-one
  ;; an empty string's first byte is what its block held before: blocks of texts led by character 1 are freed and reused
  (dotimes [i 3000]
    (let [a (str soh i) e (subs a 1 1) j (str e "") k (str/join [])]
      (when-not (and (string? e) (string? j) (string? k) (= "" e j k) (= 0 (count e)) (= "7" (str e 7)) (nil? (seq e)) (not (symbol? e)))
        (is (= i :empty))))))
(deftest text-led-by-one-is-text
  (doseq [t [soh (str soh "a") (str soh "a/b") (str soh soh) (str soh (apply str (repeat 200 "z"))) (str soh 7) (str soh "é")]]
    (is (string? t)) (is (= (str t "9") (str t 9))) (is (= (char 1) (first (seq t)))) (is (= (count t) (count (seq t))))
    (is (= t (apply str (seq t)))) (is (= t (reduce str "" t))) (is (= (vec t) (into [] t))) (is (not= t (symbol t)))
    (is (= (inc (count t)) (count (str t 5))))))
(deftest lengths-around-each-size
  (doseq [n [1 7 8 9 15 16 23 24 25 63 64 255 256 4095 4096 4097 10215 10216 10217 20433]]
    (let [s (apply str (repeat n \q)) u (str s 42)]
      (is (= (+ n 2) (count u))) (is (= "q42" (subs u (dec n)))) (is (= n (count (seq s)))) (is (= \q (nth s (dec n))))
      (is (= s (str/join (seq s)))))))
(deftest every-first-byte
  (doseq [c (range 0 256)]
    (let [s (str (char c) "x")]
      (is (string? s)) (is (= 3 (count (str s 1)))) (is (= [(char c) \x] (vec s))) (is (= c (int (first s)))))))
(deftest numbers-beside-text
  (doseq [[n t] [[0 "0"] [-1 "-1"] [65535 "65535"] [65536 "65536"] [-9223372036854775808 "-9223372036854775808"] [1.5 "1.5"] [1e21 "1.0E21"]
                 [-0.0 "-0.0"] [1N "1"] [1/2 "1/2"] [1.5M "1.5"]]]
    (is (= (str "k" t) (str "k" n))) (is (= (str "" t) (str "" n))) (is (= (str t "k") (str n "k")))))
(deftest what-is-no-text
  (doseq [x ['a 'n/a :a :n/a \a 1 nil [] {} #{} () (range 2) (transient []) (byte-array 2) (atom 1)]]
    (is (not (string? x))))
  (is (= "a7" (str 'a 7))) (is (= ":a7" (str :a 7))) (is (= "7" (str nil 7))) (is (= "[1]7" (str [1] 7)))
  (is (= [\a \b] (vec "ab"))) (is (= [:a] (vec '(:a)))))
(deftest seqs-of-text
  (is (= [\a \é \€] (vec "aé€"))) (is (= 4 (count "a😀b"))) (is (= {\a 2 \b 1} (frequencies "aba"))) (is (= '(\c \b \a) (reverse "abc")))
  (is (= #{\a \b} (set "abab"))) (is (= [\a \b \c] (sort "cba"))) (is (nil? (seq ""))) (is (= [[\a \b] [\c]] (partition-all 2 "abc")))
  (is (= "abc" (apply str (map identity "abc")))) (is (= [1 \a] (conj [1] (first "a")))))
(defrecord R [a b])
(deftest a-cas-between-many-neighbours
  ;; values of three sizes made in turn, each a different address: a wrong expected value never wins, the right one does
  (let [vs (vec (mapcat (fn [i] [(->R i i) {:i i} [i (inc i)] (str "s" i)]) (range 600))) x (atom (first vs)) bad (atom 0)]
    (dotimes [k (dec (count vs))]
      (when (compare-and-set! x (nth vs (inc k)) :wrong) (swap! bad inc))
      (when (and (> k 40) (compare-and-set! x (nth vs (- k 32)) :wrong)) (swap! bad inc))
      (when-not (compare-and-set! x (nth vs k) (nth vs (inc k))) (swap! bad inc)))
    (is (= 0 @bad)) (is (identical? (peek vs) @x))))
(deftest a-cas-of-a-value-read-back
  (let [x (atom [1 2])]
    (dotimes [i 500] (let [o @x] (when-not (compare-and-set! x o [i (first o)]) (is (= i :cas)))))
    (is (= [499 498] @x)) (is (false? (compare-and-set! x [499 498] :no)))))
(deftest swaps-from-threads
  (let [x (atom {:n 0 :l nil})]
    (run! deref (mapv (fn [k] (future (dotimes [i 400] (swap! x (fn [m] (assoc m :n (inc (:n m)) :l (str k "-" i))))))) (range 4)))
    (is (= 1600 (:n @x)))
    (is (= "399" (second (str/split (:l @x) #"-"))))))
(println "TEST-END kernel-reads-edges-test")
