;; gaps: RAM-05 · constraints: C16
(ns ^:vs/repl repl-find-source-cljs-test
  "RAM-05, C16, the REPL leg — a required namespace is found under any
   of the four extensions `.vs`, `.clj`, `.cljc`, `.cljs`, in that order.

   VSv1 contract: `loader.js:491-495@1b37d45e` (`['.vs', '.clj', '.cljc', '.cljs']`), `test/require_system_test.js`
   ('resolves .clj from basePaths', '.cljc fallback', '.vs first'). `find-source` (vs/src/vs/repl/session.vs) tried only
   `.vs`, `.cljc`, `.clj`: the same namespace as a `.cljs` file was not found (the first-round test
   vs/repl/test/reader_analyzer_own_dir_test.vs step 2, `repl-cljs-extension-missing`).

   The fixture `ra/fixture-cljs/my/prog/util.cljs` lies beside this file. The roots are RELATIVE paths: the launcher preopens
   this file's directory first for a REPL-mode program (vs-wasm-leg repl_source_args), and the runtime opens a relative path
   against every preopen in order, so they resolve wherever the test runs from."
  (:require [clojure.test :refer [deftest is]]
            [vs.repl.session :as rs]))

(deftest repl-cljs-extension-found
  (rs/install! ["ra/fixture-cljs"])
  (reset! rs/loaded #{})
  (is (some? (rs/find-source 'my.prog.util)) "find-source resolves the .cljs file"))

(deftest repl-extension-order-clj-before-cljs
  (rs/install! ["ra/fixture-multi"])
  (is (= "ra/fixture-multi/my/prog/util.clj" (first (rs/find-source 'my.prog.util)))
      "one root holding the namespace as .clj and as .cljs: .clj is tried first (VSv1 loader.js:491-495)"))
