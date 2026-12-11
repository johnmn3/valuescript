;; vs-test-timeout: 300
;; gaps: TS-U5.2
(ns u5-map-entries-test
  "Unit 5, a map read in place (docs/type-system/U5-fused-pipelines.md §2.10, PLAN.md §5 \"a map's entries in place\"): a
   fused pipeline over a plain hash map whose first stage only reads its entry (destructures it, or takes key / val)
   walks the kernel's cursor (program_runtime.vs rt_map_reduce_kv, mode 0) and mints no MapEntry, so it allocates per
   entry what `reduce-kv` — the cursor alone — allocates. NEGATIVE: an entry that reaches the sink is a MapEntry. Red
   today: F1's seq walk (arm 3) and the lazy `map` read the map's seq, one MapEntry and one cell an entry, and a
   step-less reduce takes mode 1, one MapEntry a step (`ment`)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; the sites sit in top-level defns: the walk enters a defn's body, never a deftest's or an is's
(defn- m-kv [m] (reduce-kv (fn [a _ x] (+ a x)) 0 m))                           ;; the cursor alone: no entry (lane D3)
(defn- m-destr [m] (reduce + 0 (map (fn [[k x]] x) m)))
(defn- m-val [m] (transduce (map val) + 0 m))
(defn- m-key-filter [m] (reduce + 0 (map val (filter (fn [e] (even? (key e))) m))))
(defn- m-step [m] (reduce (fn [a e] (+ a (val e))) 0 m))                          ;; step-less: F reads the entry only
(defn- m-into-entries [m] (into [] (map identity) m))                             ;; NEGATIVE: the entry escapes

(def ^:private m1 (zipmap (range 1000) (range 1000)))
(def ^:private m2 (zipmap (range 2000) (range 2000)))

(deftest a-map-source-mints-no-entry
  (let [[k1 c1] (allocs #(m-kv m1))
        [k2 c2] (allocs #(m-kv m2))
        cursor (- c2 c1)]                    ;; the cursor's own cost for 1,000 more entries (its key images)
    (is (= [499500 1999000] [k1 k2]))
    (doseq [[nm p want1] [["destructured [k x]" m-destr 499500] ["val" m-val 499500]
                          ["a key filter, then val" m-key-filter 249500] ["a step-less reduce reading val" m-step 499500]]]
      (testing nm
        (let [[r1 a1] (allocs #(p m1))
              [_ a2] (allocs #(p m2))]
          (is (= want1 r1))
          (is (= cursor (- a2 a1)) (str nm ": " (- a2 a1) " allocations for 1,000 more entries; the cursor alone " cursor)))))))

(deftest an-escaping-entry-is-a-map-entry
  (let [es (m-into-entries {:a 1 :b 2 :c 3})]
    (is (every? map-entry? es))
    (is (= (set (seq {:a 1 :b 2 :c 3})) (set es)))
    (is (= 3 (count es)))))
