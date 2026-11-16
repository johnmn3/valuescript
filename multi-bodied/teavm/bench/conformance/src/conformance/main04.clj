(ns conformance.main04
  "TeaVM body main for conformance chunk 04 (dynamic design): calls
   conformance.runner/run! over the chunk's namespace list; each
   namespace is required at runtime inside run!'s try/catch, so a
   load-time failure on the body is that namespace's LOADFAIL, not a
   whole-program death. Test namespaces are AOT-compiled separately
   (see run-teavm-chunked.sh) and linked via spike.NsTable."
  (:gen-class)
  (:require [conformance.runner :as runner]))

(defn -main [& _]
  (runner/run! '(clojure.test-clojure.logic clojure.test-clojure.macros clojure.test-clojure.main clojure.test-clojure.math clojure.test-clojure.metadata clojure.test-clojure.method-thunks clojure.test-clojure.multimethods clojure.test-clojure.ns-libs clojure.test-clojure.numbers clojure.test-clojure.other-functions clojure.test-clojure.parallel clojure.test-clojure.param-tags))
  (shutdown-agents))
