(ns conformance.main06
  "TeaVM body main for conformance chunk 06 (dynamic design): calls
   conformance.runner/run! over the chunk's namespace list; each
   namespace is required at runtime inside run!'s try/catch, so a
   load-time failure on the body is that namespace's LOADFAIL, not a
   whole-program death. Test namespaces are AOT-compiled separately
   (see run-teavm-chunked.sh) and linked via spike.NsTable."
  (:gen-class)
  (:require [conformance.runner :as runner]))

(defn -main [& _]
  (runner/run! '(clojure.test-clojure.refs clojure.test-clojure.repl clojure.test-clojure.repl.deps clojure.test-clojure.repl.example clojure.test-clojure.rt clojure.test-clojure.run-single-test clojure.test-clojure.sequences clojure.test-clojure.serialization clojure.test-clojure.server clojure.test-clojure.special clojure.test-clojure.streams clojure.test-clojure.string))
  (shutdown-agents))
