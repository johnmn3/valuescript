;; MEMCOST-OPCOST2 — Lane C's extension of vs/bench/memcost/opcost.vs
;; into the plan §5 micro-op table. Same instrument (vs.memstat
;; laps, 200 repetitions, the result held through a reset! sink so
;; the loop floor is the suite's own first row) and the same
;; reporting shape as opcost.vs; the cells here are the ones
;; opcost.vs does not carry. Predictions for every row were
;; written BEFORE this suite was run anywhere:
;; ../PREDICTIONS.md (P1..P21, derived from the 2026-10-24 boxing
;; census). The pilot measures on the pinned tree; numbers printed
;; by a hatch smoke run are not campaign data.
;;
;;   node vs/bin/vs compile opcost2.vs -o opcost2.wasm
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y \
;;     -W max-wasm-stack=67108864 opcost2.wasm
(ns opcost2
  (:require [vs.memstat :as m]
            [clojure.string :as str]))

(defn top [lap]
  (str/join " " (keep (fn [c] (let [n (- (nth lap c) (nth lap (+ 16 c)))] (when (pos? n) (str "c" c ":" n)))) (range 15))))
(def sink (atom nil))
(defn cost [what f]
  (m/lap!)
  (dotimes [i 200] (reset! sink (f i)))
  (let [lap (m/lap!) [a fr] (m/lap-bytes lap)]
    (println (str "OPCOST " what ": " (quot a 200) " B alloc, " (quot (- a fr) 200) " B kept a call; net blocks/200: " (top lap)))))

(def m11 {:id 1 :kind :element :tag "DIV" :ns nil :attrs [] :props {} :style [] :children [] :parent 6 :text nil})
(def v32 (vec (range 32)))
(def v100 (vec (range 100)))
(def s32 (into #{} (range 32)))
(def a4 (atom {:a 1 :b 2 :c 3 :k 0}))
(def big20 (bigint "12345678901234567890"))

(cost "nothing (the loop and the reset!)" (fn [i] nil))
;; P1: arithmetic results >= 4096, distinct values (bdm-cached range)
(cost "P1 (+ i 100000)" (fn [i] (+ i 100000)))
;; P2: small-int add, results stay inside 0..4095
(cost "P2 (+ (rem i 4000) 1)" (fn [i] (+ (rem i 4000) 1)))
;; P3: non-integral double add (mk_dbl — never cached)
(cost "P3 (+ (double i) 1.5)" (fn [i] (+ (double i) 1.5)))
;; P4: integral double add, results in [0,4096)
(cost "P4 (+ (double (rem i 4000)) 1.0)" (fn [i] (+ (double (rem i 4000)) 1.0)))
;; P5: bigint add over ~20-digit operands
(cost "P5 (+ big20 big20)" (fn [i] (+ big20 big20)))
;; P6: bigint construction from text
(cost "P6 (bigint \"12345678901234567890\")" (fn [i] (bigint "12345678901234567890")))
;; P7: cons
(cost "P7 (cons i v32)" (fn [i] (cons i v32)))
;; P8: conj past the 32-element node boundary
(cost "P8 (conj v32 i)" (fn [i] (conj v32 i)))
;; P9/P10: assoc / dissoc on the 11-key map
(cost "P9 (assoc m11 :parent i)" (fn [i] (assoc m11 :parent i)))
(cost "P10 (dissoc m11 :parent)" (fn [i] (dissoc m11 :parent)))
;; P11: pure lookup of an interned keyword key
(cost "P11 (get m11 :tag)" (fn [i] (get m11 :tag)))
;; P12: seq traversal step over a vector
(cost "P12 (first (rest v100))" (fn [i] (first (rest v100))))
;; P14/P15: string build + reads
(cost "P14 (str \"a\" i)" (fn [i] (str "a" i)))
(cost "P15 (nth \"abcdefghij\" 3)" (fn [i] (nth "abcdefghij" 3)))
;; P16/P17: swap! / deref
(cost "P16 (swap! a4 assoc :k i)" (fn [i] (swap! a4 assoc :k i)))
(cost "P17 @a4" (fn [i] @a4))
;; P18/P19: keyword / symbol creation — the name varies with i
;; within a 200-value window, so the loop sees first-mint and
;; steady-state mixed; the prediction is per DISTINCT value.
(cost "P18 (keyword (str \"fresh-kw-\" (rem i 50)))" (fn [i] (keyword (str "fresh-kw-" (rem i 50)))))
(cost "P19 (symbol (str \"fresh-sym-\" (rem i 50)))" (fn [i] (symbol (str "fresh-sym-" (rem i 50)))))
;; P20: set conj
(cost "P20 (conj s32 (+ i 1000))" (fn [i] (conj s32 (+ i 1000))))
;; P21: transient conj!
(cost "P21 (persistent! (conj! (transient []) i))" (fn [i] (persistent! (conj! (transient []) i))))
;; P13 is a composition (P12 + P2), measured by the pilot from
;; the two rows rather than a row of its own.
