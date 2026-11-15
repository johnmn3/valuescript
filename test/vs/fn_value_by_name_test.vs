(ns fn-value-by-name-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A core fn read as a VALUE — `(swap! a conj x)`, `(map inc xs)`, a fn handed to another — is the fn value by name
;; (program-runtime.wat $var_or_fnval: every registry read missed): ONE CLO block a name ($fnval), minted on the first
;; read and answered to every later one. MEASURED before (the D1 follow-up, FIXES-sf3-f22.md D1 §10): each read minted
;; a fresh 64-B block plus the "user/" probe's two string leaves — 133-167 B a read, ~500 pages over 200,000 reads of
;; `conj` — and two reads of one name were neither `identical?` nor `=`. A name the program DEFINES is the program's
;; from its def on: the registry is read before the memo.
;;   (js/kr.memory_pages) — the linear memory's size in 64 KB pages

(defn pages [] (js/kr.memory_pages))
(defn take1 [f] f)
;; n reads (a multiple of 1,000) under counters that stay below 4,096: a user namespace's loop counter is a Long, and a
;; Long past the box cache's 4,096 is a fresh box (UP1 A2 — its arithmetic is the numeric tower's, a call where the
;; inline i32 op stood; MEASURED on chain s6: one 200,000-step counter grew the memory past 32 pages), which is not
;; what this file measures
(defn reads [n]
  (loop [j 0 x nil]
    (if (< j (quot n 1000))
      (recur (inc j) (loop [i 0 y x] (if (< i 1000) (recur (inc i) (take1 conj)) y)))
      x)))
(defn swaps [a n] (dotimes [i n] (swap! a conj i)) (reset! a []))

(def before-def (take1 frequencies))
(def frequencies (fn [& _] :mine))
(def after-def (take1 frequencies))

(deftest a-core-fn-read-as-a-value-is-one-value
  (is (identical? conj conj))
  (is (= inc inc))
  (is (identical? (take1 identity) (take1 identity)))
  (is (not (identical? inc dec)))
  (is (= [1 2 3] ((take1 conj) [1 2] 3)))
  (is (= 42 ((take1 inc) 41)))
  (is (= [2 3 4] (mapv inc [1 2 3]))))

(deftest reading-a-core-fn-as-a-value-allocates-nothing
  (testing "200,000 reads of conj as a value"
    (reads 1000)
    (let [p0 (pages)]
      (reads 200000)
      (println "  memory pages before / after 200,000 reads of conj as a value:" p0 (pages))
      (is (< (- (pages) p0) 32))))
  (testing "20,000 swap! with conj read as a value (an atom refilled to 1,000)"
    (let [a (atom [])]
      (swaps a 1000)
      (let [p0 (pages)]
        (dotimes [_ 20] (swaps a 1000))
        (println "  memory pages before / after 20,000 conj-swaps:" p0 (pages))
        (is (< (- (pages) p0) 64))))))

(deftest a-defined-name-is-the-programs-own
  (is (= {2 1, 1 2} (before-def [1 1 2])))
  (is (= :mine (after-def [1 1 2])))
  (is (= :mine (frequencies [1])))
  (is (not (identical? before-def after-def))))
