;; soak.vs — tier 3's soak (docs/maintenance.md): under churn the slab plateaus, and at the end no block leaks.
;;
;; THE CHURN. Four futures swap one atom at a time (the contention domain of docs/contention-domains.md: every swap a
;; CAS, a lost one rebuilt and retried), each round 4 × 1,500 swaps over 512 keys — an assoc of a fresh map holding a
;; vector, a string and a boxed long past the box table, or every fifth swap a dissoc — so the atom's value stays
;; bounded (≤ 512 entries) while every swap supersedes a root, its path and the value it replaced. THE TALLY
;; (docs/memory-model.md) must give all of it back: what a swap superseded at the flush, what a lost CAS built and no
;; holder took at once.
;; THE KEY'S ARITHMETIC STAYS UNDER 4,096 (2026-12-04). An integer of 4,096..65,535 boxes ONCE into THE WIDE TABLE's
;; permanent slot (program_runtime.vs $bc_wide, 2026-11-22), never freed by design, so a churn whose sums pass through
;; that range leaves one live block per distinct sum for the run. MEASURED on the shipped pair (source c50888b67) with
;; the key (rem (+ (* r 7919) (* w 104729) i) 512): worker 0's sums r·7919 + i of rounds 1–8 sit in the table, and the
;; samples rose 1,525–1,538 a round over rounds 1–8 (+33 at round 9, whose sums pass 65,535) — 12,000 table boxes —
;; and the end read 25,155 against base 12,333 (-> LEAKS) with the state empty, unchanged after three epoch advances,
;; a sweep and four swaps of another atom (25,211). The small-int table (0..4,095) is built whole at its first use, before
;; `base`, and the boxed long :n stays past 65,535, in the direct-mapped cache, whose entries hold no box.
;;
;; THE MEASUREMENT. Live blocks (vs.memstat, the sum over the classes) are read BETWEEN top-level forms, as the retention
;; tests read them (test/vs/pmap_release_test.vs): a form's own garbage is gone at its end, so what the next form sees
;; live is what was kept. Each `(round! k)` below is its own top-level form, and reads the count before it churns.
;;   base   live before the atom exists
;;   early  the highest reading over rounds 4–13 (rounds 0–3 are the warm-up: the map grows to its key space)
;;   late   the highest reading over rounds 14–23
;;   end    live after the atom is emptied and dropped, read by a later form
;; PASS when late ≤ early + max(early/20, 2,000) (a plateau: the late half holds no more than the early half, within 5%)
;; and end ≤ base + 2,000 (nothing leaked; the slack covers the samples vector and the futures' own records).
;; It prints `SOAK: rounds=24 swaps=<n> base=<b> early=<e> late=<l> end=<x> -> PASS` and exits 0; a failure prints
;; `-> GROWS` or `-> LEAKS` and throws past the top level (RUN-TRIP, exit 1). Run it on the mesh: `bin/vs run
;; test/perf/soak.vs` (a thread a core).
(ns soak
  (:require [vs.memstat :as m]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))

(def per-worker 1500)
(def workers 4)
(def keyspace 512)

(def base (live-blocks))
(def state (atom {}))
(def samples (atom []))
(def swaps (atom 0))

(defn- churn! [r w]
  (loop [i 0]
    (when (< i per-worker)
      (let [k (rem (+ (* r 37) (* w 131) i) keyspace)]   ;; at most 23·37 + 3·131 + 1,499 = 2,743: the small-int table
        (if (zero? (rem i 5))
          (swap! state dissoc k)
          (swap! state assoc k {:r r :w w :v (vec (range (rem i 17))) :s (str "v" r "-" i) :n (+ 100000 i)})))
      (recur (inc i))))
  per-worker)

(defn round! [r]
  (swap! samples conj (live-blocks))
  (let [fs (mapv (fn [w] (future (churn! r w))) (range workers))]
    (swap! swaps + (reduce + (map deref fs)))
    nil))

(round! 0)
(round! 1)
(round! 2)
(round! 3)
(round! 4)
(round! 5)
(round! 6)
(round! 7)
(round! 8)
(round! 9)
(round! 10)
(round! 11)
(round! 12)
(round! 13)
(round! 14)
(round! 15)
(round! 16)
(round! 17)
(round! 18)
(round! 19)
(round! 20)
(round! 21)
(round! 22)
(round! 23)
(swap! samples conj (live-blocks))

(reset! state {})

(def end (live-blocks))

(let [s @samples
      early (reduce max (subvec s 4 14))
      late (reduce max (subvec s 14 25))
      grows? (> late (+ early (max (quot early 20) 2000)))
      leaks? (> end (+ base 2000))
      verdict (cond grows? "GROWS" leaks? "LEAKS" :else "PASS")]
  (println (str "SOAK: rounds=24 swaps=" @swaps " base=" base " early=" early " late=" late " end=" end " -> " verdict))
  (println (str "SOAK-SAMPLES: " (pr-str s)))
  (when-not (= verdict "PASS")
    (throw (ex-info (str "soak " verdict) {:base base :early early :late late :end end}))))
