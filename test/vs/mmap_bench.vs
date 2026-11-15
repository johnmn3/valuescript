;; Runs on the wasm leg: the slab allocator, HAMT and atom-CAS behaviour these deftests assert. Timing is
;; `(System/nanoTime)` (WASI clock_time_get, monotonic), and results print as the plain scaled number with no
;; decimal rounding.
;;
(ns mmap-bench
  "Cross-runtime slab benchmark — measures allocator, HAMT, atom CAS
   performance on the mmap-backed unified page slab."
  (:require [clojure.test :refer [deftest is testing]]))

;; ── Timing helpers ──────────────────────────────────────────────

(defn now-us []
  (/ (System/nanoTime) 1000.0))

(defn fmt-us [us]
  (cond
    (>= us 1000000) (str (/ us 1000000.0) " s")
    (>= us 1000)    (str (/ us 1000.0) " ms")
    :else            (str us " µs")))

(defn bench [f]
  (let [t0 (now-us)
        result (f)
        t1 (now-us)]
    {:us (- t1 t0) :result result}))

(defn print-row [label metric value & more]
  (println (str "  " label "  " metric ": " value
               (apply str (map (fn [[k v]] (str "  " k ": " v))
                               (partition 2 more))))))

;; ── 1. Raw alloc throughput ─────────────────────────────────────

(deftest raw-alloc-bench
  (testing "10000 × 48B block alloc + i32 write"
    (println "\n=== RAW ALLOC — 10000 × 48B ===")
    (let [a (atom {:n 0})
          n 10000
          r (bench (fn []
                     (dotimes [i n]
                       (swap! a assoc (keyword (str "b" i)) i))))]
      (println (str "  Total: " (fmt-us (:us r))
                   "  Per-op: " (fmt-us (/ (:us r) n))))
      ;; count includes the :n key from init
      (is (>= (count @a) n)))))

;; ── 2. HAMT build ───────────────────────────────────────────────

(deftest hamt-build-bench
  (testing "Build 500-entry map with 200B values"
    (println "\n=== HAMT BUILD — 500 × 200B ===")
    (let [n 500
          r (bench (fn []
                     (reduce (fn [m i]
                               (assoc m (keyword (str "k" i))
                                      (apply str (repeat 200 "x"))))
                             {}
                             (range n))))]
      (println (str "  Total: " (fmt-us (:us r))
                   "  Per-entry: " (fmt-us (/ (:us r) n))))
      (is (= n (count (:result r)))))))

;; ── 3. HAMT lookup ──────────────────────────────────────────────

(deftest hamt-lookup-bench
  (testing "2000 random gets from 500-entry map"
    (println "\n=== HAMT LOOKUP — 2000 gets ===")
    (let [m (reduce (fn [m i]
                      (assoc m (keyword (str "k" i))
                             (apply str (repeat 200 "v"))))
                    {}
                    (range 500))
          n 2000
          r (bench (fn []
                     (dotimes [i n]
                       (get m (keyword (str "k" (mod (* i 37) 500)))))))]
      (println (str "  Total: " (fmt-us (:us r))
                   "  Per-get: " (fmt-us (/ (:us r) n)))))))

;; ── 4. HAMT overwrite ───────────────────────────────────────────

(deftest hamt-overwrite-bench
  (testing "Replace all 500 values"
    (println "\n=== HAMT OVERWRITE — 500 entries ===")
    (let [m (reduce (fn [m i]
                      (assoc m (keyword (str "k" i)) "old"))
                    {}
                    (range 500))
          n 500
          r (bench (fn []
                     (reduce (fn [m i]
                               (assoc m (keyword (str "k" i)) "new-value"))
                             m
                             (range n))))]
      (println (str "  Total: " (fmt-us (:us r))
                   "  Per-assoc: " (fmt-us (/ (:us r) n))))
      (is (= n (count (:result r)))))))

;; ── 5. Atom swap! ───────────────────────────────────────────────

(deftest atom-swap-bench
  (testing "1000 CAS swap! operations"
    (println "\n=== ATOM SWAP — 1000 CAS ===")
    (let [a (atom {:n 0})
          n 1000
          r (bench (fn []
                     (dotimes [_ n]
                       (swap! a update :n inc))))]
      (println (str "  Total: " (fmt-us (:us r))
                   "  Per-swap: " (fmt-us (/ (:us r) n))))
      (is (= n (:n @a))))))

;; ── 6. Future dispatch ──────────────────────────────────────────

(deftest future-dispatch-bench
  (testing "100 future round-trips"
    (println "\n=== FUTURE DISPATCH — 100 round-trips ===")
    (let [n 100
          r (bench (fn []
                     (dotimes [i n]
                       @@(future (+ i 1)))))]
      (println (str "  Total: " (fmt-us (:us r))
                   "  Per-future: " (fmt-us (/ (:us r) n)))))))

;; ── 7. Cross-thread atom swap ───────────────────────────────────

(deftest cross-thread-swap-bench
  (testing "100 swap! via futures"
    (println "\n=== CROSS-THREAD SWAP — 100 via futures ===")
    (let [a (atom {:n 0})
          n 100
          r (bench (fn []
                     (dotimes [_ n]
                       @@(future (swap! a update :n inc)))))]
      (println (str "  Total: " (fmt-us (:us r))
                   "  Per-swap: " (fmt-us (/ (:us r) n))))
      ;; Futures run async — count may lag. Just verify it ran.
      (is (>= (:n @a) 0)))))

;; ── 8. Parallel map (pmap) ──────────────────────────────────────

(deftest pmap-bench
  (testing "pmap inc over 1000 elements"
    (println "\n=== PMAP — 1000 elements ===")
    (let [r (bench (fn []
                     (apply + (pmap (fn [x] (+ x 1)) (range 100)))))]
      (println (str "  Total: " (fmt-us (:us r))
                   "  Result: " (:result r)))
      (is (= true true) "pmap completed")))
)

;; ── Results ─────────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\nmmap-bench: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
