(ns vs.toolchain.stream
  "vs.toolchain.stream — a record stream (`all.rec`, the window record format `compile pair` writes and THE LINK reads)
   as tables. An entry is a tag (LEB128) and its body:
     0  the end of a window;
     1  a record: form, kind, the name (length, bytes), the leaves (count; each an address, a length and the bytes),
        the length of its module;
     2  a closure table: count; each a cid (length, bytes) and two LEB128s.
   Records are numbered in stream order (k), and record k's module is `m<k>.wasm` beside the stream. Every per-record
   and per-leaf field is an int array: a generation's stream holds thousands of records (vs/toolchain/README.md,
   \"Memory\"). A stream is taken as a binary (the core's value) or a byte string; a binary is read through ONE string
   view (rt-bin-str, one copy: the core has no binary sub-range row yet), and :bytes is that view."
  (:require [vs.toolchain.wasm :as wasm]))

(defn- skip-leaves [b p n]
  (if (> n 0) (let [q (wasm/leb-end b p)] (recur b (+ (wasm/leb-end b q) (wasm/uleb b q)) (- n 1))) p))

(defn- skip-closures [b p n]
  (if (> n 0)
    (let [q (+ (wasm/leb-end b p) (wasm/uleb b p))] (recur b (wasm/leb-end b (wasm/leb-end b q)) (- n 1)))
    p))

(defn entry-end
  "the offset after the entry whose tag is at p, or -1 when the tag is none of 0, 1, 2"
  [b p]
  (let [t (wasm/uleb b p) q (wasm/leb-end b p)]
    (cond (= t 0) q
          (= t 1) (let [q (wasm/leb-end b (wasm/leb-end b q)) q (+ (wasm/leb-end b q) (wasm/uleb b q))
                        q (skip-leaves b (wasm/leb-end b q) (wasm/uleb b q))]
                    (wasm/leb-end b q))
          (= t 2) (skip-closures b (wasm/leb-end b q) (wasm/uleb b q))
          :else -1)))

(defn read-stream
  "the bytes of a record stream (a binary or a byte string) -> {:bytes (the view) :records n :leaves n :form :kind :name-at :name-end :module-len (per record)
   :leaf-from (record k's leaves are [(vs.core/aget leaf-from k), (vs.core/aget leaf-from (+ k 1))) :leaf-addr :leaf-at :leaf-end (per
   leaf)}, or {:bad-tag t :at p} at the first entry whose tag is none of 0, 1, 2"
  [x]
  (let [b (if (binary? x) (vs.core/rt-bin-str x) x)
        n (.-length b)
        counts (loop [p 0 nr 0 nl 0]
                 (if (>= p n)
                   [nr nl]
                   (let [e (entry-end b p)]
                     (cond (< e 0) {:bad-tag (wasm/uleb b p) :at p}
                           (= 1 (wasm/uleb b p))
                           (let [q (wasm/leb-end b (wasm/leb-end b (wasm/leb-end b p)))
                                 q (+ (wasm/leb-end b q) (wasm/uleb b q))]
                             (recur e (+ nr 1) (+ nl (wasm/uleb b q))))
                           :else (recur e nr nl)))))]
    (if (map? counts)
      counts
      (let [[nr nl] counts
            form (vs.core/int-array nr) kind (vs.core/int-array nr) name-at (vs.core/int-array nr) name-end (vs.core/int-array nr) mlen (vs.core/int-array nr)
            from (vs.core/int-array (+ nr 1)) addr (vs.core/int-array nl) at (vs.core/int-array nl) end (vs.core/int-array nl)]
        (loop [p 0 k 0 j 0]
          (if (>= p n)
            (vs.core/aset from k j)
            (let [e (entry-end b p)]
              (if (= 1 (wasm/uleb b p))
                (let [q (wasm/leb-end b p) q2 (wasm/leb-end b q) q3 (wasm/leb-end b q2)
                      na (wasm/leb-end b q3) ne (+ na (wasm/uleb b q3))]
                  (vs.core/aset form k (wasm/uleb b q)) (vs.core/aset kind k (wasm/uleb b q2))
                  (vs.core/aset name-at k na) (vs.core/aset name-end k ne) (vs.core/aset from k j)
                  (let [nlv (wasm/uleb b ne)
                        q (loop [i 0 q (wasm/leb-end b ne)]
                            (if (< i nlv)
                              (let [la (wasm/leb-end b q) lb (wasm/leb-end b la)]
                                (vs.core/aset addr (+ j i) (wasm/uleb b q)) (vs.core/aset at (+ j i) lb)
                                (vs.core/aset end (+ j i) (+ lb (wasm/uleb b la)))
                                (recur (+ i 1) (+ lb (wasm/uleb b la))))
                              q))]
                    (vs.core/aset mlen k (wasm/uleb b q))
                    (recur e (+ k 1) (+ j nlv))))
                (recur e k j)))))
        {:bytes b :records nr :leaves nl :form form :kind kind :name-at name-at :name-end name-end :module-len mlen
         :leaf-from from :leaf-addr addr :leaf-at at :leaf-end end}))))

(defn record-name "record k's name" [st k] (.slice (:bytes st) (vs.core/aget (:name-at st) k) (vs.core/aget (:name-end st) k)))

(defn leaf-count "record k's number of leaves" [st k] (- (vs.core/aget (:leaf-from st) (+ k 1)) (vs.core/aget (:leaf-from st) k)))

(defn leaf-text "leaf j's bytes (j indexes the whole stream's leaves)" [st j]
  (.slice (:bytes st) (vs.core/aget (:leaf-at st) j) (vs.core/aget (:leaf-end st) j)))

(defn same-name?
  "whether record ka of stream a and record kb of stream b have the same name"
  [a ka b kb]
  (let [x (:bytes a) y (:bytes b) xa (vs.core/aget (:name-at a) ka) xe (vs.core/aget (:name-end a) ka) ya (vs.core/aget (:name-at b) kb)]
    (and (= (- xe xa) (- (vs.core/aget (:name-end b) kb) ya))
         (loop [i 0] (cond (= i (- xe xa)) true
                           (= (.charCodeAt x (+ xa i)) (.charCodeAt y (+ ya i))) (recur (+ i 1))
                           :else false)))))

(defn- same-range? [x xa xe y ya ye]
  (and (= (- xe xa) (- ye ya))
       (loop [i 0] (cond (= i (- xe xa)) true
                         (= (.charCodeAt x (+ xa i)) (.charCodeAt y (+ ya i))) (recur (+ i 1))
                         :else false))))

(defn same-leaves?
  "whether record ka of stream a and record kb of stream b carry the same leaf CONTENTS in the same order (addresses
   are not compared)"
  [a ka b kb]
  (let [fa (vs.core/aget (:leaf-from a) ka) fb (vs.core/aget (:leaf-from b) kb) n (leaf-count a ka)]
    (and (= n (leaf-count b kb))
         (loop [i 0]
           (cond (= i n) true
                 (same-range? (:bytes a) (vs.core/aget (:leaf-at a) (+ fa i)) (vs.core/aget (:leaf-end a) (+ fa i))
                              (:bytes b) (vs.core/aget (:leaf-at b) (+ fb i)) (vs.core/aget (:leaf-end b) (+ fb i))) (recur (+ i 1))
                 :else false)))))

(defn- s32 "v read as a signed 32-bit integer" [v] (let [w (bit-and v 0xffffffff)] (if (>= w 2147483648) (- w 4294967296) w)))

(defn leaf-at-address
  "the last of record k's leaves whose address is x (both read as 32 bits), as a stream leaf index, or -1"
  [st k x]
  (let [x (s32 x) a (:leaf-addr st)]
    (loop [j (- (vs.core/aget (:leaf-from st) (+ k 1)) 1)]
      (cond (< j (vs.core/aget (:leaf-from st) k)) -1
            (= (s32 (vs.core/aget a j)) x) j
            :else (recur (- j 1))))))

(defn same-leaf?
  "whether stream leaves ja of a and jb of b hold the same bytes"
  [a ja b jb]
  (same-range? (:bytes a) (vs.core/aget (:leaf-at a) ja) (vs.core/aget (:leaf-end a) ja) (:bytes b) (vs.core/aget (:leaf-at b) jb) (vs.core/aget (:leaf-end b) jb)))

(defn file-size
  "the byte count of the file at path, -1 when it cannot be read"
  [path]
  (try (count (slurp-bytes path)) (catch Exception e -1)))
