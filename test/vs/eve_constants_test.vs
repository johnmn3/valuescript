(ns eve-constants-test
  "L14 C14 (G14) — a staged module is armed or deleted: vs.eve-constants (formerly eve/constants.js, VSv1
   1b37d45e:src/vs/eve/constants.js) is ARMED — it loads on the shipped CLI as native `.vs` values, and the two slab-header
   cells check-header-map reads from it as EXTERNAL rows (INTERN_REV_DIR_HDR_OFF 256, DTREG_HDR_OFF 260) are the values a
   program sees. bootstrap.wat was the other staged module and is deleted (.vs-retired-surfaces); census.wat was retired
   by L03."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.eve-constants :as ec]))

(deftest eve-constants-loads
  (is (= 16 (count ec/BLOCK_SIZES)) "the 16 size classes")
  (is (= [48 64 96 128 176 256 352 448 576 768 1024 1408 1792 2560 10240 1] ec/BLOCK_SIZES))
  (is (= 1346455365 ec/PAGE_MAGIC) "'PAGE', the region header's first word (alloc.vs PAGE_MAGIC)"))

(deftest header-cells-match-the-registry
  (is (= 256 ec/INTERN_REV_DIR_HDR_OFF))
  (is (= 260 ec/DTREG_HDR_OFF)))

(deftest root-page-cid-is-bytes
  (is (= 16 (count ec/ROOT_PAGE_CID)))
  (is (every? (fn [b] (<= 0 b 255)) ec/ROOT_PAGE_CID))
  (is (= "ff000000524f4f545041474500000001" ec/ROOT_PAGE_CID_HEX)))
