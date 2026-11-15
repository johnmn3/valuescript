;; work: L15 host-interop · constraint: C10, gap G8
;; The filesystem breadth ships under its Clojure spelling, java.io.File over the wasi/path-* arms: mkdir, isDirectory,
;; exists, isFile, length, list, renameTo, delete take effect in the preopened directory and are observable through each
;; other and through slurp/spit. Replaces HI-G8-01/02/03, which asserted the 13 VSv1 names `list-dir`, `create-dir` ...
;; resolve and "never touch the shipped arms" (recheck G8).
(ns hi-java-io-file-test
  "L15 C10: java.io.File's directory and file operations."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-c10-file-directory-ops
  (is (true? (.mkdir (java.io.File. "hi_l15_d"))))
  (is (true? (.isDirectory (java.io.File. "hi_l15_d"))))
  (is (false? (.exists (java.io.File. "hi_l15_nope"))))
  (is (true? (.delete (java.io.File. "hi_l15_d"))))
  (is (false? (.exists (java.io.File. "hi_l15_d")))))

(deftest hi-c10-file-listing-and-stat
  (spit "hi_l15_a.txt" "x")
  (is (some #{"hi_l15_a.txt"} (vec (.list (java.io.File. ".")))))
  (is (= 1 (.length (java.io.File. "hi_l15_a.txt"))))
  (is (true? (.isFile (java.io.File. "hi_l15_a.txt"))))
  (.delete (java.io.File. "hi_l15_a.txt")))

(deftest hi-c10-file-rename-delete
  (spit "hi_l15_a2.txt" "x")
  (is (true? (.renameTo (java.io.File. "hi_l15_a2.txt") (java.io.File. "hi_l15_b2.txt"))))
  (is (= "x" (slurp "hi_l15_b2.txt")))
  (is (true? (.delete (java.io.File. "hi_l15_b2.txt"))))
  (is (= "java.io.FileNotFoundException" (:vs-type (try (slurp "hi_l15_b2.txt") (catch :default e e))))))
