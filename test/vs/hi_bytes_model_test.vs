;; work: L15 host-interop · constraint: C11, gap G10
;; The byte model under its Clojure spelling replaces Node's Buffer: (.getBytes "hé" "UTF-8") is the byte array
;; [104 -61 -87], (String. bytes "UTF-8") round-trips, (byte-array n) is zero-filled of count n, a file's bytes
;; round-trip through spit/slurp byte for byte (vs/docs/abi.md §Bytes). Replaces HI-G10-01/02/03 (the `js/Buffer`
;; spelling C1 refuses; a fixture-gated body).
(ns hi-bytes-model-test
  "L15 C11: getBytes, the String byte constructor, byte-array, and file byte round trips."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-c11-getbytes-and-string-ctor
  (is (= [104 -61 -87] (vec (.getBytes "hé" "UTF-8"))))
  (is (= "hé" (String. (.getBytes "hé" "UTF-8") "UTF-8")))
  (is (= 4 (count (byte-array 4))))
  (is (= 0 (aget (byte-array 4) 0))))

(deftest hi-c11-byte-array-and-file-round-trip
  (let [s (apply str (map char (range 256)))]
    (spit "hi_l15_bin.dat" s)
    (is (= 256 (count (slurp "hi_l15_bin.dat"))))
    (is (= s (slurp "hi_l15_bin.dat")))
    (.delete (java.io.File. "hi_l15_bin.dat"))))
