(ns conformance.main01
  "TeaVM body main for conformance chunk 01 (dynamic design): calls
   conformance.runner/run! over the chunk's namespace list; each
   namespace is required at runtime inside run!'s try/catch, so a
   load-time failure on the body is that namespace's LOADFAIL, not a
   whole-program death. Test namespaces are AOT-compiled separately
   (see run-teavm-chunked.sh) and linked via spike.NsTable."
  (:gen-class)
  (:require [conformance.runner :as runner]))

(defn -main [& _]
  (runner/run! '(clojure.test-clojure.agents clojure.test-clojure.annotations clojure.test-clojure.api clojure.test-clojure.array-symbols clojure.test-clojure.atoms clojure.test-clojure.clearing clojure.test-clojure.clojure-set clojure.test-clojure.clojure-walk clojure.test-clojure.clojure-xml clojure.test-clojure.clojure-zip clojure.test-clojure.compilation clojure.test-clojure.compilation.examples))
  (shutdown-agents))
