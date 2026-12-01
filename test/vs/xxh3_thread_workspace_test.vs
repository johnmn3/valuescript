(ns xxh3-thread-workspace-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Wave 8, THE KEYWORD PROBE: kernel xxhash.vs xxh3_128 takes thread_word.vs thw_xxh_ws, a 128-B workspace made once per
;; thread, where it claimed (alloc_block 5) and freed one on every call; a 0-3-byte input takes none.
;;  - THE ANSWERS: `hash` (eve's scheme, xxh3_128 of a value's canonical bytes) of strings and keywords at every length
;;    path of xxh3_128 (0, 1-3, 4-8, 9-16, 17-128, 129-240, the long path at 241+ and past one 1,024-byte block) equals
;;    the value the base pair 4ce95931 answered before the change (captured 2026-11-30, 2:2x PM ET); and a keyword-keyed
;;    map answers every one of those keys.
;;  - THE ALLOCATIONS: 1,000 keyword lookups claim fewer than 1,000 class-5 (128-B) blocks — the old workspace was one
;;    class-5 claim a hash. No Java interop (a bare probe pair resolves no Java shim).

(def lens [0 1 2 3 4 5 7 8 9 15 16 17 31 32 33 63 64 65 127 128 129 130 238 239 240 241 242 1023 1024 1025 2000])
(defn s-of [n] (apply str (map #(char (+ 97 (rem (* 7 %) 26))) (range n))))

;; [length (hash string) (hash keyword)] on base pair 4ce95931
(def base-hashes
  [[0 504630184 1938923379] [1 -1341539480 -511236495] [2 1262463473 1301433999] [3 1609950982 -2026046157]
   [4 -1063486994 -291229242] [5 537478672 1943632792] [7 -687811905 -1910279601] [8 -338502077 39786620]
   [9 -969918953 2050373313] [15 -9314458 115740973] [16 834604226 1846912239] [17 191895701 -923121941]
   [31 183926266 1419125655] [32 2139760574 1795986450] [33 -853949107 -1326331142] [63 -726734421 128333158]
   [64 -1949705441 1571497883] [65 -1164147896 -307364208] [127 -229566742 -343735807] [128 1514036098 -1476685980]
   [129 -1294355571 1719641584] [130 1238465347 -990965386] [238 -1942749282 -1775257453] [239 198585078 389923614]
   [240 595246952 545492690] [241 -1226049437 -998734590] [242 -1614628632 -547969601] [1023 -1769566307 112345712]
   [1024 -850250809 936290516] [1025 -2061864556 1323895526] [2000 -1279234922 -29030993]])

(deftest hashes-unchanged-at-every-length-path
  (is (= base-hashes (mapv (fn [n] [n (hash (s-of n)) (hash (keyword (str "k" (s-of n))))]) lens))))

(deftest hashes-repeat-on-one-thread
  ;; the workspace is reused call after call: the same input answers the same hash, interleaved with other lengths
  (let [ks (mapv #(s-of %) lens)
        a (mapv hash ks)
        b (mapv hash (reverse ks))]
    (is (= a (vec (reverse b))))))

(deftest keyword-lookups-at-every-length
  (let [ks (mapv #(keyword (str "k" (s-of %))) lens)
        m (zipmap ks (range))]
    (is (= (vec (range (count lens))) (mapv #(get m %) ks)))
    (is (= (vec (range (count lens))) (mapv #(% m) ks)))
    (is (nil? (get m :not-a-key)))))

(defn class5-allocs [f]
  (start-alloc-tracking)
  (f)
  (let [rows (stop-alloc-tracking)]
    (reduce + 0 (map :allocs (filter #(= 5 (:cls %)) rows)))))

(deftest keyword-lookups-claim-no-hash-workspace
  (let [m {:a 1 :bb 2 :name 3 :a-longer-keyword-name 4}]
    (testing "a 1-3-byte key (no workspace) and keys past 3 bytes (the thread's workspace)"
      (doseq [k [:a :bb :name :a-longer-keyword-name]]
        (let [n (class5-allocs #(dotimes [_ 1000] (get m k)))]
          (is (< n 1000) (str k " claimed " n " class-5 blocks over 1,000 lookups")))))))
