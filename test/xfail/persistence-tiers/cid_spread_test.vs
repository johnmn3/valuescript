;; gaps: G12 · constraints: L14/C4
(ns cid-spread-test
  "L14 C4 (G12) — a page CID is not predictable from the page sequence. VSv1 minted each page CID from a per-boot salt
   (1b37d45e:src/vs/eve/sio.js; alloc.vs next_page_cid ports the recipe: SHA-256 over [salt:32][counter:8][class:1]),
   so the CIDs of consecutive pages share no prefix beyond the class byte and none is its predecessor plus one.
   Read through program_runtime.vs's rt-kstat-page-cid receipt (words 0..3 the region's 16-byte CID, word 5 the region
   count). Fails today: the receipt does not exist on the committed builder (the name does not resolve), and the shipped
   kernel provisions no salt on the program's boot (L14 §1, C3)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- kword [s i] (bit-and (vs.core/rt-kstat-at s i) 0xffffffff))
(defn- cid-bytes [s] (vec (mapcat (fn [w] (map (fn [i] (bit-and (unsigned-bit-shift-right (kword s w) (* 8 i)) 255)) (range 4)))
                                  (range 4))))
(defn- region-cid [r]
  (let [s (vs.core/rt-kstat-page-cid (+ 65536 (* r 1048576) 64))
        b (cid-bytes s)]
    (vs.core/rt-kstat-free s)
    b))
(defn- region-count []
  (let [s (vs.core/rt-kstat-page-cid 65600) n (vs.core/rt-kstat-at s 5)] (vs.core/rt-kstat-free s) n))
(defn- le [bs] (reduce (fn [a b] (+ (* a 256) b)) 0 (reverse bs)))

;; ~110 fresh 1 MB pages of vector nodes (a class-14 leaf is 10 KB; 32 elements a leaf)
(def big (vec (range 340000)))

(deftest consecutive-cids-share-no-prefix
  (let [n (region-count)
        cids (filterv (fn [c] (not= c (vec (repeat 16 0)))) (mapv region-cid (range (max 0 (- n 100)) n)))]
    (testing "the last 100 regions are pages with CIDs (a coalesced run's inner regions carry none)"
      (is (< 50 (count cids)) (str (count cids) " CIDs of " n " regions")))
    (testing "no two CIDs share bytes 1..8 (the prefix beyond the class byte)"
      (is (= (count cids) (count (distinct (map (fn [c] (subvec c 1 9)) cids))))))
    (testing "no CID is [seq | 0]: the high half is never zero"
      (is (every? (fn [c] (not= (subvec c 8 16) (vec (repeat 8 0)))) cids)))
    (testing "no CID is its predecessor plus one"
      (is (not-any? (fn [[a b]] (= (le (subvec b 0 8)) (+ 1 (le (subvec a 0 8))))) (map vector cids (rest cids)))))
    (is (= 340000 (count big)))))
