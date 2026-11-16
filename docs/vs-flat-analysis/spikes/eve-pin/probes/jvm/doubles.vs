(ns jvmprobe.doubles
  "The Double/ and Float/ statics eve's flat readers and writers call (chunk.cljc rf64 / rf32, the buffer's f64).
   A measurement probe (lane M eve-pin), not product code.")
(println "JVM Double/longBitsToDouble ->" (Double/longBitsToDouble 4609434218613702656))
(println "JVM Double/doubleToRawLongBits ->" (Double/doubleToRawLongBits 1.5))
(println "JVM Float/intBitsToFloat ->" (Float/intBitsToFloat 1069547520))
(println "JVM Float/floatToRawIntBits ->" (Float/floatToRawIntBits (float 1.5)))
