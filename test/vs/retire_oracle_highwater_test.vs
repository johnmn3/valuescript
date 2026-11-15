(ns retire-oracle-highwater-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE RECLAMATION ORACLE (b) — BOUNDED HIGH-WATER (vs/docs/reclaim/README.md, slice 2; oracle.md holds the coverage
;; table, the BASE verdicts and the numbers). A sequence that SHOULD reclaim — statement swaps of a fn the protocol
;; knows, no validator, no watch — must hold the linear memory flat over tens of thousands of writes, whatever user
;; code holds; one path copy kept a write would claim ~15 KB a write on a 300-entry map (~4,700 pages per 20,400
;; writes, the BY DESIGN rows below). Each row is DATA — a vector of lean ops replayed `rounds` times after one warm-up
;; round — and ends with a read of what it held and of the atom's value, element by element. The sequences that keep
;; by design (README §3 "What it costs", retire.vs WHAT ESCAPED / VALUE OWNERSHIP / WHAT THE NEW VALUE HOLDS) print
;; what they claim and assert only their reads: what they keep must read back whole.
;; Instrumentation (a kernel stats row): (js/kr.memory_pages) — the linear memory's size in 64 KB pages.

(defn vecof [n] (loop [v [] i 0] (if (< i n) (recur (conj v i) (inc i)) v)))
;; maps built with transients: a persistent assoc an entry is a path copy each, and nothing but an atom's write frees
(defn tmap [n f] (persistent! (reduce (fn [t i] (assoc! t i (f i))) (transient {}) (range n))))
(defn table [n] (tmap n (fn [i] i)))
(defn- sv4 [a f x y] (swap! a f x y))
(defn absent? [x] (if (keyword? x) (= x :hw/absent) false))
;; v read element by element against f, a value nothing releases: every key of f (walked over the universe U, one
;; lookup a key — a `get` is a ~150-260 B temporary here, MEASURED), every index
(defn same? [U v f]
  (cond
    (map? f) (if (map? v)
               (let [n (count f)]
                 (if (= n (count v))
                   (loop [i 0 found 0]
                     (if (= found n)
                       true
                       (if (< i (count U))
                         (let [k (nth U i)
                               x (get f k :hw/absent)]
                           (if (absent? x)
                             (recur (inc i) found)
                             (let [y (get v k :hw/absent)]
                               (if (absent? y) false (if (same? U y x) (recur (inc i) (inc found)) false)))))
                         false)))
                   false))
               false)
    (vector? f) (if (vector? v)
                  (let [n (count f)]
                    (if (= n (count v))
                      (loop [i 0] (if (< i n) (if (same? U (nth v i) (nth f i)) (recur (inc i)) false) true))
                      false))
                  false)
    :else (= v f)))

;; ══ THE LEAN OPS ═══════════════════════════════════════════════════════════════════════════════════════════════
;; a lean op carries its fn itself (a `get` is a ~150-260 B temporary here, MEASURED): [:s2 f] [:s3 f x] [:s4 f x y] a
;; statement swap!; [:v4 f x y] one in value position; [:u4 f x y] a swap of a closure over f (a fn the protocol does
;; not know); [:s6 f x y z w] a swap! of five operands (the variadic row); [:reset v]
(defn lean! [a op]
  (case (nth op 0)
    :s2 (do (swap! a (nth op 1)) 0)
    :s3 (do (swap! a (nth op 1) (nth op 2)) 0)
    :s4 (do (swap! a (nth op 1) (nth op 2) (nth op 3)) 0)
    :v4 (do (sv4 a (nth op 1) (nth op 2) (nth op 3)) 0)
    :u4 (let [f (nth op 1) x (nth op 2) y (nth op 3)] (swap! a (fn [m] (f m x y))) 0)
    :s6 (do (swap! a (nth op 1) (nth op 2) (nth op 3) (nth op 4) (nth op 5)) 0)
    :reset (do (reset! a (nth op 1)) 0)))
(defn lean-run! [a ops rounds]
  (let [n (count ops)]
    (dotimes [r rounds] (loop [i 0] (if (< i n) (do (lean! a (nth ops i)) (recur (inc i))) 0)))
    0))
;; one warm-up round, then `rounds`; answers the 64 KB pages they claimed (printed with the bytes a write)
(defn highwater [label a ops rounds]
  (lean-run! a ops 1)
  (let [p0 (js/kr.memory_pages)]
    (lean-run! a ops rounds)
    (let [d (- (js/kr.memory_pages) p0)
          w (* rounds (count ops))]
      (println "  highwater" label "—" w "writes," d "pages," (quot (* d 65536) w) "B a write")
      d)))

(def U300 (vec (range 300)))
(defn assoc-ops [n] (into (mapv (fn [i] [:s4 assoc i (mod (* 7 i) 1000)]) (range n))
                          (mapv (fn [i] [:s4 assoc i (mod (* 11 i) 1000)]) (range n))))
(defn after-assoc-ops [n] (tmap n (fn [i] (mod (* 11 i) 1000))))
;; MEASURED at BASE (6bb84879a + the work's README, 2026-10-06 ~4:45 PM ET; oracle.md (b)): these rows claimed 0-144
;; pages for 18,300-20,400 writes (0-462 B a write: the protocol's own temporaries, a `get` in `update`); the bound,
;; 320 pages, is ~1/15 of what one path copy kept a write claims here.
(deftest highwater-statement-assoc-behind-a-held-deref
  (let [a (atom (table 300))
        s @a
        d (highwater "statement assoc, a 300-entry map, a deref held" a (assoc-ops 300) 34)]
    (is (< d 320))
    (is (same? U300 s (table 300)))
    (is (same? U300 @a (after-assoc-ops 300)))))

(deftest highwater-statement-dissoc-and-assoc
  (let [a (atom (table 300))
        ops (into (mapv (fn [i] [:s3 dissoc i]) (range 300)) (mapv (fn [i] [:s4 assoc i (- i)]) (range 300)))
        d (highwater "statement dissoc then assoc, a 300-entry map" a ops 34)]
    (is (< d 320))
    (is (same? U300 @a (tmap 300 (fn [i] (- i)))))))

(deftest highwater-statement-update-with-a-known-fn
  (let [a (atom (table 300))
        s @a
        ops (mapv (fn [i] [:s4 update i inc]) (range 300))
        d (highwater "statement (update k inc), a 300-entry map" a ops 68)]
    (is (< d 320))
    (is (same? U300 s (table 300)))
    (is (same? U300 @a (tmap 300 (fn [i] (+ i 69)))))))

(deftest highwater-statement-conj-and-pop-on-a-vector
  (let [a (atom (vecof 300))
        s @a
        ops (into [] (mapcat (fn [i] [[:s2 pop] [:s3 conj 299]]) (range 300)))
        d (highwater "statement pop then conj, a 300-element vector" a ops 34)]
    (is (< d 320))
    (is (same? [] s (vecof 300)))
    (is (same? [] @a (vecof 300)))))

(deftest highwater-a-vector-refilled
  (let [a (atom [])
        ops (into [[:reset []]] (mapv (fn [j] [:s3 conj j]) (range 60)))
        d (highwater "reset! [] then 60 statement conj" a ops 300)]
    (is (< d 320))
    (is (same? [] @a (vecof 60)))))

(deftest highwater-statement-disj-and-conj-on-a-set
  (let [a (atom (set (range 300)))
        ops (into (mapv (fn [i] [:s3 disj i]) (range 300)) (mapv (fn [i] [:s3 conj i]) (range 300)))
        d (highwater "statement disj then conj, a 300-member set" a ops 34)]
    (is (< d 320))
    (is (= 300 (count @a)))
    (is (every? (fn [i] (contains? @a i)) (range 300)))))

;; the sequences that keep by design (README §3 "What it costs"; retire.vs WHAT THE NEW VALUE HOLDS): their growth is
;; printed for oracle.md and their reads asserted — what they keep must read back whole
(deftest highwater-by-design-keeps-read-back-whole
  (testing "value-position swaps: every version is marked, so none is released"
    (let [a (atom (table 300))
          s @a]
      (highwater "BY DESIGN value-position assoc, a 300-entry map" a (mapv (fn [op] [:v4 (nth op 1) (nth op 2) (nth op 3)]) (assoc-ops 300)) 4)
      (is (same? U300 s (table 300)))
      (is (same? U300 @a (after-assoc-ops 300)))))
  (testing "a swap fn the protocol does not know: no retire"
    (let [a (atom (table 300))
          s @a]
      (highwater "BY DESIGN closure swap fn, a 300-entry map" a (mapv (fn [op] [:u4 (nth op 1) (nth op 2) (nth op 3)]) (assoc-ops 300)) 4)
      (is (same? U300 s (table 300)))
      (is (same? U300 @a (after-assoc-ops 300)))))
  (testing "a swap! of five operands: the variadic row marks"
    (let [a (atom (table 300))
          ops (mapv (fn [i] [:s6 assoc i (mod (* 7 i) 1000) (- 299 i) (mod (* 11 i) 1000)]) (range 300))]
      (highwater "BY DESIGN 5-operand swap! assoc, a 300-entry map" a ops 4)
      (is (= 300 (count @a)))))
  (testing "a watched atom: a watch was handed old and new, nothing is released"
    (let [a (atom (table 300))
          s @a]
      (add-watch a :w (fn [_ _ _ _] nil))
      (highwater "BY DESIGN watched atom, statement assoc, a 300-entry map" a (assoc-ops 300) 4)
      (remove-watch a :w)
      (is (same? U300 s (table 300)))
      (is (same? U300 @a (after-assoc-ops 300)))))
  (testing "a value past the 8,192-visit scan budget: the scan is inconclusive, nothing is released"
    (let [a (atom (table 4500))
          s @a]
      (highwater "BY DESIGN 4,500-entry map (past the scan budget), statement assoc" a (assoc-ops 300) 2)
      (is (= 4500 (count s)))
      (is (= 4499 (get s 4499)))
      (is (= (mod (* 11 299) 1000) (get @a 299)))))
  (testing "a list: the scan cannot read through a list, nothing is released"
    (let [a (atom (list 1 2 3))]
      (highwater "BY DESIGN a list, statement conj" a (mapv (fn [i] [:s3 conj i]) (range 600)) 4)
      (is (= 3003 (count @a)))
      (is (= 599 (first @a)))))
  ;; the replaced INNER map is a collection VALUE of the old version: retire.vs VALUE OWNERSHIP never releases one (its
  ;; nodes belong to whatever else holds it) — a nested write keeps the inner path copy (MEASURED at BASE: 2,415 B a
  ;; write, 752 pages per 20,400 writes, the outer path copies released)
  (testing "assoc-in / update-in on nested maps: the replaced inner map is a value, never released"
    (let [a (atom (tmap 100 (fn [i] {:x i :y 0})))
          s @a
          U (into [:x :y] (range 100))
          ops (into (into (mapv (fn [i] [:s4 update-in [i :y] inc]) (range 100))
                          (mapv (fn [i] [:s4 assoc-in [i :x] (mod (* 7 i) 1000)]) (range 100)))
                    (mapv (fn [i] [:s4 assoc-in [i :x] (mod (* 11 i) 1000)]) (range 100)))]
      (highwater "BY DESIGN statement assoc-in / update-in, 100 nested maps" a ops 34)
      (is (same? U s (tmap 100 (fn [i] {:x i :y 0}))))
      (is (same? U @a (tmap 100 (fn [i] {:x (mod (* 11 i) 1000) :y 35}))))))
  (testing "merge as the swap fn: a core fn the protocol does not know"
    (let [a (atom (table 300))
          s @a]
      (highwater "BY DESIGN (swap! a merge {k v}), a 300-entry map" a (mapv (fn [i] [:s3 merge {i (- i)}]) (range 300)) 2)
      (is (same? U300 s (table 300)))
      (is (same? U300 @a (tmap 300 (fn [i] (- i))))))))
