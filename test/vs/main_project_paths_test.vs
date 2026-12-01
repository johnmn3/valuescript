(ns main-project-paths-test
  "vs.main.compose/project-paths: `vs run` in a project finds the project's namespaces through its deps.edn :paths, as
   the REPL does (vs.repl.session/deps-paths). MEASURED before (3bfc095ecd): `vs run src/hello/main.vs` in a project
   with deps.edn {:paths [\"src\"]} exited 75, `Could not locate hello/core.vs … on the library roots`, unless
   VS_LIB_ROOTS=src. (Its own file: main_test.vs walls on integration before reaching its composition cases —
   `integer overflow` at its form 1239 on 3bfc095ecd.)"
  (:require [clojure.test :refer [deftest is testing]]
            [vs.main.compose :as c]))

(def proj "/test/vs/main/fixtures-proj")

(deftest project-paths
  (let [pctx (c/context "" proj {"VS_SOURCE_DIR" (str proj "/src/proj")})]
    (testing "deps.edn :paths, absolute, in order; an alias keyword names no directory"
      (is (= [(str proj "/src") (str proj "/extra")] (c/project-paths pctx))))
    (testing "the roots: the program's own directory, then the project's paths, then the tree's src"
      (is (= [(str proj "/src/proj") (str proj "/src") (str proj "/extra") "/src"] (vec (take 4 (c/lib-roots pctx))))))
    (testing "a namespace under a project path resolves"
      (is (= (str proj "/extra/proj/extra.vs") (c/lib-path pctx "proj.extra" "clj" (str proj "/src/proj/core.vs"))))))
  (testing "at the vs tree itself: its src is already a root"
    (is (= [] (c/project-paths (c/context "" "/" {})))))
  (testing "no deps.edn: no project paths"
    (is (= [] (c/project-paths (c/context "" "/test/vs/main/fixtures" {}))))))
