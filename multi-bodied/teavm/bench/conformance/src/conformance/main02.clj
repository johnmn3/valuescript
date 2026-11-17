(ns conformance.main02
  "TeaVM body main for conformance chunk 02 (dynamic design): calls
   conformance.runner/run! over the chunk's namespace list; each
   namespace is required at runtime inside run!'s try/catch, so a
   load-time failure on the body is that namespace's LOADFAIL, not a
   whole-program death. Test namespaces are AOT-compiled separately
   (see run-teavm-chunked.sh) and linked via spike.NsTable."
  (:gen-class)
  (:require [conformance.runner :as runner]))

(defn -main [& _]
  (runner/run! '(clojure.test-clojure.compilation.line-number-examples clojure.test-clojure.control clojure.test-clojure.data clojure.test-clojure.data-structures clojure.test-clojure.data-structures-interop clojure.test-clojure.def clojure.test-clojure.delays clojure.test-clojure.edn clojure.test-clojure.errors clojure.test-clojure.evaluation clojure.test-clojure.fn clojure.test-clojure.for))
  (shutdown-agents))
