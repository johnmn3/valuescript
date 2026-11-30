(ns build-starlark-fresh-test
  "W3-B Wave 3 gate, item 4 — THE FRESHNESS GATE (IMPL-PLAN §4.3): on a scratch copy of the shared miniature
   (test-fixtures/build/mini, §4.2), the checked-in generated tree goes STALE when a GENERATED file is
   hand-edited (a BUILD.bazel line, a keys.edn key), deleted, or joined by a hand-added file under bazel/gen/,
   the stale set names exactly that file, and regeneration (sync-tree!, what build-starlark writes) makes it
   fresh again. vs.toolchain.build-starlark/stale-paths is the Starlark half check-build-gen-fresh prints."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.toolchain.build-starlark :as sl]
            [vs.toolchain.session :as session]))

(def mini "test-fixtures/build/mini")
(def root (str (or (System/getenv "TMPDIR") "/tmp") "/w3b-fresh-test-" (System/currentTimeMillis)))
(def build-path "bazel/gen/src/mini/BUILD.bazel")

(defn put! [rel text]
  (let [full (str root "/" rel)]
    (session/mkdirs! (subs full 0 (str/last-index-of full "/")))
    (spit full text)))

(defn text [rel] (slurp (str root "/" rel)))
(defn regen! [] (sl/sync-tree! root (sl/project-tree root)))
(defn stale [] (sl/stale-paths root))

(deftest freshness-gate-on-the-miniature
  (let [srcs (vec (sort (map #(str "src/mini/" %) (session/list-dir (str mini "/src/mini")))))]
    (doseq [p srcs] (put! p (slurp (str mini "/" p))))
    (regen!)
    (testing "a fresh generation of the scratch copy is the checked-in miniature tree, byte for byte, and fresh"
      (is (= ["src/mini/app.vs" "src/mini/core.cljc" "src/mini/unused.vs"] srcs))
      (is (= (sl/files-on-disk mini) (sl/files-on-disk root)))
      (doseq [p (sl/files-on-disk mini)] (is (= (slurp (str mini "/" p)) (text p)) p))
      (is (= [] (stale))))
    (testing "a hand-edited line in a generated BUILD.bazel: stale, naming exactly that file; regeneration: fresh"
      (put! build-path (str/replace-first (text build-path) "    unit = \"ns\",\n" "    unit = \"lib\",\n"))
      (is (= [build-path] (stale)))
      (regen!)
      (is (= [] (stale))))
    (testing "a hand-edited key in keys.edn: stale, naming exactly keys.edn; regeneration: fresh"
      (let [t (text sl/key-table-path) i (+ 1 (str/index-of t "\"4df24fa7"))]
        (put! sl/key-table-path (str (subs t 0 i) "0" (subs t (inc i))))
        (is (not= t (text sl/key-table-path)))
        (is (= [sl/key-table-path] (stale)))
        (regen!)
        (is (= [] (stale)))))
    (testing "a hand-edited gen.manifest and deps.MODULE.bazel: each named"
      (put! sl/manifest-path (str (text sl/manifest-path) "# hand\n"))
      (put! sl/module-path (str (text sl/module-path) "# hand\n"))
      (is (= [sl/module-path sl/manifest-path] (stale)))
      (regen!)
      (is (= [] (stale))))
    (testing "a deleted generated file: stale, naming it; regeneration restores it"
      (wasi/path-unlink-file (str root "/" build-path))
      (is (not (session/exists? (str root "/" build-path))))
      (is (= [build-path] (stale)))
      (regen!)
      (is (= [] (stale)))
      (is (session/exists? (str root "/" build-path))))
    (testing "an extra hand-added file under bazel/gen/: stale, naming it; regeneration removes it"
      (put! "bazel/gen/src/mini/extra.bzl" "# hand-added\n")
      (put! "bazel/gen/src/other/BUILD.bazel" "# hand-added package\n")
      (is (= ["bazel/gen/src/mini/extra.bzl" "bazel/gen/src/other/BUILD.bazel"] (stale)))
      (regen!)
      (is (= [] (stale)))
      (is (not (session/exists? (str root "/bazel/gen/src/mini/extra.bzl")))))
    (testing "a source edit (not a generated file) makes the key table and the manifest listing it stale until regeneration"
      (put! "src/mini/unused.vs" (str (text "src/mini/unused.vs") "\n;; edited\n"))
      (is (= [sl/manifest-path sl/key-table-path] (stale)))
      (regen!)
      (is (= [] (stale))))
    (session/rm-tree! root)))
