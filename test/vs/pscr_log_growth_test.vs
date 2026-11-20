;; pscr_log_growth_test.vs — K3 pin for the PSCR log growth (the verifier's FIX 3; measured on the candidate pair
;; 0bb72c9e8afa8bd0 as verify/pscrsmall_*.vs and landing/k3/probes/b4200.vs, b20000.vs): program_runtime.vs pscr_open
;; sized the insertion log cap*8 at cap 4,096 and pscr_grow grew only ctrl + slots, so the 4,097th distinct key's log
;; entry was written past the log — over FBUF, OBUF and CANON (the canonical key scratch, 8,208 B) and then the key
;; records — and promotion read key text as record addresses: n = 4,000 fine; n = 4,200 rc 134 `memory fault at
;; 0x6b6b6b7b` in finish! ("{kkk": a key's bytes); n = 20,000 rc 134 `memory fault at 0x6b6b6b6b` in add!.
;; THE FIX: pscr_grow bumps a log of ncap entries with the slots, copies the cnt entries it re-inserts and rewrites each
;; entry's slot word there (+40 the log, +44 its cap); every entry read is one a commit wrote (rule 12: nothing zeroed).
;; THE PINS: 4,200 and 20,000 distinct 40-byte keys, each added once with 1 then once more (every key a hit): no deopt,
;; the count, every key's value [2].
;; vs-test-timeout: 300
(ns pscr-log-growth-test
  (:require [clojure.test :refer [deftest is testing]]))

;; the uniform one-Long tuple's shape: one int64 field (code 5)
(def shape1 (vs.core/rt-shape-register "a:5" ["a"] [5]))
;; open! [nf shape flags spec-lo spec-hi]: nf 1, combiner byte 1 (checked +) for field 0
(defn open1 [] (vs.ThreadUnsafePscr/open! 1 shape1 0 1 0))
;; stage field 0, then add!: 0 = stored, 2 = deopt
(defn add1! [tab k v]
  (vs.ThreadUnsafePscr/stage! tab 0 v)
  (vs.ThreadUnsafePscr/add! tab k))

(def prefix (apply str (repeat 34 "k")))   ;; 34 'k's and a 6-digit suffix: every key 40 bytes
(defn key-of [i] (str prefix (+ 100000 i)))
;; every key added once with 1; answers the deopt count
(defn add-all! [tab n]
  (loop [i 0 deopts 0]
    (if (< i n)
      (recur (inc i) (if (= 0 (add1! tab (key-of i) 1)) deopts (inc deopts)))
      deopts)))
;; n distinct keys, two passes, promoted: [deopts-1 deopts-2 count hits]
(defn round [n]
  (let [tab (open1)
        d1 (add-all! tab n)
        d2 (add-all! tab n)
        m (vs.ThreadUnsafePscr/finish! tab 2)]
    [d1 d2 (count m) (loop [i 0 ok 0] (if (< i n) (recur (inc i) (if (= [2] (get m (key-of i))) (inc ok) ok)) ok))]))

(deftest key-size
  (is (= 40 (count (key-of 0))))
  (is (= 40 (count (key-of 19999)))))

(deftest keys-past-the-first-cap
  (is (= [0 0 4200 4200] (round 4200)) "4,200 keys: one growth, the log grows with it"))

(deftest keys-past-three-growths
  (is (= [0 0 20000 20000] (round 20000)) "20,000 keys: growths to 32,768 slots, the log each time"))
