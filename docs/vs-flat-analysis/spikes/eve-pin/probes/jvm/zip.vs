(ns jvmprobe.zip
  "java.util.zip.Deflater / Inflater, as eve.flat.container compresses a chunk. A measurement probe."
  (:import [java.util.zip Deflater Inflater]))
(let [d (Deflater.)
      in (byte-array (repeat 64 7))
      out (byte-array 128)]
  (.setInput d in)
  (.finish d)
  (println "JVM Deflater deflate ->" (.deflate d out)))
