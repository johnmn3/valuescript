;; vs-test-timeout: 240
;; gaps: none · constraints: none
(ns memstat-test
  "vs.memstat reads the kernel's receipts bank by bank: a lap sees the blocks a vector's build allocates, in the classes
   its nodes take; a snapshot's banks agree with one another (the classes' blocks fit in the regions the slab claimed,
   which sit under the last sound slot and inside the linear memory); json writes what a host parses."
  (:require [vs.memstat :as m]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(deftest a-lap-sees-what-a-build-allocates
  (m/lap!)
  (let [v (vec (range 5000))
        lap (m/lap!)
        [allocated _] (m/lap-bytes lap)]
    (is (= 5000 (count v)))
    (is (= 34 (count lap)))
    ;; 5,000 boxed-or-cached numbers in 32-way leaves: at least the 156 full leaves' bytes
    (is (< (* 156 3200) allocated))
    ;; a 32-slot leaf is class 12's (vec.vs: size_to_class(265 + 32 x EXTCID_CORE) = 2,313 B -> 3,200 B; it was class 14's
    ;; at the wider slot). MEASURED 2026-12-04 on the landed pair (source c50888b67): 164 class-12 blocks, 671,104 B.
    (is (<= 156 (nth lap 12))))
  (let [quiet (m/lap!)]
    (is (= 34 (count quiet)))))

(deftest a-lap-sees-class-15
  ;; a 40,000-byte array is a class-15 block (past class 14's 10,240 B), which the kernel's per-class tracking does
  ;; not count; the lap carries it from class 15's census
  (m/lap!)
  (let [b (byte-array 40000)
        lap (m/lap!)
        [allocated _] (m/lap-bytes lap)]
    (is (= 40000 (count b)))
    (is (<= 40000 (nth lap 32)))
    (is (<= 40000 allocated))))

(deftest a-snapshot-is-coherent
  (let [s (m/snapshot)
        cls (:classes s)
        capacity (reduce + (map * (:total cls) (m/block-sizes)))]
    (is (pos? (:regions-claimed s)))
    (is (<= (:regions-claimed s) (:last-region-slot s)))
    ;; the classes' blocks fit inside the claimed regions (a page's header and bitmap take the rest)
    (is (< 0 capacity (* (:regions-claimed s) 1048576)))
    ;; every claimed region lies inside the linear memory: 64 KB header + 1 MB a region
    (is (<= (+ 65536 (* (:regions-claimed s) 1048576)) (* (:pages s) 65536)))
    (is (= 16 (count (:live cls)) (count (:total cls)) (count (:pages cls))))
    (is (every? true? (map <= (:live cls) (:total cls))))
    (is (= 14 (count (:c15 s))))
    (is (= 10 (count (:epoch s))))
    (is (= 15 (count (:ledger s))))
    (is (= 12 (count (:allocator s))))
    (is (= 10240 (nth (m/block-sizes) 14)))
    (is (= 0 (nth (m/block-sizes) 15)))))

(deftest json-writes-a-snapshot
  (is (= "{\"a\":[1,2],\"b\":\"x\\\"y\",\"c\":null,\"d\":true,\"e\":\"kw\"}"
         (m/json {:a [1 2] :b "x\"y" :c nil :d true :e :kw})))
  (let [j (m/json (m/snapshot))]
    (is (str/starts-with? j "{\"pages\":"))
    (is (str/includes? j "\"classes\":{\"live\":["))))
