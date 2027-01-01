(ns array-functions-operand-test
  "aget, aset, alength and aclone take arrays; what they are given instead is refused, and a call always ends.

   A binary is a value and no array (docs/abi.md, Bytes; docs/binary-native.md: \"host byte arrays appear only by explicit
   conversion\"), so each of the four names the function to use. MEASURED before, 2026-12-26, on released main and on
   release A: aget of a binary answered nil at every index, which made eve's byte copy fail far from its cause; alength and
   aset threw without saying why; aclone of a binary, a string or a number never returned, and of a map or a list answered
   an array of nils. Clojure 1.12.0 refuses each non-array: IllegalArgumentException, NullPointerException for nil."
  (:require [clojure.test :refer [deftest is testing]]))

(def b (binary (byte-array [1 -56])))

(deftest a-binary-is-refused-by-name
  (is (thrown-with-msg? IllegalArgumentException #"aget: not an array: a binary \(nth .*binary-ubyte" (aget b 0)))
  (is (thrown-with-msg? IllegalArgumentException #"aget: not an array: a binary" (aget b 7)))
  (is (thrown-with-msg? IllegalArgumentException #"alength: not an array: a binary \(count " (alength b)))
  (is (thrown-with-msg? IllegalArgumentException #"aset: not an array: a binary \(.*binary makes a new one" (aset b 0 1)))
  (is (thrown-with-msg? IllegalArgumentException #"alength: not an array: a binary" (areduce b i r 0 (+ r (aget b i)))))
  (testing "the functions the messages name read it"
    (is (= [-56 200 2] [(nth b 1) (binary-ubyte b 1) (count b)]))
    (is (= [1 -56 7] (mapv (fn [i] (nth (binary b 7) i)) (range 3))))))

(deftest arrays-and-vectors-as-before
  (let [a (byte-array [1 -56])]
    (is (= [1 -56 2] [(aget a 0) (aget a 1) (alength a)]))
    (is (= 9 (do (aset a 0 (byte 9)) (aget a 0)))))
  (is (= [2 [1 2]] [(alength [1 2]) (vec (aclone [1 2]))]))
  (is (= [[2 3] [:a 1] []] [(vec (aclone (subvec [1 2 3 4] 1 3))) (vec (aclone (first {:a 1}))) (vec (aclone []))]))
  (doseq [a [(int-array [1 2]) (byte-array [1 -1]) (object-array [:a nil]) (long-array 0) (boolean-array [true])
             (into-array String ["x"]) (make-array Long/TYPE 2 2)]]
    (let [c (aclone a)]
      (is (= [(class a) (mapv str (seq a))] [(class c) (mapv str (seq c))]))
      (is (not (identical? a c))))))

(deftest aclone-of-anything-else-ends
  (is (thrown-with-msg? IllegalArgumentException #"aclone: not an array: a binary" (aclone b)))
  (is (thrown-with-msg? IllegalArgumentException #"aclone: not an array" (aclone "ab")))
  (is (thrown-with-msg? IllegalArgumentException #"aclone: not an array" (aclone 7)))
  (is (thrown-with-msg? IllegalArgumentException #"aclone: not an array" (aclone {:a 1})))
  (is (thrown-with-msg? IllegalArgumentException #"aclone: not an array" (aclone '(1 2))))
  (is (thrown? NullPointerException (aclone nil))))
