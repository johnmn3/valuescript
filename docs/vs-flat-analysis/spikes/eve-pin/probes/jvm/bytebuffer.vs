(ns jvmprobe.bytebuffer
  "java.nio.ByteBuffer / ByteOrder, as eve.flat.column reads a typed column in place. A measurement probe."
  (:import [java.nio ByteBuffer ByteOrder]))
(let [b (byte-array [1 0 0 0 2 0 0 0])
      bb (.order (ByteBuffer/wrap b) ByteOrder/LITTLE_ENDIAN)]
  (println "JVM ByteBuffer getInt 0 ->" (.getInt bb 0))
  (println "JVM ByteBuffer getInt 4 ->" (.getInt bb 4)))
