(ns conformance.main05
  "TeaVM body main for conformance chunk 05 (dynamic design): calls
   conformance.runner/run! over the chunk's namespace list; each
   namespace is required at runtime inside run!'s try/catch, so a
   load-time failure on the body is that namespace's LOADFAIL, not a
   whole-program death. Test namespaces are AOT-compiled separately
   (see run-teavm-chunked.sh) and linked via spike.NsTable."
  (:gen-class)
  (:require [conformance.runner :as runner]))

(defn -main [& _]
  (runner/run! '(clojure.test-clojure.parse clojure.test-clojure.pprint clojure.test-clojure.pprint.test-helper clojure.test-clojure.predicates clojure.test-clojure.printer clojure.test-clojure.protocols clojure.test-clojure.protocols.examples clojure.test-clojure.protocols.hash-collisions clojure.test-clojure.protocols.more-examples clojure.test-clojure.proxy.examples clojure.test-clojure.reducers clojure.test-clojure.reflect))
  (shutdown-agents))
