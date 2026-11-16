(ns flatuse.contract
  "The tiny use of eve.flat.contract on ValueScript: write the 32-byte EVS1 chunk header into a byte array, read it
   back, refuse a bad magic. A measurement probe (lane M eve-pin), not product code."
  (:require [eve.flat.contract :as c]))

(def ba (byte-array 64))
(c/write-header! ba 0 {:kind :packed :flags (bit-or c/flag-wide c/flag-digest) :length 4096 :root 32
                       :nsym 7 :nshape 3 :symtab 100 :shapetab 200 :typetab 0})
(println "USE magic bytes:" (mapv (fn [i] (bit-and (aget ba i) 0xFF)) (range 4)))
(def h (c/read-header ba 0))
(println "USE header:" (pr-str h))
(println "USE wide?" (c/wide? h) "digest?" (c/digest? h) "types?" (c/types? h))
(println "USE = expected:" (= h {:kind :packed :version 1 :flags 3 :length 4096 :root 32 :nsym 7 :nshape 3
                                 :symtab 100 :shapetab 200 :typetab 0}))
(println "USE bad magic:" (try (c/read-header (byte-array 32) 0) (catch Throwable e (str "refused: " (ex-message e) " " (pr-str (ex-data e))))))
