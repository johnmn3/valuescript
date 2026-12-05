(ns vs.tool.attach-names
  "attach-names <module.wasm> <names> [-o <out.wasm>] — the debug copy (vs/docs/abi.md): the module's bytes,
   identical, with one `name` custom section appended — its function names (subsection 1) from a names file
   (`<funcidx>\\t<name>` lines: the bake's `<cut>.names`, THE LINK's `<stem>.names`; an index's last line names it),
   read by vs.toolchain.symtab. A shipped artifact and a linked program carry no `name` section (I2); a copy made here
   serves wasmtime backtraces and the tools that read frames by name. `vs compile --debug` runs it
   (vs/scripts/vs-wasm-leg). Default out: <module stem>.debug.wasm. Refused (exit 1, nothing written): a module that
   already carries a `name` section (the copy would hold two), a names file with no names, one that names a function
   the module does not have (another module's names file). One receipt line:
   `ATTACH-NAMES: <out> (<names> names, <module bytes> -> <copy bytes> B)`."
  (:require [System :as System] [vs.toolchain.wasm :as wasm]
            [vs.toolchain.symtab :as tab]
            [vs.toolchain.bytes :as b]
            [vs.file :as file]))

(defn- refuse [msg] (println (str "attach-names: " msg)) (System/exit 1))

(defn- stem [p] (if (.endsWith p ".wasm") (subs p 0 (- (count p) 5)) p))

(defn- named-count
  "how many function indices the names name (each by its last line)"
  [last]
  (loop [f 0 k 0] (if (< f (vs.core/alength last)) (recur (+ f 1) (if (>= (vs.core/aget last f) 0) (+ k 1) k)) k)))

(defn- first-over
  "the first index, in the file's line order, that is no function of a module of nf functions; -1 none"
  [idx n nf]
  (loop [k 0] (cond (>= k n) -1 (>= (vs.core/aget idx k) nf) (vs.core/aget idx k) :else (recur (+ k 1)))))

(defn- sub-size
  "the name subsection's payload size: the count, then each named index ascending — its index, its name's size, its name"
  [last at end ne]
  (loop [f 0 s (b/uleb-len ne)]
    (if (< f (vs.core/alength last))
      (let [k (vs.core/aget last f)]
        (recur (+ f 1) (if (< k 0) s (let [len (- (vs.core/aget end k) (vs.core/aget at k))] (+ s (b/uleb-len f) (b/uleb-len len) len)))))
      s)))

(defn- put-names
  "writes the subsection's entries into buf from p, each named index ascending; the next position"
  [buf p nb last at end]
  (loop [f 0 p p]
    (if (< f (vs.core/alength last))
      (let [k (vs.core/aget last f)]
        (if (< k 0)
          (recur (+ f 1) p)
          (let [a (vs.core/aget at k) e (vs.core/aget end k)
                p (b/put-uleb buf (b/put-uleb buf p f) (- e a))]
            (recur (+ f 1) (if (> e a) (b/put-str buf p (.slice nb a e)) p)))))
      p)))

(defn attach [module npath out]
  (let [mb (try (file/read-file module) (catch Exception e (refuse (ex-message e))))
        m (try (wasm/parse mb) (catch Exception e (refuse (str module ": " (ex-message e)))))
        _ (when (contains? (:customs m) "name") (refuse (str module " already carries a name section")))
        names (tab/read-names npath)
        last (if names (:last names) (vs.core/int-array 0))
        ne (named-count last)
        _ (when (= ne 0) (refuse (str npath ": no names")))
        nf (wasm/func-count m)
        over (first-over (:idx names) (:n names) nf)
        _ (when (>= over 0) (refuse (str npath " names function " over ", and " module " has " nf ": another module's names file")))
        at (:at names) end (:end names) nb (:bytes names)
        sub (sub-size last at end ne)
        body (+ 1 4 1 (b/uleb-len sub) sub)                ;; the section's name (4, `name`), subsection id 1, its size, it
        total (+ (.-length mb) 1 (b/uleb-len body) body)      ;; the module, then section id 0, the body's size, the body
        buf (b/leaf total)
        _ (b/init-bytes!)
        p (b/put-str buf 0 mb)
        p (b/put-uleb buf (b/put8 buf p 0) body)
        p (b/put-str buf (b/put8 buf p 4) "name")
        p (b/put-uleb buf (b/put8 buf p 1) sub)
        p (put-names buf (b/put-uleb buf p ne) nb last at end)
        out (or out (str (stem module) ".debug.wasm"))]
    (when (not= p total) (refuse (str "the copy is " p " B, its sizes say " total)))
    (try (file/write-file out buf) (catch Exception e (refuse (ex-message e))))
    (println (str "ATTACH-NAMES: " out " (" ne " names, " (.-length mb) " -> " total " B)"))))

(let [args (vec *command-line-args*)
      i (loop [k 0] (cond (>= k (count args)) -1 (= (nth args k) "-o") k :else (recur (+ k 1))))
      out (when (and (>= i 0) (< (+ i 1) (count args))) (nth args (+ i 1)))
      pos (if (>= i 0) (vec (concat (subvec args 0 i) (subvec args (min (count args) (+ i 2))))) args)]
  (if (or (not= (count pos) 2) (and (>= i 0) (nil? out)))
    (refuse "usage: attach-names <module.wasm> <names> [-o <out.wasm>]")
    (attach (nth pos 0) (nth pos 1) out)))
