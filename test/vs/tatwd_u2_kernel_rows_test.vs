;; tatwd_u2_kernel_rows_test.vs — TATWD U2, wave 2 lane L1: the three kernel rows a source reduces itself through
;; (docs/transducers-from-the-ground-up.md §5.2, decision (n)), program_runtime.vs rt_reduce_str / rt_reduce_list /
;; rt_re_seq_from, wired by core.vs prog--reduce--3 / --2 and prog--re-seq--2. THE UNIT GATE OF THE KERNEL LANDING: the
;; rows do not exist in a pair before it, so this file runs on the landed pair (or its probe pair), not in a lane.
;; Every expectation is JVM Clojure's. The allocation bars are wave 1's (bench/runs-2026-11-06/u2/tatwd-l2/
;; kernel-rows.txt): a native walk allocates nothing an element but what the reducing fn makes.
(ns tatwd-u2-kernel-rows-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- alloc-of [thunk]
  (m/lap!)
  (let [r (thunk)
        [a _] (m/lap-bytes (m/lap!))]
    [r a]))

(deftest rt-reduce-str-a-string-by-its-characters
  (testing "as (seq s) yields them, every width"
    (is (= "aé漢😀b" (reduce str "" "aé漢😀b")))
    (is (= (reduce conj [] (seq "aé漢😀b")) (reduce conj [] "aé漢😀b")))
    (is (= [\a \u0301 \é] (reduce conj [] "áé"))))
  (testing "reduce/2 and the empty string"
    (is (= 0 (reduce + "")))
    (is (= 7 (reduce + 7 "")))
    (is (= \z (reduce str "z")))
    (is (= "ab" (reduce str "ab"))))
  (testing "a reduced value ends the walk, unwrapped"
    (is (= "ab" (reduce (fn [a c] (if (= c \c) (reduced a) (str a c))) "" "abcd"))))
  (testing "a rope reduces as its flat text"
    (let [r (apply str (repeat 300 "xy"))]
      (is (= 600 (reduce (fn [n _] (inc n)) 0 r)))))
  ;; the bar is the WALK's: a reducer that boxes nothing, at two lengths — what grows with the count is a block a character.
  ;; MEASURED on CP17 (9556c54e): the counting reducer's own Long boxes are 32 B a step past 65,535 (3,236,224 B over
  ;; 100,000 — the same reducer over a vector of chars, 6,282,656 B); the walk alone 3,360 B at 100,000, a fixed cost
  (testing "no builder and no block a character: the walk's allocation does not grow with the string"
    (let [s1 (apply str (repeat 100000 "a"))
          s2 (apply str (repeat 200000 "a"))
          cnta (fn [n c] (if (= c \a) (inc n) n))
          keep (fn [n c] n)
          _ (reduce keep 0 "warm")
          [_ a1] (alloc-of (fn [] (reduce keep 0 s1)))
          [_ a2] (alloc-of (fn [] (reduce keep 0 s2)))]
      (is (= 100000 (reduce cnta 0 s1)))
      (is (< (- a2 a1) 1024)))))

(deftest rt-reduce-list-a-list-by-its-nodes
  (testing "seeded and reduce/2"
    (is (= 6 (reduce + '(1 2 3))))
    (is (= 0 (reduce + '())))
    (is (= 9 (reduce + 9 '())))
    (is (= 5 (reduce + '(5))))
    (is (= [:a "b" [1] nil] (reduce conj [] '(:a "b" [1] nil)))))
  (testing "a list that shares a tail"
    (is (= [1 2 3] (reduce conj [] (cons 1 '(2 3)))))
    (is (= [2 3] (reduce conj [] (rest '(1 2 3))))))
  (testing "a reduced value ends the walk, unwrapped"
    (is (= 3 (reduce (fn [a x] (if (= x 3) (reduced a) (+ a x))) 0 '(1 2 3 4))))
    (is (= 3 (reduce (fn [a x] (if (= x 3) (reduced a) (+ a x))) '(1 2 3 4)))))
  ;; the walk's bar, as the string's: a reducer that boxes nothing, at two lengths (+ boxes its Long sum past 65,535)
  (testing "no copy: the walk's allocation does not grow with the list"
    (let [l1 (apply list (range 100000))
          l2 (apply list (range 200000))
          keep (fn [n x] n)
          _ (reduce keep 0 '(1 2))
          [_ a1] (alloc-of (fn [] (reduce keep 0 l1)))
          [_ a2] (alloc-of (fn [] (reduce keep 0 l2)))]
      (is (= 4999950000 (reduce + 0 l1)))
      (is (< (- a2 a1) 1024)))))

(deftest rt-re-seq-from-a-lazy-cursor-over-the-matcher
  (testing "the eager row's answers"
    (is (= ["1" "22" "333"] (re-seq #"\d+" "a1b22c333")))
    (is (nil? (re-seq #"\d+" "abc")))
    (is (= [["a1" "1"] ["b2" "2"]] (re-seq #"[a-z](\d)" "a1b2")))
    (is (= ["" "" "" ""] (re-seq #"x*" "abc")))
    (is (= ["é" "😀"] (re-seq #"[^a-z]" "aébc😀"))))
  (testing "lazy: an unread match is never searched for, and a seq is walked to its end across the chunks"
    (let [s (apply str (repeat 10000 "ab12 "))]
      (is (= "12" (first (re-seq #"\d+" s))))
      (is (= 10000 (count (re-seq #"\d+" s))))
      (is (= (vec (re-seq #"\d+" s)) (vec (repeat 10000 "12"))))))
  ;; the first match costs one chunk (32 finds), not the walk. MEASURED on CP17: 12,416 B for the first of 10,000
  (testing "the first match costs one chunk, not the walk: under a tenth of every match's"
    (let [s (apply str (repeat 10000 "ab12 "))
          _ (first (re-seq #"\d+" "a1"))
          [r a] (alloc-of (fn [] (first (re-seq #"\d+" s))))
          [n w] (alloc-of (fn [] (count (re-seq #"\d+" s))))]
      (is (= "12" r))
      (is (= 10000 n))
      (is (< (* 10 a) w)))))
