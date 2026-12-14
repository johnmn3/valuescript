(ns vs.toolchain.stream
  "vs.toolchain.stream — a record stream (`all.rec`, the window record format `compile pair` writes and THE LINK reads)
   as tables. An entry is a tag (LEB128) and its body:
     0  the end of a window;
     1  a record: form, kind, the name (length, bytes), the leaves (count; each an address, a length and the bytes),
        the length of its module;
     2  a closure table: count; each a cid (length, bytes) and two LEB128s;
     12 a definition's typed instances (THE TYPED ENTRY, docs/type-system/U2-unboxing.md §2.2 (c)): the definition's
        name (length, bytes), count; each its instance index, its signature (length, bytes: `long,long>long`) and its
        export (length, bytes: `fn$t0`) — its record's `typed` lines, after the record's own entries.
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

(defn- past-bytes "the offset after the length-prefixed bytes at p" [b p] (+ (wasm/leb-end b p) (wasm/uleb b p)))

(defn- skip-typed [b p n]
  (if (> n 0) (recur b (past-bytes b (past-bytes b (wasm/leb-end b p))) (- n 1)) p))

(defn entry-end
  "the offset after the entry whose tag is at p, or -1 when the tag is none of 0, 1, 2, 12"
  [b p]
  (let [t (wasm/uleb b p) q (wasm/leb-end b p)]
    (cond (= t 0) q
          (= t 1) (let [q (wasm/leb-end b (wasm/leb-end b q)) q (+ (wasm/leb-end b q) (wasm/uleb b q))
                        q (skip-leaves b (wasm/leb-end b q) (wasm/uleb b q))]
                    (wasm/leb-end b q))
          (= t 2) (skip-closures b (wasm/leb-end b q) (wasm/uleb b q))
          (= t 12) (let [q (past-bytes b q)] (skip-typed b (wasm/leb-end b q) (wasm/uleb b q)))
          :else -1)))

(defn typed-entries
  "the typed entries (tag 12) of a stream's bytes, in stream order: [[name [[index sig export] …]] …]; nil at the first
   entry whose tag is none of 0, 1, 2, 12"
  [b]
  (let [n (count b)]
    (loop [p 0 out []]
      (if (>= p n)
        out
        (let [e (entry-end b p)]
          (cond (< e 0) nil
                (= 12 (wasm/uleb b p))
                (let [q (wasm/leb-end b p) nm (subs b (wasm/leb-end b q) (past-bytes b q)) q (past-bytes b q)
                      k (wasm/uleb b q)
                      rows (loop [i 0 q (wasm/leb-end b q) rows []]
                             (if (< i k)
                               (let [ix (wasm/uleb b q) s (wasm/leb-end b q) x (past-bytes b s)]
                                 (recur (+ i 1) (past-bytes b x)
                                        (conj rows [ix (subs b (wasm/leb-end b s) x) (subs b (wasm/leb-end b x) (past-bytes b x))])))
                               rows))]
                  (recur e (conj out [nm rows])))
                :else (recur e out)))))))

(defn read-stream
  "the bytes of a record stream (a binary or a byte string) -> {:bytes (the view) :records n :leaves n :form :kind :name-at :name-end :module-len (per record)
   :leaf-from (record k's leaves are [(aget leaf-from k), (aget leaf-from (+ k 1))) :leaf-addr :leaf-at :leaf-end (per
   leaf)}, or {:bad-tag t :at p} at the first entry whose tag is none of 0, 1, 2, 12"
  [x]
  (let [b (if (binary? x) (vs.core/rt-bin-str x) x)
        n (vs.core/byte-count b)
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
            form (int-array nr) kind (int-array nr) name-at (int-array nr) name-end (int-array nr) mlen (int-array nr)
            from (int-array (+ nr 1)) addr (int-array nl) at (int-array nl) end (int-array nl)]
        (loop [p 0 k 0 j 0]
          (if (>= p n)
            (aset from k j)
            (let [e (entry-end b p)]
              (if (= 1 (wasm/uleb b p))
                (let [q (wasm/leb-end b p) q2 (wasm/leb-end b q) q3 (wasm/leb-end b q2)
                      na (wasm/leb-end b q3) ne (+ na (wasm/uleb b q3))]
                  (aset form k (wasm/uleb b q)) (aset kind k (wasm/uleb b q2))
                  (aset name-at k na) (aset name-end k ne) (aset from k j)
                  (let [nlv (wasm/uleb b ne)
                        q (loop [i 0 q (wasm/leb-end b ne)]
                            (if (< i nlv)
                              (let [la (wasm/leb-end b q) lb (wasm/leb-end b la)]
                                (aset addr (+ j i) (wasm/uleb b q)) (aset at (+ j i) lb)
                                (aset end (+ j i) (+ lb (wasm/uleb b la)))
                                (recur (+ i 1) (+ lb (wasm/uleb b la))))
                              q))]
                    (aset mlen k (wasm/uleb b q))
                    (recur e (+ k 1) (+ j nlv))))
                (recur e k j)))))
        {:bytes b :records nr :leaves nl :form form :kind kind :name-at name-at :name-end name-end :module-len mlen
         :leaf-from from :leaf-addr addr :leaf-at at :leaf-end end}))))

(defn record-name "record k's name" [st k] (vs.core/byte-subs (:bytes st) (aget (:name-at st) k) (aget (:name-end st) k)))

(defn leaf-count "record k's number of leaves" [st k] (- (aget (:leaf-from st) (+ k 1)) (aget (:leaf-from st) k)))

(defn leaf-text "leaf j's bytes (j indexes the whole stream's leaves)" [st j]
  (vs.core/byte-subs (:bytes st) (aget (:leaf-at st) j) (aget (:leaf-end st) j)))

(defn same-name?
  "whether record ka of stream a and record kb of stream b have the same name"
  [a ka b kb]
  (let [x (:bytes a) y (:bytes b) xa (aget (:name-at a) ka) xe (aget (:name-end a) ka) ya (aget (:name-at b) kb)]
    (and (= (- xe xa) (- (aget (:name-end b) kb) ya))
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
  (let [fa (aget (:leaf-from a) ka) fb (aget (:leaf-from b) kb) n (leaf-count a ka)]
    (and (= n (leaf-count b kb))
         (loop [i 0]
           (cond (= i n) true
                 (same-range? (:bytes a) (aget (:leaf-at a) (+ fa i)) (aget (:leaf-end a) (+ fa i))
                              (:bytes b) (aget (:leaf-at b) (+ fb i)) (aget (:leaf-end b) (+ fb i))) (recur (+ i 1))
                 :else false)))))

(defn leaf-at-address
  "the last of record k's leaves whose address is x (both read as 32 bits), as a stream leaf index, or -1"
  [st k x]
  (let [x (int x) a (:leaf-addr st)]
    (loop [j (- (aget (:leaf-from st) (+ k 1)) 1)]
      (cond (< j (aget (:leaf-from st) k)) -1
            (= (int (aget a j)) x) j
            :else (recur (- j 1))))))

(defn same-leaf?
  "whether stream leaves ja of a and jb of b hold the same bytes"
  [a ja b jb]
  (same-range? (:bytes a) (aget (:leaf-at a) ja) (aget (:leaf-end a) ja) (:bytes b) (aget (:leaf-at b) jb) (aget (:leaf-end b) jb)))

(defn file-size
  "the byte count of the file at path, -1 when it cannot be read"
  [path]
  (try (count (slurp-bytes path)) (catch Exception e -1)))
