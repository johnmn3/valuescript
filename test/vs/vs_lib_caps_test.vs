;; vs-test-timeout: 300
;; vs-lib-caps-test — G4 (release/g4-caps): the VS leg's scaffold budget (toolchain/vs-lib.vs vs-baseline) is not the runtime's
;; whole link set. Environment, filesystem and random are declared by the library that needs them, never baseline; the drift
;; ceiling (vs-runtime-link) stays the full set a compiled module proves to, so a library that declares them still builds.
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

(deftest baseline-is-not-the-runtime-link-set
  (let [base (def-set "vs-baseline") link (def-set "vs-runtime-link")]
    (testing "environment, filesystem and random are not baseline"
      (is (not (contains? base "wasi:cli/environment")))
      (is (not (contains? base "wasi:filesystem/preopens")))
      (is (not (contains? base "wasi:filesystem/types")))
      (is (not (contains? base "wasi:random/random"))))
    (testing "the baseline is what remains of the link set, nothing outside it"
      (is (= 8 (count base)))
      (is (= #{"wasi:cli/environment" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:random/random"}
             (into #{} (remove base link)))))
    (testing "the link set is the 12 names test/fixtures/build/mini proves its modules to"
      (is (= 12 (count link))))))

(deftest scaffold-writes-the-right-set-in-the-right-file
  (testing "bazel.vs.edn's :caps budget is the baseline; caps.inferred.edn (the drift ceiling) is the link set"
    (is (str/includes? src "(edn-set-lines vs-baseline"))
    (is (str/includes? src "(model/render-edn {label {:vs vs-runtime-link}})"))
    (is (not (str/includes? src "(model/render-edn {label {:vs vs-baseline}})")))))
