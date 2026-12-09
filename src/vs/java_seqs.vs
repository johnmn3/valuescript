(ns vs.java-seqs
  "vs.java-seqs — clojure.core's seqs over a Java object that cohost's emitted core leaves out (cohost.policy excludes
   them: their core.clj bodies are clojure.lang Java), served to user code by THE DEFAULT CORE (vs.main.compose
   core-language-refers: referred into a source that names one and keeps no own). Not on the served closure, so a
   program that names one compiles this file in front of it; line-seq, the same kind, is vs.interop's (analyzer
   java-core-name). MEASURED before (K6, usermanager-example): `E 5 1873 … Unable to resolve symbol: enumeration-seq in
   this context` in ring.util.response." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn enumeration-seq
  "clojure.core/enumeration-seq: the elements of the java.util.Enumeration `e` as a lazy seq, nil when it has none
   (clojure.lang.EnumerationSeq/create)."
  [e]
  (when (i/invoke e "hasMoreElements")
    (cons (i/invoke e "nextElement") (lazy-seq (enumeration-seq e)))))
