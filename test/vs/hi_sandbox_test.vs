;; work: L15 host-interop · constraint: C23, gap G9
;; The sandbox contract, self-contained (vs/docs/abi.md §A program's files): a leading `/` is stripped, a path out of
;; the preopened directory throws java.io.FileNotFoundException, a missing file throws
;; {:vs-type "java.io.FileNotFoundException" :message "<path> (No such file or directory)"} (Clojure's own text).
;; Replaces HI-G9-01/02/03 and the slurp half of HI-G18-02 (fixture-gated: "0 passed, 0 failed").
(ns hi-sandbox-test
  "L15 C23: slurp's sandbox."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-c23-leading-slash-stripped
  (spit "hi_l15_m.txt" "SANDBOX")
  (is (= "SANDBOX" (slurp "/hi_l15_m.txt")))
  (is (= "SANDBOX" (slurp "hi_l15_m.txt")))
  (.delete (java.io.File. "hi_l15_m.txt")))

(deftest hi-c23-dotdot-out-refused
  (doseq [p ["../etc/hostname" "sub/../../etc/hostname"]]
    (is (= "java.io.FileNotFoundException" (:vs-type (try (slurp p) (catch :default e e)))) p)))

(deftest hi-c23-missing-file-throws-named
  (let [e (try (slurp "no-such-file-xyz") (catch :default e e))]
    (is (= "java.io.FileNotFoundException" (:vs-type e)))
    (is (= "no-such-file-xyz (No such file or directory)" (:message e)))))
