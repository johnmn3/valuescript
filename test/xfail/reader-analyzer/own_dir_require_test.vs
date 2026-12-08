;; gaps: RAM-05 · constraints: C14 C17
(ns own-dir-require-test
  "RAM-05, C14 + C17 — a program's own directory is a source root.

   VSv1 contract: `loader.js:470-473@1b37d45e` — `basePaths = opts.basePaths || ['.']`, `resolveNsPath` maps
   `my.app` to `my/app` over `basePaths`, and `require` composes transitive dependencies each after the libraries it
   requires (`loader.js:640-700`, `test/require_system_test.js` 'Local File Resolution', 'transitive deps').

   The fixtures `ra/fixture/util.clj` and `ra/fixture/deep.cljc` lie beside this file, under `ra/`: no
   VS_CLJS_ROOTS / VS_CLJ_ROOTS is set, so the only way `ra.fixture.util` composes is the program's own directory
   (the launcher's lib_roots, scripts/vs-wasm-leg). `deep.cljc` requires `util.clj`: the transitive hop."
  (:require [clojure.test :refer [deftest is]]
            [ra.fixture.util :as u]
            [ra.fixture.deep :as d]))

(deftest own-directory-namespace-composes
  (is (= "hi" (u/hello))))

(deftest transitive-own-directory-requires-compose
  (is (= "hihi" (d/twice))))
