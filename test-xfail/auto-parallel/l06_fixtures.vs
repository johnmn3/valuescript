;; gaps: APF-2 APF-3 APF-4 APF-5 APF-6 APF-7 APF-8 APF-9 APF-10 APF-11 · constraints: C1 C2 C3 C4 C5 C10 C14 C17
;;
;; Shared fixtures of the L06 auto-parallel tests (sub-plan section 2, "Shared test fixtures"): the deterministic data
;; vector, the size roster and the parallel-safe transducer roster. The dispatch counters' readers live in their own
;; fixture, l06_par_stats.vs, so a value test needs no js/kr.par_* row to compile (a builder without the counters' rows
;; still answers every value assertion; only the dispatch-shape assertions need them).
;;
;; Not a test file (no _test suffix): `vs test` compiles each *_test.vs as its own program and composes a required sibling
;; namespace from the file's own directory (scripts/vs-wasm-leg lib_roots, VS_SOURCE_DIR first).
(ns l06-fixtures)

(def ^:private lcg-a 1103515245)
(def ^:private lcg-c 12345)
(def ^:private lcg-m 2147483648)

(defn l06-data
  "n deterministic items in [0, 999] from the LCG x' = (mod (+ (* 1103515245 x) 12345) 2147483648), seeded by seed
   (seeds 1, 2, 3 are the fixed seeds; (l06-data 1 1025) is the canonical two-chunk input)."
  [seed n]
  (loop [x seed i 0 acc []]
    (if (< i n)
      (let [x2 (mod (+ (* lcg-a x) lcg-c) lcg-m)]
        (recur x2 (inc i) (conj acc (mod x2 1000))))
      acc)))

;; one chunk, two chunks, the chunk boundary on both sides, ten chunks (m-auto-par-chunk-size is 1024)
(def l06-sizes [1 2 1023 1024 1025 10000])

;; VSv1's PAR_SAFE roster (1b37d45e:src/vs/macros.js:1465-1468) minus random-sample (nondeterministic: C1 pins its
;; count bounds instead) and minus dedupe / take-while / halt-when (C2 moves them out of the roster: a per-chunk
;; take-while answered 1005 items where the sequential reference answers 1000). The names are what the C1 deftests
;; spell out as literal step forms (the =>> / => macros need step forms, not transducer values).
(def l06-par-safe-xfs
  [["map" (map inc)]
   ["filter" (filter odd?)]
   ["remove" (remove odd?)]
   ["keep" (keep #(when (odd? %) (* 2 %)))]
   ["mapcat" (mapcat (fn [x] [x x]))]
   ["cat" cat]
   ["replace" (replace {1 :one 2 :two})]])
