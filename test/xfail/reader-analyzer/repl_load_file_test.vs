;; gaps: RAM-05 · constraints: C18
(ns ^:vs/repl repl-load-file-test
  "RAM-05, C18 — in a `^:vs/repl` program, `(load-file \"rel/path.clj\")`
   resolves the path against the program's source directory, and the loaded namespace's functions are callable through
   `eval`.

   VSv1 contract: `loader.js:470-520@1b37d45e` (`basePaths ['.']`, `readFile`) and the gap's \"load-file\"; VSv2's REPL design
   (core.vs: `load-file` needs the REPL; src/repl/session.vs `r-load-file`). `vs test` runs the program from the working
   directory, not from its own; the launcher preopens the source directory FIRST for a REPL-mode program, and the runtime
   opens a relative path against every preopen in order (vs-wasm-leg repl_source_args).

   The fixture `ra/fixture/util.clj` lies beside this file. The plain-program `load-file` (no REPL) is the REPL design's
   refusal (UnsupportedOperationException), not a gap."
  (:require [clojure.test :refer [deftest is]]))

(deftest load-file-resolves-against-the-program-directory
  (load-file "ra/fixture/util.clj")
  (is (= "hi" (eval '(ra.fixture.util/hello)))))
