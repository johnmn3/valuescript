;; gaps: RAM-06 RAM-07 · constraints: C20
(ns ^:vs/repl js-module-require-refused-test
  "RAM-06, C20 — a `:require` spec that names a JavaScript module (a
   string head, `^:js`, or `:npm/version`) is refused, naming the module and the ruling:
   `UnsupportedOperationException \"No JavaScript host on this runtime: <module>\"`.

   Source of the promise: the RAM-07 ruling (vs/docs/architecture.md \"What is not here\": \"There is no JavaScript runtime
   and no JavaScript compiler\") under which the audit placed the npm / URL half of RAM-06, and the
   first-round contract \"a missing dep is named, never a silent miss\" (vs/repl/session.vs `unfetched`). The refusal shape
   is the existing `#js` one (program-runtime.wat: \"#js is not supported (no JavaScript host on this runtime)\").

   The REPL leg. The compile-time leg is a CLI case in vs/test/reader-analyzer/run (a .vs file cannot assert its own
   compile refusal)."
  (:require [clojure.test :refer [deftest is]]))

(deftest js-module-require-is-refused-by-name
  ;; a string head
  (is (thrown-with-msg? UnsupportedOperationException #"No JavaScript host.*my-npm-pkg"
        (eval '(require '["my-npm-pkg" :as p]))))
  ;; a symbol marked ^:js / ^{:npm/version …}: read from text, where the reader keeps the symbol's metadata (a quoted
  ;; literal inside a form drops it before the REPL sees the spec; the compile-time ns form reads it either way)
  (let [spec (first (read-string "[[^{:js true :npm/version \"1.2.3\"} my-npm-pkg :as p]]"))]
    (is (thrown-with-msg? UnsupportedOperationException #"No JavaScript host.*my-npm-pkg" (require spec)))))
