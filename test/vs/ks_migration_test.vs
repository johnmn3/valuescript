(ns ks-migration-test
  "Regression pin for the keystream-on trap (fix-keystream work, 2026-10-24).

   The defect: ks_enable flipped the KS_ENABLED flag and nothing else, so
   every class-(d) byte written before the flip — plaintext — was re-read
   through the keystream afterwards. Pointers the slab already contained
   (allocator free-list links, vars-table chains, the int-box table) read
   back XORed, and the next core operation trapped on a wild pointer
   (banked repros: rt-unit-end after (js/kr.ks_enable 1024); vars/vr-set
   when boot's enc-policy! enabled at step 0.5 with VS_SLAB_ENCRYPT=1).

   The fix (ks.vs ks_migrate): the flip transforms the slab's existing
   data in place under the enabling key — a fresh enable encrypts,
   ks_disable decrypts back, a re-key decrypts under the old key first.
   These deftests pin the DATA semantics, not just the flag: values
   written before the enable must read back identical after it and
   again after the disable. slab_enc_test.vs (test-xfail/persistence-tiers)
   pins the flag surface itself.

   THE ENABLE IS ITS OWN TOP-LEVEL FORM (U5.1 S3, ruling D5-16, 2026-10-30 17:36 ET: \"in-RAM encryption stays a
   BOOT-TIME deployment option, off by default locally\"; \"a mid-form flip over live hoisted reads is not a semantics
   VS promises\"): the link's hoisted lowering picks a function's plaintext or keyed body once, at entry. Every
   assertion is kept; the data written before the flip is top-level (it was let-locals of the one deftest body), the
   key bytes and the enable are top-level forms ahead of the deftest, and the in-body ks_disable stays (a keyed body
   decides per read)."
  (:require [clojure.test :refer [deftest is testing]]))

(def m {:alpha [1 2 3] :beta "keystream-migration-pin"})
(def v (vec (range 40)))
(dotimes [i 32] (wasm-memory-write-u8 (+ 1024 i) 0 (+ 41 i)))
(def ks-on (js/kr.ks_enable 1024))

(deftest enable-over-live-data-round-trips
  (testing "values written before ks_enable read back identical after it, and again after ks_disable"
    (do
      (is (= 1 ks-on))
      (is (= 1 (js/kr.ks_enabled)))
      (is (= {:alpha [1 2 3] :beta "keystream-migration-pin"} m))
      (is (= 40 (count v)))
      (is (= 39 (last v)))
      (is (= 1 (js/kr.ks_disable)))
      (is (= 0 (js/kr.ks_enabled)))
      (is (= {:alpha [1 2 3] :beta "keystream-migration-pin"} m))
      (is (= 40 (count v)))
      (is (= 39 (last v))))))
