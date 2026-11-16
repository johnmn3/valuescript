(ns jvmprobe.definterface
  "eve.flat.chunk's writer buffer: a definterface with primitive-hinted methods and a deftype with
   ^:unsynchronized-mutable fields implementing it (chunk.cljc, the form VS reads as form 7). A measurement probe.")
(definterface IBuf
  (^long pos [])
  (u8 [^long v])
  (^bytes raw []))
(deftype Buf [^:unsynchronized-mutable ^bytes b ^:unsynchronized-mutable ^long p]
  IBuf
  (pos [_] p)
  (u8 [_ v] (aset b (int p) (unchecked-byte v)) (set! p (inc p)) nil)
  (raw [_] b))
(let [w (Buf. (byte-array 4) 0)]
  (.u8 w 7) (.u8 w 9)
  (println "JVM definterface/deftype pos ->" (.pos w) "bytes" (vec (.raw w))))
