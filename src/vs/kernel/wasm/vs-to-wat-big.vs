(ns vs.tool.vs-to-wat-big
  "vs-to-wat-big.vs — one function window of the KERNEL module whose body passes the 2 GiB wall beside
   the whole kernel, transpiled from a SKELETON and the ONE source file that holds the body (F9
   checkpoint 23 / unit B; the kernel rebuild path, operator ruling 2026-09-24 09:17 AM ET).

     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y --dir <dir>::/ \\
       vs-to-wat-big.wasm <output> <skeleton> <start> <n> <source.vs>

   MEASURED: vs-to-wat.vs holds every kernel body as program values (about 1 GB before any window), and
   four one-body windows died at the 2 GiB wall on top of it: eval.vs's `eval_ir` (281 KB of source),
   compile.vs's `compile_form_inner` (237 KB) and `compile_resolve_symbol` (11 KB), reader.vs's
   `reader_read_form` (22 KB). Transpiling a body costs about 4 MB per KB of its WAT here (MEASURED
   2026-09-24: 485 MB → 533 MB for compile_resolve_symbol's 11,978 B), so the process holds nothing it
   does not need: `<skeleton>` is `vs-to-wat.wasm <skeleton> skeleton` — the whole module in order with
   every function body dropped and every global's initial value zeroed — and `<source.vs>` is the kernel
   child module that defines the window's bodies, read as TEXT (its `(def body '[…])` form, through
   `read-string`) instead of required, so only that file's forms become values. The module is rebuilt
   from the skeleton with that file's function forms put back whole, and `build-module-ctx {:light?
   true}` over it reads what the window needs of the rest: signatures and global / type tables, never
   a body. The window's text is transpile's `emit-fn-window-str` over the same index range as the full
   module — the skeleton keeps every item in place, so the range names the same bodies. A window body
   the source file does not define is refused (its skeleton item has no body). Writes `<output>` and
   `<output>.ops` exactly as a `fns` fragment of vs-to-wat.vs does; `scripts/kernel-rebuild` routes a
   one-body window that failed there to here, naming the file that defines it.

   Arguments through the WASI arms, files through the first preopen (`slurp` / `spit`). No JavaScript."
  (:require [vs.wasm.transpile :as tp]
            [clojure.string :as cs]))

(defn- defn-name [f]
  (when (and (list? f) (or (= (first f) 'wasm/defn) (= (first f) 'wasm/defn-)))
    (second f)))

;; the `(def body '[…])` form of a kernel child module, read from its text: every child module spells
;; its forms as that one quoted vector (the `(ns …)` form and comments before it are skipped)
(defn- body-of-source [path]
  (let [t (slurp path)
        i (__vs-rt-str-find t "(def body" 0)]
    (when (nil? i)
      (throw (ex-info (str path ": no (def body …) form") {:path path})))
    (let [d (vs.core/read-string (.slice t i))]
      (second (nth d 2)))))

(let [args  *command-line-args*
      out   (nth args 0 nil)
      skel  (nth args 1 nil)]
  (when (or (nil? out) (nil? skel) (< (count args) 5))
    (throw (ex-info "usage: vs-to-wat-big.wasm <output> <skeleton> <start> <n> <source.vs>" {})))
  (let [s     (vs.core/read-string (nth args 2))
        n     (vs.core/read-string (nth args 3))
        src   (nth args 4)
        whole (reduce (fn [m f] (let [nm (defn-name f)] (if nm (assoc m nm f) m)))
                      {} (body-of-source src))
        items (mapv (fn [f] (let [nm (defn-name f)]
                              (if (and nm (contains? whole nm)) (get whole nm) f)))
                    (vs.core/read-string (slurp skel)))
        fnames (vec (keep defn-name items))
        _     (doseq [i (range s (+ s n))]
                (when-not (contains? whole (nth fnames i nil))
                  (throw (ex-info (str "body " i " (" (nth fnames i nil) ") is not defined in " src
                                       ": its skeleton item has no body")
                                  {:body i}))))
        built (tp/build-module-ctx (apply list (cons 'wasm/module items))
                                   (if (some (fn [a] (= a "--keystream")) args)
                                     {:light? true :keystream? true}
                                     {:light? true}))]
    (spit (str out ".ops") (pr-str (vec (tp/window-runtime-ops built s n))))
    (let [frag (tp/emit-fn-window-str built s n)]
      (spit out frag)
      (println "wrote" out "(" (.-length frag) "bytes )"))))
