;; vs-test-timeout: 180
(ns w3-fixture-fresh-test
  "Wave-3 fixture: BUILD/MODULE files for test-fixtures/build/mini are generated
   by vs.toolchain.build-starlark (W3-B), not hand-written. Regenerating yields
   the same bytes. New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.build-starlark :as sl]))

(def mini-root "test-fixtures/build/mini")
(def starlark-mini-root "test-fixtures/build/starlark-mini")

(def expected-mini-files
  ["bazel/gen/deps.MODULE.bazel"
   "bazel/gen/gen.manifest"
   "bazel/gen/src/mini/BUILD.bazel"])

(deftest generated-files-are-current
  (testing "regenerating test-fixtures/build/mini yields the same bytes (fresh, two trees equal)"
    (let [t1 (sl/project-tree mini-root)
          t2 (sl/project-tree mini-root)
          paths (mapv first t1)]
      (is (= expected-mini-files paths))
      (is (= t1 t2))
      (is (empty? (sl/stale-paths mini-root)))
      (is (sl/fresh? mini-root))
      (is (every? (fn [p] (some? (wasi/path-read (str mini-root "/" p)))) expected-mini-files))))
  (testing "the other generator-covered fixture (starlark-mini) is also fresh"
    (is (empty? (sl/stale-paths starlark-mini-root)))
    (is (sl/fresh? starlark-mini-root)))
  (testing "W3-B's generated tree is BUILD/MODULE/manifest only — no action-key table to compare"
    (let [paths (set (map first (sl/project-tree mini-root)))]
      (is (contains? paths "bazel/gen/src/mini/BUILD.bazel"))
      (is (contains? paths "bazel/gen/deps.MODULE.bazel"))
      (is (contains? paths "bazel/gen/gen.manifest"))
      (is (not (some (fn [p] (or (clojure.string/includes? p "keys.edn")
                                 (clojure.string/includes? p "key-table")
                                 (clojure.string/includes? p "action-key")))
                     paths))))))
