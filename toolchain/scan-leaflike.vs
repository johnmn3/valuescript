(ns vs.tool.scan-leaflike
  "scan-leaflike <stream-dir> <repo> — every i32.const in every kept module of a record stream that the record stage's
   leaf test could misread (8-aligned, in [65536, 2^31)) and that is NOT in the record's own leaf table; also every
   leaf-table entry whose address is one of the corpus's integer literals (a recorded false positive). The corpus is
   the thirteen files under <repo>/vs/src/vs (vs.toolchain.corpus); a file the tree does not have — a tree from before
   the file joined the corpus, as the linktools fixture's ten files at f63cad2c8 — is skipped, as dropdel's corpus read
   skips it. Expect 0 / 0 after fix10. Prints
     <stream-dir>: leaf-like non-leaf constants <sites> sites, <values> values; recorded false-positive leaves <n>
   then up to 40 values, most sites first (`   <v> <hex> <sites> [<the first two modules' names>]`), and up to ten
   false positives (`  FP (<k>, <name>, <hex address>, <the leaf's first 24 bytes>)`). The repo is
   given as an argument, not found through git; run compiled, with a directory holding
   the stream and the repo preopened as `/`. Exit 0 · 1 an input cannot be read (the stream, or not one corpus file)
   · 2 usage."
  (:require [System :as System] [vs.toolchain.wasm :as wasm]
            [vs.toolchain.stream :as stream]
            [vs.toolchain.code :as code]
            [vs.toolchain.corpus :as corpus]
            [vs.toolchain.text :as text]))

(def ^:private hex-digits "0123456789abcdef")

(defn- hex-text "Python's hex(v), v >= 0" [v]
  (if (= v 0)
    "0x0"
    (loop [v v out ""]
      (if (= v 0) (str "0x" out) (recur (quot v 16) (str (subs hex-digits (rem v 16) (+ (rem v 16) 1)) out))))))

(defn- fail [msg] (println msg) (System/exit 1))

(defn- literal-addresses
  "the stream's leaf addresses that the corpus writes as an integer literal -> [sorted addresses, their count, an
   int array: 1 where the corpus has it]"
  [st repo]
  (let [n (:leaves st) a (vs.core/int-array n)]
    (loop [j 0] (when (< j n) (vs.core/aset a j (vs.core/aget (:leaf-addr st) j)) (recur (+ j 1))))
    (corpus/sort! a n corpus/int<)
    (let [u (loop [j 0 u 0]
              (cond (= j n) u
                    (and (> u 0) (= (vs.core/aget a j) (vs.core/aget a (- u 1)))) (recur (+ j 1) u)
                    :else (do (vs.core/aset a u (vs.core/aget a j)) (recur (+ j 1) (+ u 1)))))
          hit (vs.core/int-array (max u 1))]
      (let [nread (reduce (fn [k [_ path]]
                            (let [src (corpus/read-file repo path)]
                              (if (nil? src)
                                k
                                (do (corpus/reduce-integers src (fn [acc v] (let [i (corpus/search a u v corpus/int<)] (when (>= i 0) (vs.core/aset hit i 1)) acc)) 0)
                                    (+ k 1)))))
                          0 corpus/files)]
        (when (= nread 0) (fail (str "SCAN-LEAFLIKE: cannot read a corpus file under " repo "/vs/src/vs")))
        [a u hit]))))

(defn- false-positives
  "(k name address leaf) of every leaf whose address the corpus writes, in leaf-table order (an address once, with
   its last leaf's bytes)"
  [st [a u hit]]
  (loop [k 0 out []]
    (if (< k (:records st))
      (let [from (vs.core/aget (:leaf-from st) k) to (vs.core/aget (:leaf-from st) (+ k 1))
            out (loop [j from out out]
                  (if (< j to)
                    (let [x (vs.core/aget (:leaf-addr st) j)
                          first? (loop [i from] (cond (= i j) true (= (vs.core/aget (:leaf-addr st) i) x) false :else (recur (+ i 1))))
                          s (corpus/search a u x corpus/int<)]
                      (recur (+ j 1)
                             (if (and first? (>= s 0) (= 1 (vs.core/aget hit s)))
                               (conj out [k (stream/record-name st k) x (stream/leaf-text st (stream/leaf-at-address st k x))])
                               out)))
                    out))]
        (recur (+ k 1) out))
      out)))

(defn- leaf-like
  "the risky constants -> {:order [values, first seen first] :sites {v n} :mods {v #{names}}}"
  [st d]
  (loop [k 0 acc {:order [] :sites {} :mods {}}]
    (if (< k (:records st))
      (let [path (str d "/m" k ".wasm")
            b (try (slurp path) (catch Exception e ""))
            m (if (> (.-length b) 0) (try (wasm/parse b) (catch Exception e nil)) nil)
            nm (stream/record-name st k)]
        (recur (+ k 1)
               (if (nil? m)
                 acc
                 (code/reduce-i32 m (fn [acc v]
                                      (if (and (>= v 65536) (< v 2147483648) (= 0 (rem v 8))
                                               (< (stream/leaf-at-address st k v) 0))
                                        (let [c (get (:sites acc) v 0)]
                                          {:order (if (= c 0) (conj (:order acc) v) (:order acc))
                                           :sites (assoc (:sites acc) v (+ c 1))
                                           :mods (assoc (:mods acc) v (conj (get (:mods acc) v #{}) nm))})
                                        acc))
                                  acc))))
      acc)))

(defn- most-sites
  "the values, most sites first, ties in first-seen order"
  [{:keys [order sites]}]
  (let [n (count order) ix (vs.core/make-array n)]
    (loop [i 0] (when (< i n) (vs.core/aset ix i i) (recur (+ i 1))))
    (corpus/sort! ix n (fn [i j] (let [ci (get sites (nth order i)) cj (get sites (nth order j))]
                                   (or (> ci cj) (and (= ci cj) (< i j))))))
    (map (fn [i] (nth order i)) (take (min n 40) ix))))

(let [args (vec *command-line-args*) d (get args 0) repo (get args 1)]
  (when (or (nil? d) (nil? repo) (> (count args) 2))
    (println "usage: scan-leaflike <stream-dir> <repo>")
    (System/exit 2))
  (let [st (try (stream/read-stream (slurp (str d "/all.rec"))) (catch Exception e (fail (str "SCAN-LEAFLIKE: cannot read " d "/all.rec"))))
        _ (when (:bad-tag st) (fail (str "SCAN-LEAFLIKE: bad tag " (:bad-tag st) " at " (:at st) " in " d "/all.rec")))
        fps (false-positives st (literal-addresses st repo))
        risky (leaf-like st d)
        nsites (reduce + 0 (vals (:sites risky)))]
    (println (str d ": leaf-like non-leaf constants " nsites " sites, " (count (:order risky)) " values; recorded false-positive leaves " (count fps)))
    (doseq [v (most-sites risky)]
      (let [names (vec (get (:mods risky) v)) nm (count names) ms (vs.core/make-array nm)]
        (loop [i 0] (when (< i nm) (vs.core/aset ms i (nth names i)) (recur (+ i 1))))
        (corpus/sort! ms nm corpus/str<)
        (println (str "   " v " " (hex-text v) " " (get (:sites risky) v) " "
                      (text/listing (map text/quote-str (take 2 ms)))))))
    (doseq [[k nm x s] (take 10 fps)]
      (println (str "  FP " (text/tuple [(str k) (text/quote-str nm) (text/quote-str (hex-text x))
                                         (text/quote-bytes (.slice s 0 (min 24 (.-length s))))]))))))
