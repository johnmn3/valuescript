;; vs-test-timeout: 120
(ns vs.lang-ns-float-box-unbox-test
  (:require [clojure.test :refer [deftest is]]
            [vs.toolchain.wasm :as w]))

;; vs.toolchain.wasm was a language namespace (the marker, before unit N): its arithmetic yielded FLOAT64 boxes (`(+ p 1)`), which its own
;; readers pass back to `uleb` as positions. A required namespace's defn compiled into the host-call frame read a number
;; argument through r.u = runtime_unbox_i32, the low payload word: position 2.0 read as 0. The landing of 620b5f09a51
;; failed its speed gate on exactly this — read-sections read position 0 for every section after the first and the
;; source-map tool ran out of slab. r.u now reads a FLOAT64 box's f64 payload (program_runtime.vs f738). The shipped pair
;; answers 7 for each; the defect read position 0 for a float position and answered 97, the first byte. The same defn in the calling namespace does not
;; reach the host-call frame and never showed it, so the callee is the required namespace's own.

(def s (str "ab" (char 7) "z"))

(deftest uleb-int-position (is (= 7 (w/uleb s 2))))
(deftest uleb-float-position (is (= 7 (w/uleb s 2.0))))
(deftest uleb-computed-float-position (is (= 7 (w/uleb s (+ 1.0 1.0)))))
