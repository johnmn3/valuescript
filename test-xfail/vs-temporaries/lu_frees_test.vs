;; vs-test-timeout: 300
;; gaps: RE-14 TMP-1 · constraints: C1 C3 C4 C5
(ns lu-frees-test
  "L21 — what a frame builds and drops is reclaimed at the frame's own write (the ruling (B), 2026-10-17):
   a let-bound fresh value at its last use (A1), a fresh fn's result (A3), a loop local superseded by its own recur
   (A2), a collection literal's construction (the kernel's linear conj, zipmap's intermediates). Each row laps
   vs.memstat (class 15 included) around N iterations and bounds the bytes KEPT per iteration. Red on the committed
   builder (§1: a 2-element literal keeps 2,241 B, a recur chain over a 40-key map 10,816 B); the bound is a box or
   two per iteration (the loop counter past the small-int cache, which L20's unboxed integers remove)."
  (:require [vs.memstat :as m]
            [clojure.test :refer [deftest is]]))

(def n 2000)
(def x (byte-array 3))
(defn kept-per-op [lap] (let [[a f] (m/lap-bytes lap)] (quot (- a f) n)))

(defn two [a b] [a b])                      ;; every return a literal: the fresh bit (A3)
(defn pick [a b] (if (> b 0) [a b] [b a]))  ;; both branches literals

(defn let-literal [] (loop [i 0 s 0] (if (< i n) (let [v [x i]] (recur (inc i) (+ s (count v)))) s)))
(defn let-map [] (loop [i 0 s 0] (if (< i n) (let [mm {:a i :b x}] (recur (inc i) (+ s (count mm)))) s)))
(defn fresh-call [] (loop [i 0 s 0] (if (< i n) (let [[p q] (pick x i)] (recur (inc i) (if (identical? p x) (inc s) s))) s)))
(defn supersede [] (loop [i 0 mm {}] (if (< i n) (recur (inc i) (assoc mm (mod i 40) i)) (count mm))))
(defn acc-chain [k] (loop [i 0 acc []] (if (< i k) (recur (inc i) (conj acc x)) acc)))

(deftest a-let-bound-literal-is-dropped-at-its-last-use
  (m/lap!)
  (is (= (* 2 n) (let-literal)))
  (is (<= (kept-per-op (m/lap!)) 64)))

(deftest a-let-bound-map-literal-is-dropped
  (m/lap!)
  (is (= (* 2 n) (let-map)))
  (is (<= (kept-per-op (m/lap!)) 64)))

(deftest a-fresh-fns-result-is-dropped
  (m/lap!)
  (is (= (dec n) (fresh-call)))   ;; (pick x 0) is [0 x]: p is x on the other n - 1 rounds, as Clojure counts them
  (is (<= (kept-per-op (m/lap!)) 64)))

(deftest a-recur-supersedes-its-own-version
  (m/lap!)
  (is (= 40 (supersede)))
  (is (<= (kept-per-op (m/lap!)) 64)))

;; the vector arm of the walk (cc2.vs): a tail pushed into the trie at 33, 65, … 1,057, 1,089 stays the new vector's
(deftest a-conj-chain-reads-back-whole-past-its-tail-pushes
  (let [v (acc-chain 1200)]
    (is (= 1200 (count v)))
    (is (every? #(identical? % x) v))))

;; the drop takes the literal's own nodes, never its elements
(deftest a-dropped-literals-element-survives
  (let [s (apply str (repeat 20000 "a"))
        c (let [v [s s]] (count v))]
    (is (= 2 c))
    (is (= 20000 (count s)))
    (is (= \a (nth s 19999)))))
