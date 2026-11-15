(ns vs.tool.vs1-freeze-check
  "vs1-freeze-check <pair.wasm> <frozen.wasm> <frozen manifest.json> <drop.txt> — the freeze read back by the toolchain's
   wasm reader (vs.toolchain.wasm), not by the code that wrote it (vs/toolchain/vs1-freeze.vs): the two modules have the
   same sections in the same order, every one but Export byte for byte the pair's; the frozen Export entries are the
   pair's in order, the names drop.txt lists (one a line) gone, each the same kind and index; and their function names
   are the frozen manifest's memberNames. One receipt line, `VS1-FREEZE-CHECK: …`, exit 0 · REFUSED and exit 1 · usage 2.
   Run by the driver vs/toolchain/vs1-freeze." {:vs/lang true}
  (:require [vs.toolchain.wasm :as wasm]
            [vs.toolchain.bytes :as b]
            [vs.file :as file]))

(defn- refused [why] (println (str "vs1-freeze-check: REFUSED: " why)) (System/exit 1))

(defn- lines
  "the non-empty lines of s"
  [s]
  (let [n (count s)]
    (loop [i 0 start 0 out []]
      (cond (= i n) (if (< start n) (conj out (subs s start n)) out)
            (= (.charCodeAt s i) 10) (recur (inc i) (inc i) (if (> i start) (conj out (subs s start i)) out))
            :else (recur (inc i) start out)))))

(defn- entries
  "a parsed module's exports as [name kind index]"
  [m]
  (mapv (fn [i] [(wasm/export-name m i) (wasm/export-kind m i) (wasm/export-index m i)]) (range (:nexports m))))

(defn check
  [pair-path frozen-path manifest-path drop-path]
  (b/init-bytes!)
  (let [a (wasm/parse (file/read-file pair-path))
        z (wasm/parse (file/read-file frozen-path))
        drop (set (lines (file/read-file drop-path)))
        man (file/read-file manifest-path)
        mp (b/json-field-at man 0 "memberNames")
        _ (when (nil? mp) (refused (str manifest-path " has no memberNames")))
        members (b/json-read man mp)
        sa (:sections a) sz (:sections z)]
    (when (not= (mapv first sa) (mapv first sz)) (refused "the section sequence differs"))
    (doseq [[x y] (map vector sa sz)]
      (when (and (not= (first x) 7)
                 (not= (subs (:bytes a) (nth x 1) (nth x 2)) (subs (:bytes z) (nth y 1) (nth y 2))))
        (refused (str "section " (first x) " differs"))))
    (let [ea (entries a) ez (entries z)
          kept (vec (remove (fn [[nm k]] (and (= k 0) (contains? drop nm))) ea))]
      (when (not= (- (count ea) (count kept)) (count drop)) (refused "not every dropped name is an export of the pair"))
      (when (not= (mapv rest kept) (mapv rest ez))
        (refused "the Export entries are not the pair's, in order, by kind and index"))
      (when (not= (vec (keep (fn [[nm k]] (when (= k 0) nm)) ez)) (vec members))
        (refused "the function export names are not the manifest's memberNames"))
      (println (str "VS1-FREEZE-CHECK: vs.toolchain.wasm — " (count sa) " sections, every one but Export byte-identical;"
                    " Export " (count ea) " -> " (count ez) " entries, kinds and indices the pair's in order, "
                    (count (filter (fn [[x y]] (not= (first x) (first y))) (map vector kept ez))) " names respelled, "
                    (count drop) " dropped; its names the manifest's memberNames")))))

(let [args (vec *command-line-args*)]
  (if (= (count args) 4)
    (check (nth args 0) (nth args 1) (nth args 2) (nth args 3))
    (do (println "usage: vs1-freeze-check <pair.wasm> <frozen.wasm> <frozen manifest.json> <drop.txt>") (System/exit 2))))
