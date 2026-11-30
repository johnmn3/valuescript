;; vs-test-timeout: 180
(ns lpy-narrow-test
  "W4-B narrowed python.wasm: environ/args (and the other ungranted extras)
   are satisfied in-module. The official 5-name grant is not widened.
   Additive; does not weaken lpy_grant_test or the Layer-1 tagger.
   New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.toolchain.lpy-grant :as g]
            [vs.toolchain.build-proof :as proof]))

(def fixture-path "test-fixtures/lpy-narrow/python-imports.narrowed.wasm")
(def ceiling-path "docs/bazel-lanes/w4-basilisp/evidence/python.wasm-narrowed-ceiling.edn")
(def grant-path "docs/bazel-lanes/w4-basilisp/spawn-grant.edn")
(def det-path "docs/bazel-lanes/w4-basilisp/evidence/grant/narrow/tool-determinism.txt")
(def digests-path "docs/bazel-lanes/w4-basilisp/evidence/grant/narrow/digests.txt")
(def skel-sha "6a48d6c7a159f25787877583ac486cfe865a88217d363ebbc4a191aadbc27405")
(def narrowed-fixture-sha "2ad616d3f98d38b134157695d7f5c7b2111c2d9423ce8f526d34b7f3f0f41362")
(def narrowed-python-sha "aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf")
(def bazel-unit "0b9603ff826219f40852ec4e55ab5fac6ba4a0bbecc10f9b8a394e0076b92da6")
(def forbidden-import-names
  #{"args_get" "args_sizes_get" "environ_get" "environ_sizes_get"
    "random_get" "proc_exit" "sched_yield"
    "sock_accept" "sock_recv" "sock_send" "sock_shutdown"
    "fd_read" "fd_write" "poll_oneoff"})

(defn- import-names
  [b]
  (mapv (fn [r] (:name r)) (:imports (proof/prove-module b))))

(deftest narrowed-import-section-is-subseteq-grant
  (testing "the checked-in narrowed import-trace fixture has no environ_*/args_* (or other extras) and its ceiling ⊆ the 5-name budget"
    (let [b (slurp-bytes fixture-path)
          p (proof/prove-module! b)
          names (import-names b)
          cmap (read-string (slurp ceiling-path))]
      (is (= 28 (count names)))
      (is (= [] (:unknown p)))
      (is (empty? (filter (fn [n] (contains? forbidden-import-names n)) names)))
      (is (nil? (some (fn [n] (or (str/starts-with? n "environ_") (str/starts-with? n "args_"))) names)))
      (is (true? (g/subset? (:proven p) g/lpy-budget)))
      (is (= 4 (count (:proven p))))
      (is (not (contains? (:proven p) "wasi:cli/environment")))
      (is (not (contains? (:proven p) "wasi:io/streams")))
      (is (= (:proven cmap) (:proven p)))
      (is (= (:imports cmap)
             (mapv (fn [r] (str (:module r) "/" (:name r))) (:imports p))))
      (is (true? (g/map-equals-imports? cmap b))))))

(deftest narrowed-blob-is-deterministic
  (testing "two tool runs on the rehearsal blob, and two on the skel fixture, produced equal sha256 (checked-in evidence)"
    (let [t (slurp det-path)]
      (is (not= -1 (.indexOf t (str "A " narrowed-python-sha))))
      (is (not= -1 (.indexOf t (str "B " narrowed-python-sha))))
      (is (not= -1 (.indexOf t (str "skel-A " narrowed-fixture-sha))))
      (is (not= -1 (.indexOf t (str "skel-B " narrowed-fixture-sha)))))))

(deftest unit-compiled-under-the-five-name-grant
  (testing "//:mini_paths under the official 5-name grant on the narrowed runtime equals the rehearsal Bazel unit/pyc pair; grant still excludes cli/environment"
    (let [t (slurp digests-path)
          filed (read-string (slurp grant-path))]
      (is (not= -1 (.indexOf t (str "UNIT " bazel-unit))))
      (is (not= -1 (.indexOf t "116a2be9f8e08bf55af032918eacd3b7831ba1be730118eadee9ad8c14292589")))
      (is (not= -1 (.indexOf t "d39d56502c41f365bb1a958b0664817288f403c8c3fd9b2092c603da9a117993")))
      (is (= g/lpy-budget (:grant filed)))
      (is (not (contains? (:grant filed) "wasi:cli/environment")))
      (is (= bazel-unit (get-in filed [:narrowed-runtime :unit-digest])))
      (is (= narrowed-python-sha (get-in filed [:narrowed-runtime :sha256]))))))
