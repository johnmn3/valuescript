(ns vs.tool.detranspile
  "detranspile <module.wasm> [-o <out>] [--map | --mappings | --trace <log> [--names <names>]] — a module read back
   toward its source (vs/docs/sourcemap.md), through the source map a `vs compile` embeds (its `sourceMappingURL`
   section):
   * by default, the compiled file's source text (the map's `sourcesContent`, which `vs compile --sourcemap` embeds),
     written to <out> (default stdout) byte for byte — so `vs compile --sourcemap` of it, under the same name, writes
     the module again byte for byte;
   * --map: the map itself, its v3 JSON;
   * --mappings: its mappings one a line, `<module offset> <funcidx>+<offset in the function> <source>:<line>:<col>
     [<macro>]` (`-` for code no source maps; lines and columns from 1; <macro> the macro whose expansion it is);
   * --trace <log>: the frames of a wasm backtrace in <log> (wasmtime's `<k>: 0x<module offset> - <function>` lines)
     read through the map, one a line: `<k>: <source>:<line>:<col> · <function>[ · in <macro>]`, or `<k>: - · <function>`
     for code the map does not cover (the core's own); <function> is the map's name for a program function, else
     <names>' name for the frame's `<wasm function N>`, else what wasmtime printed. A log with no frame prints nothing.
   Refused (exit 1, nothing written): a module with no embedded map, and (by default) a map that embeds no source text
   — `vs detranspile` then reads the module as wasm DSL instead (vs/scripts/vs-wasm-leg)."
  (:require [System :as System] [vs.toolchain.wasm :as wasm]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.symtab :as tab]
            [vs.toolchain.sourcemap :as sm]
            [vs.file :as file]))

(defn- refuse [msg] (println (str "detranspile: " msg)) (System/exit 1))

(defn- emit [out text]
  (if out
    (try (file/write-file out text) (catch Exception e (refuse (ex-message e))))
    (print text)))

(defn- position
  "mapping i of mp as `<source>:<line>:<col>` (from 1), or `-` when it maps no source"
  [mp i]
  (let [s (if (< i 0) -1 (vs.core/aget (:src mp) i))]
    (if (< s 0)
      "-"
      (str (vs.core/aget (:sources mp) s) ":" (inc (vs.core/aget (:line mp) i)) ":" (inc (vs.core/aget (:col mp) i))))))

(defn- macro-of "the macro mapping i's code expanded from, or nil" [mp i]
  (let [nm (if (< i 0) -1 (vs.core/aget (:name mp) i))] (if (< nm 0) nil (vs.core/aget (:names mp) nm))))

(defn- mappings-text
  "the mappings one a line (see the ns doc)"
  [mp]
  (b/join-bytes
    (map (fn [i]
           (let [g (vs.core/aget (:gen mp) i) fi (sm/func-at mp g)
                 fpart (if (< fi 0) "-" (str (vs.core/aget (:fidx mp) fi) "+" (- g (vs.core/aget (:fstart mp) fi))))
                 mac (macro-of mp i)]
             (str g " " fpart " " (position mp i) (if mac (str " " mac) "") "\n")))
         (range (:n mp)))))

;; ── --trace: a backtrace's frames ────────────────────────────────────────────────────────────────────────────────

(defn- hex-value "the value of hex digit c, -1 when c is none" [c]
  (cond (and (>= c 48) (<= c 57)) (- c 48) (and (>= c 97) (<= c 102)) (- c 87) (and (>= c 65) (<= c 70)) (- c 55) :else -1))

(defn- frame-of
  "a backtrace line `  <k>: 0x<hex> - <text>` -> [k offset text], else nil"
  [ln]
  (let [n (.-length ln)
        p (loop [p 0] (if (and (< p n) (= (.charCodeAt ln p) 32)) (recur (inc p)) p))
        q (loop [q p] (if (and (< q n) (>= (.charCodeAt ln q) 48) (<= (.charCodeAt ln q) 57)) (recur (inc q)) q))]
    (when (and (> q p) (< q n) (= (.charCodeAt ln q) 58))
      (let [r (loop [r (inc q)] (if (and (< r n) (= (.charCodeAt ln r) 32)) (recur (inc r)) r))]
        (when (and (< (inc r) n) (= (.slice ln r (+ r 2)) "0x"))
          (let [h (+ r 2)
                e (loop [e h] (if (and (< e n) (>= (hex-value (.charCodeAt ln e)) 0)) (recur (inc e)) e))
                off (loop [i h v 0] (if (< i e) (recur (inc i) (+ (* v 16) (hex-value (.charCodeAt ln i)))) v))]
            (when (and (> e h) (<= (+ e 3) n) (= (.slice ln e (+ e 3)) " - "))
              [(.slice ln p q) off (.slice ln (+ e 3) n)])))))))

(defn- find-text "the first position of lit in s, or -1" [s lit]
  (let [n (.-length s) k (.-length lit)]
    (loop [p 0] (cond (> (+ p k) n) -1 (= (.slice s p (+ p k)) lit) p :else (recur (inc p))))))

(defn- wasm-function-index "N of a `<wasm function N>` in text, or -1" [text]
  (let [i (find-text text "<wasm function ")]
    (if (< i 0)
      -1
      (let [a (+ i 15) e (loop [e a] (if (and (< e (.-length text)) (>= (.charCodeAt text e) 48) (<= (.charCodeAt text e) 57)) (recur (inc e)) e))]
        (if (> e a) (loop [j a v 0] (if (< j e) (recur (inc j) (+ (* v 10) (- (.charCodeAt text j) 48))) v)) -1)))))

(defn- lines-of "the lines of s (no newlines)" [s]
  (let [n (.-length s)]
    (loop [p 0 out []]
      (if (>= p n)
        out
        (let [e (loop [e p] (if (and (< e n) (not= (.charCodeAt s e) 10)) (recur (inc e)) e))]
          (recur (inc e) (conj out (.slice s p e))))))))

(defn- trace-text
  "every frame of the log's lines, read through the map (see the ns doc)"
  [mp log names]
  (let [lines (lines-of log)]
    (b/join-bytes
      (keep (fn [ln]
              (let [fr (frame-of ln)]
                (when fr
                  (let [[k off text] fr
                        fi (sm/func-at mp off)
                        ;; a program function holds off when off is before the next one's code; past the last one's
                        ;; end the map's last segment (its function's end, no source) holds it
                        si (sm/segment-at mp off)
                        prog? (and (>= fi 0) (>= si 0) (>= (vs.core/aget (:src mp) si) 0))
                        fname (cond prog? (vs.core/aget (:fname mp) fi)
                                    :else (let [w (wasm-function-index text)
                                                nm (when (and names (>= w 0)) (tab/name-of names w))]
                                            (if (and nm (not= nm "?")) nm text)))
                        mac (when prog? (macro-of mp si))]
                    (str k ": " (if prog? (position mp si) "-") " · " fname (if mac (str " · in " mac) "") "\n")))))
            lines))))

(defn detranspile [path out mode log npath]
  (let [_ (b/init-bytes!)
        s (try (file/read-file path) (catch Exception e (refuse (ex-message e))))
        m (try (wasm/parse s) (catch Exception e (refuse (str path ": " (ex-message e)))))
        j (sm/map-json s m)]
    (when (nil? j) (refuse (str path " carries no embedded source map (a sourceMappingURL data URL)")))
    (cond
      (= mode :map) (emit out j)
      (= mode :mappings) (emit out (mappings-text (sm/read-map j)))
      (= mode :trace)
      (let [t (try (file/read-file log) (catch Exception e (refuse (ex-message e))))]
        (emit out (trace-text (sm/read-map j) t (when npath (tab/read-names npath)))))
      :else
      (let [mp (sm/read-map j) cs (:contents mp)]
        (when (or (nil? cs) (= (vs.core/alength cs) 0) (nil? (vs.core/aget cs 0)))
          (refuse (str path "'s source map embeds no source text (compile with --sourcemap to embed it)")))
        (emit out (vs.core/aget cs 0))))))

(let [args (vec *command-line-args*)
      opt (fn [flag] (loop [i 0] (cond (>= i (dec (count args))) nil (= (nth args i) flag) (nth args (inc i)) :else (recur (inc i)))))
      valued #{"-o" "--trace" "--names"}
      mode (cond (some (fn [a] (= a "--map")) args) :map
                 (some (fn [a] (= a "--mappings")) args) :mappings
                 (opt "--trace") :trace
                 :else :source)
      pos (loop [i 0 acc []] (cond (>= i (count args)) acc
                                   (contains? valued (nth args i)) (recur (+ i 2) acc)
                                   (or (= (nth args i) "--map") (= (nth args i) "--mappings")) (recur (inc i) acc)
                                   :else (recur (inc i) (conj acc (nth args i)))))]
  (if (not= (count pos) 1)
    (refuse "usage: detranspile <module.wasm> [-o <out>] [--map | --mappings | --trace <log> [--names <names>]]")
    (detranspile (nth pos 0) (opt "-o") mode (opt "--trace") (opt "--names"))))
