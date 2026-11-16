(ns z2.main)
(declare buf-raw buf-pos buf-seek buf-u8)
(defprotocol IBuf (raw [_]) (pos [_]) (seek [_ p]) (u8 [_ v]))
(deftype Buf [^:unsynchronized-mutable ^bytes b
              ^:unsynchronized-mutable ^long p
              ^long width]
  IBuf
  (raw [_] b)
  (pos [_] p)
  (seek [_ np] (set! p np))
  (u8 [_ v] (when (>= p (alength b)) (set! b (byte-array (* 2 (alength b)))))
    (aset b (int p) (unchecked-byte v)) (set! p (inc p))))
(defn- buf ^Buf [^long start ^long width]
  (let [b (Buf. (byte-array (max 256 (+ start 256))) start width)]
    (buf-seek b start) b))
(defn- buf-raw [w] (raw w))
(defn- buf-pos [w] (pos w))
(defn- buf-seek [w p] (seek w p))
(defn- buf-u8 [w v] (u8 w v))
(defn- align! [^Buf w ^long a]
  (loop [] (when-not (zero? (rem (buf-pos w) a)) (buf-u8 w 0) (recur))))
(println "z2" (let [w (buf 0 4)] (buf-u8 w 7) (align! w 4) [(buf-pos w) (aget (buf-raw w) 0)]))
