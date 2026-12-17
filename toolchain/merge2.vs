(ns vs.tool.merge2
  "merge2 <out-dir> <window-dir>… — one record stream from COMPLETED window dirs (each holds its own p.rec and
   m<i>.wasm), in the order given: every window's records and closure tables, its end-of-window entries dropped,
   then one end entry, written to <out-dir>/all.rec; record k's module is <out-dir>/m<k>.wasm, re-numbered across
   the windows. A module that is missing or empty is written empty (the link keeps the template's member); so is one
   that is not a valid module (vs.toolchain.validate — the driver's per-module verdict, re-applied here because the
   window dirs still hold the invalid bytes), counted per window. A window with no p.rec is a dead window and is
   refused: it never enters the stream.
   THE OUT DIR is the caller's: an existing, empty directory merge2 writes into. It neither creates nor clears it
   (a `.vs` program has no directory operations); what `empty` means and who makes it are the drivers'.
   Prints `<window> records <n> invalid-zeroed <n>` per window, then `merged <n> records -> <out-dir> invalid modules
   zeroed: <n>`. Run compiled, with a directory holding the windows and
   the out dir preopened as `/`. Exit 0 · 1 a dead window, an unreadable stream, an unwritable out dir · 2 usage."
  (:require [vs.toolchain.stream :as stream]
            [vs.toolchain.validate :as validate]
            [vs.toolchain.wasm :as wasm]))

(defn- fail [msg] (println msg) (System/exit 1))

(defn- base-name
  "the part of path d after its last `/`"
  [d]
  (loop [i (- (vs.core/byte-count d) 1)] (cond (< i 0) d (= (.charCodeAt d i) 47) (vs.core/byte-subs d (+ i 1)) :else (recur (- i 1)))))

(defn- merge-window
  "window d's entries -> [its p.rec, the [start end) of each entry it keeps, its records, its invalid modules, the next
   module number]; its modules copied into out from number k"
  [d out k]
  (let [b (try (slurp (str d "/p.rec")) (catch Exception e (fail (str "REFUSED: " d " has no p.rec (a dead window)"))))
        n (vs.core/byte-count b)]
    (loop [p 0 kept [] i 0 bad 0 k k]
      (if (>= p n)
        [b kept i bad k]
        (let [t (wasm/uleb b p) e (stream/entry-end b p)]
          (cond (< e 0) (fail (str "bad tag " t " in " d "/p.rec at " p))
                (= t 0) (recur e kept i bad k)
                (= t 2) (recur e (conj kept [p e]) i bad k)
                (= t 12) (recur e (conj kept [p e]) i bad k)   ;; a definition's typed lines (vs.toolchain.stream): no module
                :else (let [src (try (slurp (str d "/m" i ".wasm")) (catch Exception x ""))
                            ok (and (> (count src) 0) (validate/valid? src))]
                        (spit (str out "/m" k ".wasm") (if ok src ""))
                        (recur e (conj kept [p e]) (+ i 1)
                               (if (and (> (count src) 0) (not ok)) (+ bad 1) bad) (+ k 1)))))))))

(defn- stream-bytes
  "the windows' kept entries, in order, and the end entry, as one byte string — written into a leaf: `str` cannot
   join bytes here (a piece whose first byte is 0x01, as every record entry's tag is, does not survive it)"
  [windows]
  (let [size (reduce (fn [n [b kept]] (reduce (fn [n [p e]] (+ n (- e p))) n kept)) 1 windows)
        buf (__vs-rt-strleaf size)
        at (reduce (fn [o [b kept]] (reduce (fn [o [p e]] (__vs-rt-strput buf o (vs.core/byte-subs b p e))) o kept)) 0 windows)]
    (__vs-rt-strput buf at "\u0000")
    buf))

(let [args (vec *command-line-args*) out (get args 0) wins (subvec args (min 1 (count args)))]
  (when (or (nil? out) (empty? wins))
    (println "usage: merge2 <out-dir> <window-dir>…")
    (System/exit 2))
  (let [[windows total bad]
        (reduce (fn [[windows total bad k] d]
                  (let [[b kept nrec nbad k2] (merge-window d out k)]
                    (println (str (base-name d) " records " nrec " invalid-zeroed " nbad))
                    [(conj windows [b kept]) (+ total nrec) (+ bad nbad) k2]))
                [[] 0 0 0] wins)]
    (try (spit (str out "/all.rec") (stream-bytes windows))
         (catch Exception e (fail (str "MERGE2: cannot write " out "/all.rec"))))
    (println (str "merged " total " records -> " out " invalid modules zeroed: " bad))))
