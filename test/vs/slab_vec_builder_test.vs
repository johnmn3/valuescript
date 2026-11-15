;; The slab vector builder in jit_wasm.vs (`-acc-*`: the 'ACCB' handle over a 'vec ' data block, the persistent
;; conj, the seal), on the wasm leg. kernel_collections.vs's `-acc-*` is not a pair member on this leg, so only
;; jit_wasm.vs's builder is exercised.
;; jit_wasm.vs's builder has no linear push!, so pin 2 (the doubling boundary) runs as a conj chain on the latest
;; handle, which appends in place while fill == len and len < cap (jit_wasm.vs -acc-append) — the 10 -> 22
;; doubling. Every pin below is read from jit_wasm.vs's -acc-* block (-ACC-CAP0 10, -acc-cap-for).
;;
;; The sealed-element pins read `frame-slot-int`: the builder stores each element as a raw word
;; (jit_wasm.vs -acc-append), and `frame-slot-offset` would answer that word as a REFERENCE, so
;; `(= 7000000 (frame-slot-offset f 0))` would compare a number with an offset (measured:
;; `FAIL: (= 7000000 #object[])`). `jw-elems` (-acc-nth) is a raw read too.
;;
(ns slab-vec-builder-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]))


;; THE SLAB VECTOR BUILDER, one
;; representation for the analyzer's accumulators and the emitter's vectors
;; (program-runtime.wat "THE SLAB VECTOR BUILDER"; kernel_collections.vs `-acc-*`; jit_wasm.vs `-acc-*`).
;;
;; What this pins, by execution over a real slab (jit_wasm.vs's builder writes through the
;; frame family; kernel_collections.vs's `-acc-*` lays out the same bytes, so a builder
;; minted by one is readable by the other):
;;   1. the layout — HANDLE 'ACCB' @0 · 2 @16 · data @24 · len @28; DATA 'vec ' @0 ·
;;      fill @16 · cap @20 · elements @24+4i;
;;   2. the LINEAR push across a doubling boundary (cap 10 -> 22): the handle offset is
;;      stable, count / nth answer every element, the data block moved;
;;   3. the PERSISTENT conj: the receiver keeps its length; two conjs on one receiver
;;      answer two different vectors (the second copies — the shared slot is taken);
;;   4. seal: len == fill answers the data block itself, re-tagged for a list consumer,
;;      and a push through the handle afterwards does not write the sealed FORM; a
;;      shorter handle over shared data seals as an exact copy;
;;   (the knc / jit_wasm.vs cross-read is not exercised on this leg; see the header).

;; Helpers: `jw-elems` reads a handle's elements back through -acc-len / -acc-nth;
;; `chain` builds a handle by conj-ing each x onto the latest handle, starting from
;; -acc-empty. Every builder here is jit_wasm.vs's, so all reads go through the frame
;; family (`frame-slot-int` / `frame-count`) on the one slab the runner provides.

(defn- jw-elems [h] (let [n (jw/-acc-len h)] (loop [i 0 acc []] (if (< i n) (recur (inc i) (conj acc (jw/-acc-nth h i))) acc))))
(defn- chain [xs] (loop [h (jw/-acc-empty) xs xs] (if (empty? xs) h (recur (jw/-acc-conj h (first xs)) (rest xs)))))

(deftest slab-vec-builder-layout
  (testing "a fresh builder: an 'ACCB' handle of two slots over an empty 'vec ' data block of capacity 10"
    (let [h (jw/-acc-empty)]
      (is (jw/-acc-handle? h))
      (is (= 0x42434341 (frame-slot-int h -6)))          ;; 'ACCB' @+0
      (is (= 2 (frame-count h)))                        ;; two slots
      (is (= 0 (jw/-acc-len h)))
      (let [d (jw/-acc-data h)]
        (is (= 0x76656320 (frame-slot-int d -6)))        ;; 'vec ' @+0
        (is (= 0 (frame-count d)))                      ;; fill @+16
        (is (= 10 (frame-slot-int d -1)))))              ;; cap @+20
    (is (not (jw/-acc-handle? 0)))
    (is (not (jw/-acc-handle? nil)))))

(deftest slab-vec-builder-chain-across-doubling
  (testing "12 conjs on the latest handle across the cap-10 boundary: in place to 10, then one copy at cap 22"
    (let [h10 (chain [0 100000 200000 300000 400000 500000 600000 700000 800000 900000])
          d10 (jw/-acc-data h10)
          h12 (jw/-acc-conj (jw/-acc-conj h10 1000000) 1100000)]
      (is (= 10 (frame-slot-int d10 -1)))                ;; still the first block: every append was in place
      (is (= 12 (jw/-acc-len h12)))
      (is (not (= d10 (jw/-acc-data h12))))                 ;; the data block doubled (moved)
      (is (= 22 (frame-slot-int (jw/-acc-data h12) -1)))
      (is (= 12 (frame-count (jw/-acc-data h12))))      ;; fill == len
      (is (= [0 100000 200000 300000 400000 500000 600000 700000 800000 900000 1000000 1100000] (jw-elems h12)))
      (is (= 1100000 (jw/-acc-nth h12 11))))))

(deftest slab-vec-builder-persistent-conj
  (testing "conj never writes the receiver; two conjs on one receiver diverge"
    (let [h (jw/-acc-empty)
          h1 (jw/-acc-conj h 111111)
          h2 (jw/-acc-conj h1 222222)
          h3 (jw/-acc-conj h1 333333)]                      ;; h1's data has slot 1 taken by h2 -> h3 copies
      (is (= 0 (jw/-acc-len h)))
      (is (= 1 (jw/-acc-len h1)))
      (is (= [111111] (jw-elems h1)))
      (is (= [111111 222222] (jw-elems h2)))
      (is (= [111111 333333] (jw-elems h3)))
      (is (= (jw/-acc-data h1) (jw/-acc-data h2)))          ;; h2 shared h1's block (appended in place)
      (is (not (= (jw/-acc-data h2) (jw/-acc-data h3)))))) ;; h3 copied
  (testing "a persistent conj across the doubling boundary copies the first len slots only"
    (let [h (chain [1 2 3 4 5 6 7 8 9 10])
          h11 (jw/-acc-conj h 11)]
      (is (= 10 (jw/-acc-len h)))
      (is (= 11 (jw/-acc-len h11)))
      (is (= [1 2 3 4 5 6 7 8 9 10 11] (jw-elems h11)))
      (is (= [1 2 3 4 5 6 7 8 9 10] (jw-elems h))))))

(deftest slab-vec-builder-seal
  (testing "len == fill: the data block itself, re-tagged 'list', cap zeroed; a later conj copies"
    (let [h (chain [7000000 8000000])
          d (jw/-acc-data h)
          f (jw/-acc-seal h 0x6c697374)]                    ;; 'list'
      (is (= d f))                                          ;; no copy
      (is (= 0x6c697374 (frame-slot-int f -6)))
      (is (= 2 (frame-count f)))
      (is (= 7000000 (frame-slot-int f 0)))
      (is (= 8000000 (frame-slot-int f 1)))
      (is (= 0 (frame-slot-int f -1)))                   ;; cap zeroed: sealed
      (let [h3 (jw/-acc-conj h 9000000)]                    ;; after the seal
        (is (= 2 (frame-count f)))                      ;; the sealed FORM is untouched
        (is (= 3 (jw/-acc-len h3)))
        (is (not (= f (jw/-acc-data h3))))
        (is (= [7000000 8000000 9000000] (jw-elems h3))))))
  (testing "a shorter handle over shared data seals as an exact copy"
    (let [h (jw/-acc-empty)
          h1 (jw/-acc-conj h 5000000)
          h2 (jw/-acc-conj h1 6000000)
          f1 (jw/-acc-seal h1 0x76656320)]                  ;; h1 (len 1) over data with fill 2
      (is (not (= f1 (jw/-acc-data h1))))
      (is (= 0x76656320 (frame-slot-int f1 -6)))
      (is (= 1 (frame-count f1)))
      (is (= 5000000 (frame-slot-int f1 0)))
      (is (= [5000000 6000000] (jw-elems h2))))))
