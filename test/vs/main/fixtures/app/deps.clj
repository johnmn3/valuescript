;; a fixture of test/vs/main_test.vs (vs.main.compose): git coordinates, a JS alias, a default module
(ns app.deps
    {:clj-kondo/config '{:linters {:unused-namespace {:level :off}
                                   :unknown-require-option {:level :off}
                                   :unresolved-namespace {:level :off}}}}
    (:require [^{:git/repo "https://example.com/r.git" :git/sha "abc123"} lib.one :as one]
              [lib.two :git/repo "../two" :tag "v1"]
              [io.github.someone.thing :as t]
              [^:js npm.mod :git/repo "x" :as m]
              [plain.lib]))
#_{:splint/disable [lint/prefer-method-values]}
(defn ^:export f [] (js/fetch "u") (vs.eve-disk/named-atom "x") (.getName (java.io.File. "a")) (Long/parseLong "1"))
