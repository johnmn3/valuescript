(ns supersede-carry-scope-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE PIN (2026-10-26, the eval_ir fix).
;;
;; A loop whose local is a fresh collection, rebound at the recur to its persistent update — `(conj v …)`,
;; `(assoc m …)` — and otherwise only read or returned bare has that argument rewritten by the analyzer to
;; `(vs.core/rt-supersede x <arg>)` (analyzer.vs A2, L21 ruling B): the kernel's positional diff frees what the old
;; version held that the new one does not, AT ONCE (retire.vs retire_supersede_nodes → rt_emit mode 2 → free_block_off).
;; Under L24 the same loop keeps every carried local in its CARRY SCOPE (jit_wasm.vs K7, tally_keep_set): the superseded
;; version is a counted, published block until the recur's own drop replaces it, so the diff freed a block a holder still
;; counted — free_block_off's tl_forget erased the count, the block was handed out again, and the carry's drop at the recur
;; landed on the new occupant, a count it never gained, which the toss's flush then freed under its live readers.
;; MEASURED on the shipped pair 506199d12b181965: kernel-rebuild's body 891 (eval.vs eval_ir — the transpiler's dedupe
;; loop over collect-locals is `dedupe` below, with the lazy chain's next realization taking the freed blocks between
;; the two supersedes and the recur): `Don't know how to create ISeq from: java.lang.Object` / `page … is not resident
;; and no tier serves it`, alternating with the reuse; with retire_supersede_nodes made a no-op in the driver's own
;; kernel the body transpiled 3/3 (191,123 B).
;;
;; The rule mode 0 always stated (tally.vs tally_retire: "one a holder counts is that holder's, never the diff's") now
;; holds in mode 2 too, so a supersede inside a carried loop frees NOTHING: every block it would name is counted. The
;; pin reads the kernel's own count of mode-2 frees — retire.vs RT_CNT_MODE2_OFF, slab header cell 700, an i32 read
;; through the frame-slot intrinsic at block 0 (24 + 4·169 = 700) — around loops whose elements are minted BEFORE
;; them (a map literal with a non-constant frees its own scratch in mode 2, legitimately: rt-kvmap-own's uncounted
;; intermediates). MEASURED on the shipped pair, 60 iterations: gather 118 · index 137 · dedupe 255 frees (the old
;; vector's root and tail leaf, the old map's root and path nodes); with the gate 0, 0, 0.

(defn- mode2-frees [] (frame-slot-int 0 169))   ;; retire.vs RT_CNT_MODE2_OFF (700): blocks rt_emit freed in mode 2

(defn- mint [i] {:k i :v (str "v" i) :w [i (+ i 1)]})

(defn- gather [xs]   ;; the vector returned bare: A2 rewrites (conj v …)
  (loop [i 0 v []]
    (if (= i (count xs)) v (recur (inc i) (conj v (nth xs i))))))

(defn- index [xs]    ;; the map returned bare: A2 rewrites (assoc m …)
  (loop [i 0 m {}]
    (if (= i (count xs)) m (let [e (nth xs i)] (recur (inc i) (assoc m (:k e) (:v e)))))))

(defn- dedupe [s0]   ;; emit :fn's loop: seen read only, out returned bare, the seq walked with first / next
  (loop [seen {} out [] s (seq s0)]
    (if (empty? s)
      out
      (let [e (first s) k (:k e)]
        (if (nil? (get seen k))
          (recur (assoc seen k (:v e)) (conj out e) (next s))
          (recur seen out (next s)))))))

(deftest supersede-frees-nothing-the-carry-scope-holds
  (testing "a carried accumulator's superseded version is its holder's, never the diff's: zero mode-2 frees"
    (let [n 300
          xs (mapv mint (range n))
          f0 (mode2-frees) v (gather xs) f1 (mode2-frees)
          g0 (mode2-frees) m (index xs) g1 (mode2-frees)
          h0 (mode2-frees) o (dedupe xs) h1 (mode2-frees)]
      (is (= 0 (- f1 f0)) (str "gather: mode-2 frees inside the carried loop: " (- f1 f0) " (the shipped pair: ~2 an iteration)"))
      (is (= 0 (- g1 g0)) (str "index: mode-2 frees inside the carried loop: " (- g1 g0) " (the shipped pair: ~2 an iteration)"))
      (is (= 0 (- h1 h0)) (str "dedupe: mode-2 frees inside the carried loop: " (- h1 h0) " (the shipped pair: ~4 an iteration)"))
      (is (= n (count v)))
      (is (= n (count m)))
      (is (= n (count o)))
      (is (every? (fn [i] (= (str "v" i) (get m i))) (range n)))
      (is (every? (fn [i] (let [e (nth o i)] (and (= i (:k e)) (= (str "v" i) (:v e)) (= [i (+ i 1)] (:w e))))) (range n))))))

(deftest supersede-under-a-lazy-realization
  (testing "eval_ir's shape: the seq realized between the two supersedes and the recur keeps every element"
    (let [n 1200
          o (dedupe (map mint (range n)))]
      (is (= n (count o)))
      (is (every? (fn [i] (let [e (nth o i)] (and (= i (:k e)) (= (str "v" i) (:v e)) (= [i (+ i 1)] (:w e))))) (range n))))))
