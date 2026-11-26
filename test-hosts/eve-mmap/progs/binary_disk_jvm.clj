;; binary_disk_jvm.clj — eve's JVM half of the binary round trip (docs/binary-native.md §7.1.6): the domain VS's
;; binary_disk.vs writes, read by eve on the JVM, and the reverse. Run from an eve checkout (af8fd4e or later):
;;   java <jvm-test's opts> -cp "$(clojure -A:jvm-test -Spath)" clojure.main <this file> chunk
;;   … <this file> read <base>     every atom binary_disk.vs wrote, deref'd here
;;   … <this file> write <base>    the atom b1/jvm set to {:j <bytes>} for binary_disk.vs's second run to read
;; One line a fact.
(ns binary-disk-jvm
  (:require [eve.alpha :as e]
            [eve.codec :as codec]
            [eve.flat.chunk :as ch]
            [eve.hamt-util :as hu])
  (:import [java.util Arrays]))

(defn- hex [^bytes b] (apply str (map #(format "%02x" (bit-and % 0xff)) b)))
(defn- bs [& xs] (byte-array (map unchecked-byte xs)))

(def payload (bs 1 0 255 195 40 128))
(def big (byte-array (map #(unchecked-byte (mod (* 7 %) 256)) (range 200))))
(def jvm-payload (bs 0 1 2 253 254 255 128 127))

(defn- fact [k v] (println (str k " " v)))

(defn- run [mode base]
  (case mode
    "chunk"
    (let [c (ch/bytes-of (ch/pack {:b payload}))]
      (fact "chunk" (hex c))
      (fact "codec" (hex (codec/value->eve-bytes payload)))
      (fact "codec-big" (hex (codec/value->eve-bytes big)))
      (fact "key-hash" (hu/portable-hash-bytes (codec/value->eve-bytes payload))))

    "read"
    (let [a (e/atom {:id :b1/bytes :persistent base} nil)
          r (e/atom {:id :b1/root :persistent base} nil)
          v @a
          rv @r]
      (fact "jvm-map-b-bytes?" (bytes? (:b v)))
      (fact "jvm-map-b-equal" (and (bytes? (:b v)) (Arrays/equals ^bytes (:b v) ^bytes payload)))
      (fact "jvm-map-b-hex" (when (bytes? (:b v)) (hex (:b v))))
      (fact "jvm-map-big-equal" (and (bytes? (:big v)) (Arrays/equals ^bytes (:big v) ^bytes big)))
      (fact "jvm-map-n" (:n v))
      (fact "jvm-root-bytes?" (bytes? rv))
      (fact "jvm-root-equal" (and (bytes? rv) (Arrays/equals ^bytes rv ^bytes payload)))
      (fact "jvm-chunk-equal" (let [c (ch/bytes-of (ch/pack {:b (:b v)}))]
                                (Arrays/equals ^bytes (:b (ch/unpack c)) ^bytes payload))))

    "write"
    (let [a (e/atom {:id :b1/jvm :persistent base} nil)]
      (reset! a {:j jvm-payload :root-was-bytes (bytes? @(e/atom {:id :b1/root :persistent base} nil))})
      (fact "jvm-wrote" (hex jvm-payload)))))

(let [[mode base] *command-line-args*]
  (run mode base)
  (shutdown-agents)
  (System/exit 0))
