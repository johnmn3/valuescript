(ns vs.net
    "JVM stand-in for vs.net (connect/read/write/close over a TCP socket), used only for the museum's reference runs."
    (:refer-clojure :exclude [read])
    (:import (java.io InputStream OutputStream)
             (java.net Socket)
             (java.nio.charset StandardCharsets)))

(defn connect
      "a connected socket"
      [host port]
      (Socket. ^String host (int port)))

(defn read
      "up to max bytes as UTF-8 text; nil at end of input"
      [h max]
      (let [buf (byte-array max)
            n (InputStream/.read (Socket/.getInputStream h) buf)]
           (when (pos? n) (String. buf 0 n StandardCharsets/UTF_8))))

(defn write
      "writes text as UTF-8; the byte count"
      [h text]
      (let [b (String/.getBytes text StandardCharsets/UTF_8)]
           (OutputStream/.write (Socket/.getOutputStream h) b)
           (alength b)))

(defn close
      "flushes and closes the socket"
      [h]
      (OutputStream/.flush (Socket/.getOutputStream h))
      (Socket/.close h))
