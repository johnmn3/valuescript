(ns bazel-parse-check-test
  "W3-B suite for vs.toolchain.bazel-parse-check: the throwaway parse workspace the venue job
   (J-W3B-1) queries — its stand-in @rules_vs is schema only (no actions), the root package
   exports the sources the tree labels, each include() case is laid out byte-stably, and the
   printed commands are exactly the parse-only queries."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.toolchain.bazel-parse-check :as pc]))

(def tree
  [["bazel/gen/deps.MODULE.bazel" "# generated from bazel.vs.edn d — do not edit\n"]
   ["bazel/gen/gen.manifest" "# generated from bazel.vs.edn d — do not edit\nx bazel/gen/deps.MODULE.bazel\n"]
   ["bazel/gen/src/app/BUILD.bazel"
    (str "# generated from bazel.vs.edn d — do not edit\n"
         "load(\"@rules_vs//vs:defs.bzl\", \"vs_library\")\n\n"
         "vs_library(\n    name = \"app.main\",\n    srcs = [\"//:src/app/main.vs\"],\n    deps = [\"//bazel/gen/src/mini:mini.core\"],\n)\n")]
   ["bazel/gen/src/mini/BUILD.bazel"
    (str "# generated from bazel.vs.edn d — do not edit\n"
         "load(\"@rules_vs//vs:defs.bzl\", \"vs_library\")\n\n"
         "vs_library(\n    name = \"mini.core\",\n    srcs = [\"//:src/mini/core.cljc\"],\n    deps = [\":mini.vs-only\"],\n)\n\n"
         "vs_library(\n    name = \"mini.vs-only\",\n    srcs = [\"//:src/mini/vs_only.vs\"],\n    deps = [],\n)\n")]])

(def srcs [["src/mini/core.cljc" "(ns mini.core)"] ["src/app/main.vs" "(ns app.main)"] ["src/mini/vs_only.vs" "(ns mini.vs-only)"]])

(deftest stand-in-rules-vs-is-schema-only
  (let [m (into {} pc/stub-files)]
    (testing "the files a bazel_dep + local_path_override module needs"
      (is (= ["BUILD.bazel" "MODULE.bazel" "vs/BUILD.bazel" "vs/defs.bzl" "vs/extensions.bzl"] (vec (sort (keys m))))))
    (testing "no actions, no outputs: a parse harness, not rules_vs"
      (doseq [[p t] pc/stub-files]
        (is (not (str/includes? t "ctx.actions")) p)
        (is (not (str/includes? t "outputs")) p)))
    (testing "vs_library accepts every attribute the generator emits"
      (doseq [a ["\"ns\"" "\"srcs\"" "\"deps\"" "\"sisters\"" "\"unit\"" "\"caps\""]]
        (is (str/includes? (get m "vs/defs.bzl") a) a)))
    (testing "the extensions and tag classes deps.MODULE.bazel names"
      (doseq [a ["deps = module_extension" "pip = module_extension" "go = module_extension"
                 "\"maven\"" "\"requirements\"" "\"modules\""]]
        (is (str/includes? (get m "vs/extensions.bzl") a) a)))))

(deftest source-labels
  (is (= ["src/app/main.vs" "src/mini/core.cljc" "src/mini/vs_only.vs"] (pc/src-paths tree)))
  (is (= [] (pc/src-paths [["bazel/gen/x/BUILD.bazel" "deps = [\"//bazel/gen/y:z\"]\n"]]))))

(deftest expected-target-count
  (is (= 3 (pc/vs-library-count tree)))
  (is (= 0 (pc/vs-library-count [["bazel/gen/deps.MODULE.bazel" "\nvs_library(\n"]]))))

(deftest include-cases
  (is (= [["A" "//bazel/gen:deps.MODULE.bazel"] ["B" "//:bazel/gen/deps.MODULE.bazel"]] pc/include-cases))
  (doseq [[c label] pc/include-cases]
    (let [m (pc/module-text label)]
      (is (str/includes? m (str "include(\"" label "\")")) c)
      (is (str/includes? m "local_path_override(module_name = \"rules_vs\", path = \"../rules_vs\")") c)
      (is (str/includes? m "bazel_dep(name = \"rules_vs\", version = \"0.0.0-parse-stub\")") c))))

(deftest case-layout
  (let [files (pc/case-files "A" "//bazel/gen:deps.MODULE.bazel" tree srcs "{:lock 1}")
        paths (map first files)]
    (testing "workspace root, generated tree, named sources, lock, stand-in — and nothing else"
      (is (= (vec (sort (concat ["A/ws/MODULE.bazel" "A/ws/BUILD.bazel" "A/ws/bazel.lock.edn"]
                                (map #(str "A/ws/" (first %)) tree)
                                (map #(str "A/ws/" (first %)) srcs)
                                (map #(str "A/rules_vs/" (first %)) pc/stub-files))))
             (vec paths))))
    (testing "the root package exports src/** and the lock"
      (is (= "# W3-B parse check: the root package exports the sources the generated tree labels //:src/….\nexports_files(glob([\"src/**\"]) + [\"bazel.lock.edn\"])\n"
             (get (into {} files) "A/ws/BUILD.bazel"))))
    (testing "the generated tree is copied byte for byte"
      (doseq [[p t] tree] (is (= t (get (into {} files) (str "A/ws/" p))) p)))
    (testing "no lock -> no lock file"
      (is (not (some #{"A/ws/bazel.lock.edn"} (map first (pc/case-files "A" "x" tree srcs nil))))))
    (testing "byte-stable: same inputs, same layout; source order doesn't matter"
      (is (= files (pc/case-files "A" "//bazel/gen:deps.MODULE.bazel" tree (reverse srcs) "{:lock 1}"))))))

(deftest venue-commands
  (is (= ["cd w3b-parse/B/ws && bazel query '//bazel/gen/...' --output=label > ../query.txt; echo \"case B query rc=$? targets=$(wc -l < ../query.txt)\""
          "cd w3b-parse/B/ws && bazel query 'deps(//bazel/gen/...)' --output=label > ../deps.txt; echo \"case B deps rc=$? labels=$(wc -l < ../deps.txt)\""
          "cd w3b-parse/B/ws && bazel shutdown"]
         (pc/commands "w3b-parse" "B")))
  (testing "parse-only: query and shutdown, never build/test/run"
    (doseq [c (pc/commands "o" "A")]
      (is (not (or (str/includes? c "bazel build") (str/includes? c "bazel test") (str/includes? c "bazel run"))) c))))
