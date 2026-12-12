(ns vs.tool.reorder
  "reorder <eager-dir> <lazy-dir> <out-dir> — THE DEFERRED EMIT's fixed-point check, its order half (boot.vs `session
   lazy`): a lazy session's dump (p.rec + m<k>.wasm — its definitions framed by `emit` after every other root) rewritten
   into an eager session's record order, each record keyed by (form, kind, name, occurrence), so that THE LINK can link
   both streams and the linked bytes be compared (the link relocates every leaf by its content: the raw records' leaf
   addresses, which follow allocation order, never reach the linked module). The closure entries are written in the
   eager order. OUT-DIR is the caller's, existing (a `.vs` program has no directory operations). Prints `REORDER:
   records <eager>/<lazy> matched <n> eager-only <a> lazy-only <b> closures <eager>/<lazy>`. Exit 0 · 1 a record
   unmatched or a stream unreadable · 2 usage. Run compiled, with `/` preopened. p.rec: ULEBs — tag 1 · form · kind ·
   namelen · name · nleaves · (address · len · bytes)* · modlen | tag 2 · n · (cidlen · cid · capc · argc)* | tag 0."
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.wasm :as wasm]))

(defn- fail [msg] (println (str "REORDER: " msg)) (System/exit 1))

(defn- skip-u "past the ULEB at p" [s p] (wasm/leb-end s p))

(defn- parse
  "a stream -> [records [key raw module-index] in order, closure entries raw]; key [form kind name occurrence]"
  [s]
  (loop [p 0 recs [] clos [] seen {}]
    (if (>= p (vs.core/byte-count s))
      [recs clos]
      (let [st p tag (wasm/uleb s p) p (skip-u s p)]
        (cond
          (= tag 0) [recs clos]
          (= tag 1)
          (let [form (wasm/uleb s p) p (skip-u s p)
                kind (wasm/uleb s p) p (skip-u s p)
                nl (wasm/uleb s p) p (skip-u s p)
                name (vs.core/byte-subs s p (+ p nl)) p (+ p nl)
                nleaf (wasm/uleb s p) p (skip-u s p)
                p (loop [j 0 p p]
                    (if (< j nleaf)
                      (let [p (skip-u s p) ln (wasm/uleb s p) p (skip-u s p)] (recur (inc j) (+ p ln)))
                      p))
                p (skip-u s p)
                k [form kind name]
                c (get seen k 0)]
            (recur p (conj recs [(conj k c) (vs.core/byte-subs s st p) (count recs)]) clos (assoc seen k (inc c))))
          (= tag 2)
          (let [n (wasm/uleb s p) p (skip-u s p)
                [p clos] (loop [j 0 p p clos clos]
                           (if (< j n)
                             (let [q p cl (wasm/uleb s p) p (+ (skip-u s p) cl) p (skip-u s (skip-u s p))]
                               (recur (inc j) p (conj clos (vs.core/byte-subs s q p))))
                             [p clos]))]
            (recur p recs clos seen))
          :else (fail (str "tag " tag " at " st)))))))

(let [args (vec *command-line-args*) a (get args 0) bd (get args 1) o (get args 2)]
  (when (or (nil? a) (nil? bd) (nil? o))
    (println "usage: reorder <eager-dir> <lazy-dir> <out-dir>")
    (System/exit 2))
  (b/init-bytes!)
  (let [[ra ca] (parse (slurp (str a "/p.rec")))
        [rb cb] (parse (slurp (str bd "/p.rec")))
        byb (reduce (fn [m [k raw i]] (assoc m k [raw i])) {} rb)
        [parts left matched aonly]
        (reduce (fn [[parts left matched aonly] [k _ _]]
                  (if-let [[raw i] (get left k)]
                    (do (spit (str o "/m" matched ".wasm") (slurp (str bd "/m" i ".wasm")))
                        [(conj parts raw) (dissoc left k) (inc matched) aonly])
                    [parts left matched (inc aonly)]))
                [[] byb 0 0] ra)
        cset (set cb)
        aset (set ca)
        order (into (vec (filter cset ca)) (remove aset cb))
        out (b/join-bytes (concat parts [(b/uleb 2) (b/uleb (count order))] order [(b/uleb 0)]))]
    (spit (str o "/p.rec") out)
    (println (str "REORDER: records " (count ra) "/" (count rb) " matched " matched " eager-only " aonly
                  " lazy-only " (count left) " closures " (count ca) "/" (count cb)))
    (System/exit (if (and (zero? aonly) (zero? (count left))) 0 1))))
