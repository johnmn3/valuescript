;; vs-test-timeout: 500
(ns rvs.action-test
  "rvs.action (the worker's action) driven by rvs.rule (defs.bzl's argument construction, emulated): the miniature's
   three VS-leg actions, their five outputs, the worker protocol step, sandboxDir, and the refusals. Outputs go
   under scratch-w3c/rvs-test/ in the working directory (the test's preopen). New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cljs.json :as json]
            [rvs.action :as act]
            [rvs.rule :as rule]
            [rvs.targets :as t]))

(def targets (rule/vs-targets "bazel/rules_vs/test/fixtures/miniature-targets.edn"))
(def by (into {} (map (fn [x] [(:label x) x]) targets)))
(def opts {:prefix "test-fixtures/build/mini" :tool "bazel/rules_vs/tools/worker.vs"
           :pin "bazel/rules_vs/test/fixtures/tree_sha.txt" :bin "scratch-w3c/rvs-test/bin"})
(def expected {"//src/mini:mini.app" "4df24fa7c05c115bfcbe2e4c43bee7045960d3eaed3804dc088b3adde813d970"
               "//src/mini:mini.core" "685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379"
               "//src/mini:mini.unused" "afce5592e8478535124ccb5354025f298a39754f2bd05295861d8f607022ec2b"})

(defn- run! [o label] (act/run-action (rule/args o (get by label))))

(deftest the-rule-args
  (let [a (rule/args opts (get by "//src/mini:mini.app"))]
    (is (= ["--label" "//src/mini:mini.app" "--ns" "mini.app" "--unit" "ns"
            "--src" "test-fixtures/build/mini/src/mini/app.vs" "--src-path" "src/mini/app.vs"
            "--dep-unit" "scratch-w3c/rvs-test/bin/src/mini/mini.core.vs.unit"
            "--dep-caps" "scratch-w3c/rvs-test/bin/src/mini/mini.core.vsjar/META-INF/vs/caps.edn"]
           (subvec a 0 14)))
    (is (= ["//src/mini:mini.core" "//src/mini:mini.unused" "//src/mini:mini.app"] (mapv :label targets)) "dependency order")))

(deftest the-miniature-actions
  (let [rs (mapv (fn [x] [(:label x) (act/run-action (rule/args opts x))]) targets)]
    (testing "keys are the converged three-way keys"
      (doseq [[l r] rs] (is (= 0 (:exit r))) (is (= (get expected l) (:key r)) l)))
    (testing "the five outputs exist and say what they should"
      (let [o (t/out-paths (:bin opts) "//src/mini:mini.app" "mini.app")
            am (read-string (slurp (:artifact-manifest o)))
            cm (read-string (slurp (:caps-manifest o)))
            art (read-string (slurp (:artifact o)))]
        (is (= (str (get expected "//src/mini:mini.app") "\n") (str (:key (read-string (slurp (:key o)))) "\n")))
        (is (= (:unit (get (into {} rs) "//src/mini:mini.app")) (str/trim (slurp (:unit o)))))
        (is (= [(get expected "//src/mini:mini.app")] (:identity am)))
        (is (= "e26387fb2e9cc450edfaaaa1446d4b8f68239c05" (get-in am [:legs :vs :sister :version])))
        (is (= [["src/mini/app.vs" "e422ddec39494b0b48e94c6ecc516e6e6f2d59a9e61c5be0f06a5605f798c91a"]] (:srcs art)) "logical paths, not --src copies")
        (is (= :layer1 (:caps/status cm)))
        (is (= {"//src/mini:mini.core" #{}} (:leaf-facts cm)) "the dep's caps enter as a leaf fact")
        (is (= #{} (:aggregate-world cm)))))))

(deftest leaf-facts-flow
  (testing "a dep with a capability makes the consumer's aggregate world carry it"
    (let [o (assoc opts :bin "scratch-w3c/rvs-test/leaf")
          core-caps (:caps-manifest (t/out-paths (:bin o) "//src/mini:mini.core" "mini.core"))]
      (run! o "//src/mini:mini.core")
      (spit core-caps (str/replace (slurp core-caps) ":aggregate-world #{}" ":aggregate-world #{\"wasi:cli/stdout\"}"))
      (let [r (run! o "//src/mini:mini.app")
            cm (read-string (slurp (:caps-manifest (t/out-paths (:bin o) "//src/mini:mini.app" "mini.app"))))]
        (is (= #{"wasi:cli/stdout"} (:caps r)))
        (is (= #{"wasi:cli/stdout"} (:aggregate-world cm)))
        (is (= (get expected "//src/mini:mini.app") (:key r)) "caps are outputs, never key inputs")))))

(deftest sandbox-dir
  (testing "a request's sandboxDir re-roots reads and writes; the key and manifests keep exec-root paths"
    (let [o (assoc opts :bin "bin" :prefix "test-fixtures/build/mini")
          sb "scratch-w3c/rvs-test/sandbox"]
      ;; the sandbox holds the inputs at their exec-root paths (Bazel would stage them there)
      (doseq [[from to] [["test-fixtures/build/mini/src/mini/core.cljc" "test-fixtures/build/mini/src/mini/core.cljc"]
                         ["bazel/rules_vs/tools/worker.vs" "bazel/rules_vs/tools/worker.vs"]
                         ["bazel/rules_vs/test/fixtures/tree_sha.txt" "bazel/rules_vs/test/fixtures/tree_sha.txt"]]]
        (act/write! (str sb "/" to) (slurp from)))
      (let [r (act/run-action sb (rule/args o (get by "//src/mini:mini.core")))]
        (is (= (get expected "//src/mini:mini.core") (:key r)))
        (is (str/includes? (slurp (str sb "/bin/src/mini/mini.core.vs.key.edn")) (get expected "//src/mini:mini.core")))))))

(deftest protocol-step
  (let [line (json/write-str (rule/request 7 opts (get by "//src/mini:mini.core")))
        r (act/handle-line "w req#1" line)]
    (testing "a WorkRequest is answered with its requestId and the key"
      (is (= 0 (:exitCode r))) (is (= 7 (:requestId r)))
      (is (str/starts-with? (:output r) "w req#1 //src/mini:mini.core key=685f3ee9")))
    (testing "singleplex (no requestId) answers 0"
      (is (= 0 (:requestId (act/handle-line "w" (json/write-str {:arguments (rule/args opts (get by "//src/mini:mini.core"))})))))))
  (testing "NEGATIVE: not JSON -> exitCode 1, requestId 0, the worker lives"
    (let [r (act/handle-line "w" "{not json")] (is (= 1 (:exitCode r))) (is (= 0 (:requestId r)))
      (is (str/includes? (:output r) "bad WorkRequest JSON"))))
  (testing "NEGATIVE: JSON that is not an object"
    (is (= 1 (:exitCode (act/handle-line "w" "[1,2]")))))
  (testing "NEGATIVE: a request missing flags is answered exitCode 1 with ITS id, naming the flags"
    (let [r (act/handle-line "w" (json/write-str {:arguments ["--label" "//x:y"] :requestId 9}))]
      (is (= 1 (:exitCode r))) (is (= 9 (:requestId r))) (is (str/includes? (:output r) "missing flags"))))
  (testing "a blank line is no request"
    (is (nil? (act/handle-line "w" "   ")))))

(deftest refusals
  (testing "NEGATIVE: an input that does not open names the symlink-escape cause (the J finding)"
    (let [a (assoc (vec (rule/args opts (get by "//src/mini:mini.core"))) 7 "no/such/core.cljc")
          e (try (act/run-action a) nil (catch Exception e e))]
      (is (some? e))
      (is (str/includes? (ex-message e) "symlinked input whose target leaves the guest's preopen"))))
  (testing "NEGATIVE: no --src"
    (is (thrown? Exception (act/run-action ["--label" "//a:b" "--ns" "a" "--tool-src" "t" "--out-artifact" "o"
                                             "--out-unit" "u" "--out-key" "k" "--out-artifact-manifest" "m" "--out-caps-manifest" "c"]))))
  (testing "NEGATIVE: a flag with no value"
    (is (thrown? Exception (act/parse-flags ["--label"]))))
  (testing "NEGATIVE: --src-path count must match --src"
    (let [a (rule/args opts (get by "//src/mini:mini.core"))]
      (is (thrown? Exception (act/run-action (into a ["--src-path" "extra.vs"]))))))
  (testing "NEGATIVE: a dep caps manifest that is not one fails the action"
    (let [o (assoc opts :bin "scratch-w3c/rvs-test/badleaf")
          cc (:caps-manifest (t/out-paths (:bin o) "//src/mini:mini.core" "mini.core"))]
      (run! o "//src/mini:mini.core")
      (spit cc "{:label \"//src/mini:mini.core\"}")
      (is (thrown? Exception (run! o "//src/mini:mini.app"))))))
