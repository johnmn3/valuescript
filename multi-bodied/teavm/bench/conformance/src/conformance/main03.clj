(ns conformance.main03
  "TeaVM body main for conformance chunk 03 (dynamic design): calls
   conformance.runner/run! over the chunk's namespace list; each
   namespace is required at runtime inside run!'s try/catch, so a
   load-time failure on the body is that namespace's LOADFAIL, not a
   whole-program death. Test namespaces are AOT-compiled separately
   (see run-teavm-chunked.sh) and linked via spike.NsTable."
  (:gen-class)
  (:require [conformance.runner :as runner]))

(defn -main [& _]
  (runner/run! '(clojure.test-clojure.genclass clojure.test-clojure.genclass.examples clojure.test-clojure.generated-all-fi-adapters-in-let clojure.test-clojure.generated-functional-adapters-in-def clojure.test-clojure.generated-functional-adapters-in-def-requiring-reflection clojure.test-clojure.generators clojure.test-clojure.java-interop clojure.test-clojure.java.io clojure.test-clojure.java.javadoc clojure.test-clojure.java.process clojure.test-clojure.java.shell clojure.test-clojure.keywords))
  (shutdown-agents))
