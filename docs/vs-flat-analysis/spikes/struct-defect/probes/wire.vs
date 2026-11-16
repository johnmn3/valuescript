(ns flatwire
  (:require [vs.tier :as tier]
            [vs.merkle :as vm]
            [vs.net.bytes :as bytes]
            [vs.crypto :as crypto]))
(deftype P [^:int32 x ^:int32 y])
(deftype Q [a b])
(defn show [label v] (println "WIRE" label "=>" (pr-str v)))
(defn digest [v] (bytes/hex (vs.core/rt-ssub (bytes/from-b64 (tier/root-text v)) 32 64)))
;; root digests of holders that differ only in an instance's field
(show "digest [(P. 1 2)]" (digest [(P. 1 2)]))
(show "digest [(P. 1 3)]" (digest [(P. 1 3)]))
(show "digests equal" (= (digest [(P. 1 2)]) (digest [(P. 1 3)])))
(show "digest of an instance itself (P. 1 2)" (digest (P. 1 2)))
(show "digest of an instance itself (P. 1 3)" (digest (P. 1 3)))
;; the pruned diff
(show "(vm/diff-paths {:k (P. 1 2)} {:k (P. 1 3)})" (vm/diff-paths {:k (P. 1 2)} {:k (P. 1 3)}))
(show "(vm/diff-paths {:k (P. 1 2) :j 1} {:k (P. 1 3) :j 2})" (vm/diff-paths {:k (P. 1 2) :j 1} {:k (P. 1 3) :j 2}))
(show "(vm/diff-paths [(P. 1 2)] [(P. 1 3)])" (vm/diff-paths [(P. 1 2)] [(P. 1 3)]))
;; the page writer over a value holding an instance with a reference field
(let [marker "ZZ-FIELD-MARKER-ZZ-0123456789"
      v {:r (Q. marker [11 22 33])}
      w (tier/write-pages v #{} (crypto/sha256 "struct-defect wire probe"))
      imgs (mapv bytes/from-b64 (vals (:pages w)))
      found (some (fn [img] (vs.core/rt-str-find img marker 0)) imgs)]
  (show "write-pages :blocks" (:blocks w))
  (show "write-pages pages" (count (:pages w)))
  (show "the ref field's string bytes are in a written page" (not (nil? found))))
(let [marker "ZZ-PLAIN-MARKER-ZZ-0123456789"
      v {:r [marker [11 22 33]]}
      w (tier/write-pages v #{} (crypto/sha256 "struct-defect wire probe 2"))
      imgs (mapv bytes/from-b64 (vals (:pages w)))
      found (some (fn [img] (vs.core/rt-str-find img marker 0)) imgs)]
  (show "control (a vector in place of the instance) :blocks" (:blocks w))
  (show "control: the string bytes are in a written page" (not (nil? found))))
(println "WIRE done")
