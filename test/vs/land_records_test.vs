(ns land-records-test
  "vs build --land commits the records its own kernel ports and harvest wrote before its dev image
   (vs.toolchain.mintplan/land-records-commit, toolchain/vs-build.vs land-commit-records!). MEASURED before
   (2026-12-13 3:41 AM ET): a kernel port that re-encoded 3258 records made --land refuse its own dev image."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.mintplan :as mp]))

(deftest clean-records-commit-nothing
  (is (nil? (mp/land-records-commit "/t" "")))
  (is (nil? (mp/land-records-commit "/t" "\n"))))

(deftest a-kernel-re-encode-is-committed
  (let [porc " M records/vs.kernel.wasm.program-runtime/acc_append/record\n M records/vs.kernel.wasm.program-runtime/acc_get/record\n?? records/vs.core/new/record\n"
        p (mp/land-records-commit "/t" porc)]
    (testing "every row counted"
      (is (= 3 (:paths p))))
    (testing "add then commit, both limited to records/, through the hooks"
      (is (= ["git" "-C" "/t" "add" "-A" "--" "records"] (first (:argvs p))))
      (let [c (second (:argvs p))]
        (is (= ["git" "-C" "/t" "commit" "-q" "-m"] (vec (take 6 c))))
        (is (= ["--" "records"] (vec (drop 7 c))))
        (is (not (some (fn [a] (= a "--no-verify")) c)))))))

(deftest no-trailing-newline
  (is (= 1 (:paths (mp/land-records-commit "/t" " M records/a/b/record")))))
