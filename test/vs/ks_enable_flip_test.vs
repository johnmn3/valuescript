;; vs-test-timeout: 300
(ns ks-enable-flip-test
  (:require [clojure.test :refer [deftest is]]))

;; The encryption flip over a live slab (L14 C7; the ks-enable-crash lane,
;; 2026-10-29). Turning the keystream ON migrates every class-(d) span in
;; place; the vars registry index slots and row marks are atomic-accessed
;; words inside those spans, so before the ks_atomic fix the flip read
;; ciphertext as row numbers and this process trapped in vr-set at boot
;; (VS_SLAB_ENCRYPT=1) or on the first var access after a program-level
;; enable. This test performs the program-level flip over pre-existing
;; plaintext data: values written before the flip must read back identical
;; after it, new writes must work under it, and disabling must restore the
;; plaintext posture with the data still identical.
;;
;; THE ENABLE IS ITS OWN TOP-LEVEL FORM (U5.1 S3, ruling D5-16, 2026-10-30 17:36 ET: "in-RAM encryption stays a
;; BOOT-TIME deployment option, off by default locally"; "a mid-form flip over live hoisted reads is not a semantics VS
;; promises"). Under the link's hoisted lowering a function picks its plaintext or keyed body once, at entry, so the
;; flip may not run inside a body that keeps reading: every assertion is kept, the OFF-state checks run in a deftest
;; before the flip, the enable is a top-level `def`, and the deftest that reads through the keystream (and later
;; disables it — correct in a keyed body, whose reads decide per read) runs after it.

(def flip-data {:nums [11 22 33 44] :word "keystream" :nested {:deep [1 2 3]}})

(def flip-atom (atom {:count 7 :tag "pre-flip"}))

(def gak "0123456789abcdef0123456789abcdef")

(deftest ks-off-before-the-flip
  (is (= 0 (js/kr.ks_enabled)))
  (is (= {:count 7 :tag "pre-flip"} @flip-atom)))

(def flip-on (js/kr.ks_enable (js/kr.blob_off gak)))

(deftest ks-enable-over-live-data
  (is (= 1 flip-on))
  (is (= 1 (js/kr.ks_enabled)))
  ;; pre-existing plaintext data, read back through the keystream
  (is (= {:nums [11 22 33 44] :word "keystream" :nested {:deep [1 2 3]}} flip-data))
  (is (= {:count 7 :tag "pre-flip"} @flip-atom))
  ;; new writes under encryption
  (swap! flip-atom assoc :count 8 :tag "post-flip")
  (is (= {:count 8 :tag "post-flip"} @flip-atom))
  (def flip-late [9 8 7 6])
  (is (= [9 8 7 6] flip-late))
  ;; disable: migration back to plaintext, data unchanged
  (is (= 1 (js/kr.ks_disable)))
  (is (= 0 (js/kr.ks_enabled)))
  (is (= {:nums [11 22 33 44] :word "keystream" :nested {:deep [1 2 3]}} flip-data))
  (is (= {:count 8 :tag "post-flip"} @flip-atom)))
