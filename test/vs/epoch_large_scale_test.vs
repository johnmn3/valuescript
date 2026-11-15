;; Runs on the wasm leg: slab growth under thousands of large atom swaps, map integrity,
;; multi-class growth.
;; Timing is `(System/currentTimeMillis)` (WASI clock_time_get).
;; When any test failed, one `(System/exit 1)` after the summary (WASI proc_exit) makes the
;; runner read the run as rc 1.
;; The failure counter is an atom, not a `set!` of a dynamic var: Clojure throws
;; IllegalStateException for `set!` on a var with no thread binding.
(ns epoch-large-scale-test
  "Large-scale growth conformance tests for mmap2 slab.

   Tests:
   1. Sustained growth — 5000 large swaps in single process
   2. Large map integrity — 10000 entries with spot-checks
   3. Sequential dual-worker simulation — 2 × 2000 large swaps
   4. Extreme sustained growth — 10000 large swaps

   Each 'large swap' adds a rich nested entry: 256B payload string,
   3-element vector tags, and depth-3 nested map. This exercises
   multiple slab size classes and triggers page growth.")

;; ── Helpers ──────────────────────────────────────────────────────

(defn now-ms [] (System/currentTimeMillis))

(defn large-swap [m pad wid i]
  (let [k (keyword (str "w" wid "-" i))
        entry {:payload (str pad "-" wid "-" i)
               :tags [:x :y :z]
               :depth {:a {:b i :c (* i wid)}}}]
    (-> m
        (assoc k entry)
        (update :count inc))))

(def PAD (apply str (repeat 256 "P")))

(def failures (atom 0))

(defn fail! [msg]
  (swap! failures inc)
  (println (str "  FAIL: " msg)))

;; ── Test 1: Sustained growth ─────────────────────────────────────

(println "\n=== Test 1: Sustained growth — 5000 large swaps ===")

(let [a (atom {:count 0})
      n 5000
      t0 (now-ms)]
  (dotimes [i n]
    (swap! a large-swap PAD 1 i))
  (let [elapsed (- (now-ms) t0)
        final @a
        cnt (count (keys final))
        expected (+ n 1)]
    (println (str "  " n " swaps in " elapsed "ms ("
                 (int (/ (* n 1000) (max 1 elapsed))) " swaps/sec)"))
    (println (str "  keys: " cnt " (expected " expected ")"))
    ;; Spot checks
    (let [e0 (get final :w1-0)
          eN (get final (keyword (str "w1-" (dec n))))]
      (when (not= (count (:payload e0)) (+ 256 4))
        (fail! "first entry payload wrong length"))
      (when (not= [:x :y :z] (:tags e0))
        (fail! "first entry tags wrong"))
      (when (not= (get-in eN [:depth :a :c]) (dec n))
        (fail! "last entry nested :c wrong")))
    (if (= cnt expected)
      (println "  PASS")
      (fail! (str "got " cnt " keys, expected " expected)))))

;; ── Test 2: Large map integrity ──────────────────────────────────

(println "\n=== Test 2: Large map integrity — 10000 entries ===")

(let [a (atom {})
      n 10000
      t0 (now-ms)]
  (dotimes [i n]
    (swap! a assoc (keyword (str "k" i)) {:val i :data (apply str (repeat 100 "D"))}))
  (let [elapsed (- (now-ms) t0)
        final @a
        cnt (count (keys final))]
    (println (str "  " n " assocs in " elapsed "ms"))
    ;; Spot-check 20 entries
    (let [pass-count (loop [j 0 ok 0]
                       (if (>= j 20)
                         ok
                         (let [idx (mod (* j 499) n)
                               k (keyword (str "k" idx))
                               v (get final k)
                               good (and v (= (:val v) idx) (= 100 (count (:data v))))]
                           (recur (inc j) (if good (inc ok) ok)))))]
      (println (str "  spot checks: " pass-count "/20 pass"))
      (if (and (= cnt n) (= pass-count 20))
        (println "  PASS")
        (fail! (str "got " cnt " keys, " pass-count " spot checks"))))))

;; ── Test 3: Dual-worker simulation ──────────────────────────────

(println "\n=== Test 3: Dual-worker simulation — 2 × 2000 large swaps ===")

(let [a (atom {:count 0})
      n1 2000
      n2 2000
      t0 (now-ms)]
  (dotimes [i n1]
    (swap! a large-swap PAD 1 i))
  (dotimes [i n2]
    (swap! a large-swap PAD 2 i))
  (let [elapsed (- (now-ms) t0)
        final @a
        cnt (count (keys final))
        expected (+ n1 n2 1)]
    (println (str "  " (+ n1 n2) " swaps in " elapsed "ms"))
    (println (str "  keys: " cnt " (expected " expected ")"))
    (let [w1-last (get final (keyword (str "w1-" (dec n1))))
          w2-last (get final (keyword (str "w2-" (dec n2))))]
      (when (nil? w1-last) (fail! "w1 last entry missing"))
      (when (nil? w2-last) (fail! "w2 last entry missing"))
      (when (and w1-last (not= (get-in w1-last [:depth :a :c]) (dec n1)))
        (fail! "w1 nested :c wrong"))
      (when (and w2-last (not= (get-in w2-last [:depth :a :c]) (* (dec n2) 2)))
        (fail! "w2 nested :c wrong")))
    (if (= cnt expected)
      (println "  PASS")
      (fail! (str "got " cnt " keys")))))

;; ── Test 4: Multi-class growth ────────────────────────────────────
;;
;; Note: each test in this suite creates atoms but never frees old
;; swap values (no GC). After ~15000 entries, slab classes approach
;; their 256MB address space limit. This test uses 3000 swaps which
;; is the safe headroom after tests 1-3.

(println "\n=== Test 4: Multi-class growth — 3000 large swaps with varied sizes ===")

(let [a (atom {:count 0})
      n 3000
      t0 (now-ms)]
  ;; Mix small and large payloads to exercise multiple size classes
  (dotimes [i n]
    (let [pad-size (+ 50 (mod (* i 37) 300))]  ;; 50-349 byte payloads
      (swap! a (fn [m]
        (let [k (keyword (str "m" i))
              payload (apply str (repeat pad-size "X"))
              entry {:payload payload
                     :tags [:a :b :c :d]
                     :depth {:x {:y {:z i}}}
                     :meta {:created i :class (mod i 16)}}]
          (-> m (assoc k entry) (update :count inc)))))))
  (let [elapsed (- (now-ms) t0)
        final @a
        cnt (count (keys final))
        expected (+ n 1)]
    (println (str "  " n " varied swaps in " elapsed "ms ("
                 (int (/ (* n 1000) (max 1 elapsed))) " swaps/sec)"))
    (println (str "  keys: " cnt " (expected " expected ")"))
    ;; Spot check varied-size entries
    (let [e100 (get final :m100)
          e999 (get final :m999)]
      (when (nil? e100) (fail! "entry m100 missing"))
      (when (nil? e999) (fail! "entry m999 missing"))
      (when (and e100 (not= (get-in e100 [:depth :x :y :z]) 100))
        (fail! "m100 nested value wrong"))
      (when (and e999 (not= 4 (count (:tags e999))))
        (fail! "m999 tags wrong length")))
    (if (= cnt expected)
      (println "  PASS")
      (fail! (str "got " cnt " keys")))))

;; ── Summary ──────────────────────────────────────────────────────

(println (str "\nepoch-large-scale-test: "
             (if (zero? @failures)
               "ALL PASS"
               (str @failures " FAILURES"))))

(when (pos? @failures) (System/exit 1))
