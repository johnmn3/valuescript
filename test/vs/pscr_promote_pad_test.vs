;; pscr_promote_pad_test.vs — K2 pin for STATUS-CLOJURE-RUNTIME entry 5 B (3): program_runtime.vs pscr_promote_core copies
;; a slot's body from +16 (tag, flags, PAD, shape, fields) over the struct block's +256.. that struct_alloc wrote, so the
;; two pad bytes (+258/+259) the seal digests (eve.vs _ser_struct: blk+256..264 raw) come from slot bytes +18/+19 that no
;; PSCR writer stores (pscr_doccommit writes +16, +17, +20..23 and the fields): whatever the scratch held. Zero on a
;; fresh run; after a frame of another stride ran over the same bytes, the previous frame's field bytes.
;;
;; THE LAYOUT (program_runtime.vs PSCR header comment and pscr_open at 100fe2d4a7c6): both frames below open at the same
;; TOP (close! restores it), cap 4096 each, so their slot arrays start at one address. Frame 1 has nf 8 (stride 128): slot
;; m's field 7 lies at +80..+87; frame 2 has nf 1 (stride 64): its slot 2m+1 lies over slot m's +64..+127, so its bytes
;; +18/+19 are slot m's +82/+83 — bytes 2 and 3 of field 7, [1 0] when field 7 held 65536 — while an even slot's +18/+19
;; are the run's never-written zeros. Equal content promoted from an odd and an even slot then seals to two digests.
;;
;; THE PIN: every value promoted from frame 2 is the tuple [7]; their child images (vs.core/rt-child-image: the 32-byte
;; seal a parent slot copies, eve.vs _slot_image tier 1 after sstruct_seal_pending) must all be one image.
;; vs-test-timeout: 300
(ns pscr-promote-pad-test
  (:require [clojure.test :refer [deftest is testing]]))

(def shape8 (vs.core/rt-shape-register "a:5|b:5|c:5|d:5|e:5|f:5|g:5|h:5"
                                       ["a" "b" "c" "d" "e" "f" "g" "h"] [5 5 5 5 5 5 5 5]))
(def shape1 (vs.core/rt-shape-register "a:5" ["a"] [5]))

;; the child's image as 8 words: rt-child-image computes it into a 64-byte block at +32..+63 (words 8..15)
(defn image-words [t]
  (let [s (vs.core/rt-child-image t)
        w (mapv (fn [i] (vs.core/rt-kstat-at s i)) (range 8 16))]
    (vs.core/rt-kstat-free s)
    w))

(deftest equal-content-tuples-image-equal
  (testing "frame 1: nf 8 (stride 128), every slot filled, field 7 = 65536 in every slot"
    (let [t8 (vs.ThreadUnsafePscr/open! 8 shape8 0 0 0)]
      (is (not= 0 t8) "the frame opens")
      (let [deopts (loop [i 0 deopts 0]
                     (if (< i 4096)
                       (do (dotimes [f 7] (vs.ThreadUnsafePscr/stage! t8 f 0))
                           (vs.ThreadUnsafePscr/stage! t8 7 65536)
                           (recur (inc i) (if (= 0 (vs.ThreadUnsafePscr/add! t8 (str "p" i))) deopts (inc deopts))))
                       deopts))
            m8 (vs.ThreadUnsafePscr/finish! t8 2)]
        (is (= 0 deopts) "every key stored")
        (is (= 4096 (count m8)) "the table filled to its cap, no growth")
        (is (= [0 0 0 0 0 0 0 65536] (get m8 "p7"))))))
  (testing "frame 2: nf 1 (stride 64) over the same scratch bytes — equal content, one image"
    (let [t1 (vs.ThreadUnsafePscr/open! 1 shape1 0 0 0)]
      (is (not= 0 t1) "the frame opens")
      (let [deopts (loop [i 0 deopts 0]
                     (if (< i 64)
                       (do (vs.ThreadUnsafePscr/stage! t1 0 7)
                           (recur (inc i) (if (= 0 (vs.ThreadUnsafePscr/add! t1 (str "q" i))) deopts (inc deopts))))
                       deopts))
            m1 (vs.ThreadUnsafePscr/finish! t1 2)
            imgs (mapv image-words (vals m1))]
        (is (= 0 deopts) "every key stored")
        (is (= 64 (count m1)))
        (is (every? (fn [v] (= [7] v)) (vals m1)) "every value is the tuple [7]")
        (is (= 1 (count (distinct imgs)))
            (str "equal content seals equal — the digest reads no never-written byte; distinct images: "
                 (count (distinct imgs))))))))

;; THE nth PIN (2026-11-09, STATUS-CLOJURE-RUNTIME entry 20): a promoted value is a uniform long tuple, and the fused
;; site's consumers read it as the vector it stands for — vanilla_1brc's merge and format call (nth s i). Measured red on
;; pair 296c9af4: prog--nth--2 had no tuple arm, "nth: can't apply to object", while (nth t i nil), count, = and pr-str
;; all read the same value.
(deftest promoted-values-read-by-nth
  (let [sh (vs.core/prog-h-tuple-shape 4 5)
        t (vs.ThreadUnsafePscr/open! 4 sh 0 16908544 0)]
    (is (not= 0 t) "the frame opens")
    (dotimes [i 3]
      (vs.ThreadUnsafePscr/stage! t 0 (- 5 i)) (vs.ThreadUnsafePscr/stage! t 1 (- 5 i))
      (vs.ThreadUnsafePscr/stage! t 2 (- 5 i)) (vs.ThreadUnsafePscr/stage! t 3 1)
      (vs.ThreadUnsafePscr/add! t "oslo"))
    (let [m (vs.ThreadUnsafePscr/finish! t 2)
          v (get m "oslo")]
      (is (= [3 12 5 3] v) "min, checked +, max, count over 5 4 3")
      (is (= 3 (nth v 0)))
      (is (= 12 (nth v 1)))
      (is (= 3 (nth v 3)))
      (is (= 3 (nth v 3 :none)) "the three-arg arm agrees")
      (is (= :none (nth v 4 :none)))
      (is (thrown? Exception (nth v 4)) "past the end throws, as a vector's nth")
      (is (thrown? Exception (nth v -1)))
      (is (= [3 12 5 3] (let [[a b c d] v] [a b c d])) "destructured"))))
