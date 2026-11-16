(ns conformance.main07
  "TeaVM body main for conformance chunk 07 (dynamic design): calls
   conformance.runner/run! over the chunk's namespace list; each
   namespace is required at runtime inside run!'s try/catch, so a
   load-time failure on the body is that namespace's LOADFAIL, not a
   whole-program death. Test namespaces are AOT-compiled separately
   (see run-teavm-chunked.sh) and linked via spike.NsTable."
  (:gen-class)
  (:require [conformance.runner :as runner]))

(defn -main [& _]
  (runner/run! '(clojure.test-clojure.test clojure.test-clojure.test-fixtures clojure.test-clojure.transducers clojure.test-clojure.transients clojure.test-clojure.try-catch clojure.test-clojure.vars clojure.test-clojure.vectors clojure.test-clojure.volatiles clojure.test-helper foobarbaz))
  (shutdown-agents))
