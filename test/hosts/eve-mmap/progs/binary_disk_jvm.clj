;; binary_disk_jvm.clj — eve's JVM half of the binary round trip (docs/binary-native.md §7.1.6): the domain VS's
;; binary_disk.vs writes, read by eve on the JVM, and the reverse. Run from an eve checkout carrying eve.bin (§7.2):
;;   java <jvm-test's opts> -cp "$(clojure -A:jvm-test -Spath)" clojure.main <this file> chunk
;;   … <this file> read <base>     every atom binary_disk.vs wrote, deref'd here
;;   … <this file> write <base>    the atom b1/jvm set to {:j <bytes>} for binary_disk.vs's second run to read
;; One line a fact.
(ns binary-disk-jvm
  (:require [eve.alpha :as e]
            [eve.bin :as bin]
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
    ;; a 0x28 value reads back as eve's binary (eve.bin, eve doc/flat/BIN.md): a view of the run where it lies
    (let [a (e/atom {:id :b1/bytes :persistent base} nil)
          r (e/atom {:id :b1/root :persistent base} nil)
          v @a
          rv @r
          same? (fn [b ^bytes x] (and (bin/bin? b) (Arrays/equals ^bytes (bin/->bytes b) x)))]
      (fact "jvm-map-b-bin?" (bin/bin? (:b v)))
      (fact "jvm-map-b-view?" (bin/slab-view? (:b v)))
      (fact "jvm-map-b-equal" (same? (:b v) payload))
      (fact "jvm-map-b-hex" (when (bin/bin? (:b v)) (hex (bin/->bytes (:b v)))))
      (fact "jvm-map-b-=" (= (:b v) (bin/of-bytes payload)))
      (fact "jvm-map-big-equal" (same? (:big v) big))
      (fact "jvm-map-n" (:n v))
      (fact "jvm-root-bin?" (bin/bin? rv))
      (fact "jvm-root-equal" (same? rv payload))
      (fact "jvm-chunk-equal" (let [c (ch/bytes-of (ch/pack {:b (:b v)}))]
                                (same? (:b (ch/unpack c)) payload))))

    "write"
    (let [a (e/atom {:id :b1/jvm :persistent base} nil)]
      (reset! a {:j jvm-payload :root-was-bin (bin/bin? @(e/atom {:id :b1/root :persistent base} nil))})
      (fact "jvm-wrote" (hex jvm-payload)))))

(let [[mode base] *command-line-args*]
  (run mode base)
  (shutdown-agents)
  (System/exit 0))
