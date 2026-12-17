;; vs-test-timeout: 300
;; vs-lib-caps-test — G4 (release/g4-caps): the VS leg's scaffold budget is not the runtime's whole link set. Since U4 step
;; 10 it is the scaffold source's inferred row (toolchain/vs-lib.vs inferred-row), and the fixed vs-baseline is deleted; the
;; drift ceiling (vs-runtime-link) stays the full set a compiled module proves to, so a library that declares more builds.
;; vs-lib.vs is a WASI tool (System/exit at its end), so this reads its source text.
(ns vs-lib-caps-test
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]))

(defn- slurp-try [p] (try (slurp p) (catch Exception e (slurp (str "/" p)))))
(def src (slurp-try "toolchain/vs-lib.vs"))

(defn- def-set
  "the quoted names of (def ^:private <nm> #{…})"
  [nm]
  (let [i (str/index-of src (str "(def ^:private " nm))
        j (str/index-of src "}" i)]
    (set (map second (re-seq #"\"([a-z:/-]+)\"" (subs src i j))))))

(deftest the-budget-is-the-inferred-row
  (testing "vs-baseline is deleted (U4 step 10): no library is given a fixed set"
    (is (nil? (str/index-of src "(def ^:private vs-baseline"))))
  (testing "the link set is the 12 names test/fixtures/build/mini proves its modules to"
    (is (= 12 (count (def-set "vs-runtime-link"))))))

(deftest scaffold-writes-the-right-set-in-the-right-file
  (testing "bazel.vs.edn's :caps budget is the scaffold source's inferred row; caps.inferred.edn (the drift ceiling) is
            the link set"
    (is (str/includes? src "(edn-set-lines (inferred-row src)"))
    (is (str/includes? src "(model/render-edn {label {:vs vs-runtime-link}})"))))
