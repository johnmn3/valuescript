(ns vs.tool.vs-to-wat
  "vs-to-wat.vs — forward-transpile the KERNEL module to WAT text, on the wasm leg.

   The kernel rebuild path (F9, operator ruling 2026-09-24 09:17 AM ET): this driver is compiled and
   linked by the committed artifact like any program — its requires are the kernel module
   (`vs.kernel.wasm.kernel`, which requires every kernel child module) and the transpiler
   (`vs.wasm.transpile`), both compiled IN FRONT of it (vs-wasm-leg's required-namespace prelude) —
   and run under wasmtime:

     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y --dir <out-dir>::/ \\
       vs-to-wat.wasm <output> [count | preamble | exports | fns <start> <n> | skeleton] [--light] [--ops <file>] [--keystream]

   With no mode it writes the whole module (`tp/vs-to-wat`). With a mode it writes ONE fragment of
   transpile's chunked emit seam (transpile.vs `build-module-ctx` / `emit-preamble-str` /
   `emit-fn-window-str` / `emit-exports-str`): `count` the function-body count, `preamble` the parts
   before the bodies, `fns` the bodies [start, start+n), `exports` the explicit exports. Stitched as
   `(module <preamble> <window>… <exports>)` (space-joined, an empty exports string dropped) the text
   is transpile's single-shot answer byte for byte (its own contract). Each fragment runs in a fresh
   process, so a window's heap is freed at exit — MEASURED: the single-shot run of the whole kernel
   module climbed past 1.7 GB of the 2 GiB wall in 70 s. `--light` (count / fns only) skips the
   runtime-op walk (build-module-ctx's `{:light? true}`). A `fns` run also writes `<output>.ops`, the
   runtime ops its window calls (`tp/window-runtime-ops`); preamble and exports take their union with
   `--ops <file>` (build-module-ctx's `:used-ops`) — MEASURED: the whole-body walk in one process died
   at the 2 GiB wall in the preamble fragment.
   `scripts/kernel-rebuild` drives the fragments and stitches them.

   Arguments arrive through the WASI arms (`*command-line-args*`); every fragment is written through
   the write capability (`spit`, path_open in the first preopen). No JavaScript host exists on this
   path: the earlier body read js/process.argv, js/process.env and js/$.$ns and wrote through vs.fs —
   the deleted Node road (rule 13); it is not restored.

   `--keystream` (L14 C7, operator ruling 2026-10-13) threads transpile's `{:keystream? true}` through
   every mode: the K1 build, whose plain data-memory loads/stores/copies/fills emit ks.vs shim calls
   and which carries the synthesized `ks_lowered` export as its build marker. Absent the flag the
   emitted text is the plaintext build, byte-identical to before."
  (:require [vs.wasm.transpile :as tp]
            [vs.kernel.wasm.kernel :as k]
            [clojure.string :as cs]))

;; the module with every function BODY dropped (head through the params vector kept) and every global's
;; initial value zeroed: what `build-module-ctx {:light? true}` reads for the other functions' signatures and
;; the globals' types, and nothing that prints lossily (no bigint / float literal survives the strip) —
;; `vs-to-wat-big.vs` rebuilds the module from it for a window whose one body passes the 2 GiB wall beside
;; the whole kernel (MEASURED: a single-body window of eval.vs's 281 KB `eval_ir` died at 2 GiB).
(defn- skel-item [f]
  (cond
    (and (list? f) (or (= (first f) 'wasm/defn) (= (first f) 'wasm/defn-)))
    (let [more (drop 2 f)]
      (apply list (concat [(first f) (second f)]
                          (take-while (fn [x] (not (vector? x))) more)
                          [(first (drop-while (fn [x] (not (vector? x))) more))])))
    (and (list? f) (= (first f) 'wasm/global) (number? (last f)))
    (apply list (concat (butlast f) [0]))
    :else f))

(let [args *command-line-args*
      out  (first args)
      mode (second args)]
  (when (nil? out)
    (throw (ex-info "usage: vs-to-wat.wasm <output> [count | preamble | exports | fns <start> <n>] [--light] [--ops <file>] [--keystream]" {})))
  (cond
    (or (nil? mode) (= mode "--light") (= mode "--keystream"))
    (let [wat (if (some (fn [a] (= a "--keystream")) args)
                (tp/vs-to-wat k/module-form {:keystream? true})
                (tp/vs-to-wat k/module-form))]
      (spit out wat)
      (println "wrote" out "(" (.-length wat) "bytes )"))
    (= mode "skeleton")
    ;; one pr-str per item, joined in one pass (clojure.string/join) — pr-str of the whole vector folds its
    ;; pieces pairwise, re-copying the growing text per item
    (let [txt (str "[" (cs/join " " (map (fn [f] (pr-str (skel-item f))) (rest k/module-form))) "]")]
      (spit out txt)
      (println "wrote" out "mode= skeleton (" (.-length txt) "bytes )"))
    :else
    (let [light?  (some (fn [a] (= a "--light")) args)
          ks?     (some (fn [a] (= a "--keystream")) args)
          ops-at  (second (drop-while (fn [a] (not= a "--ops")) args))
          ;; `--ops <file>`: the runtime-op union the fns windows wrote (`<out>.ops`, one vector each,
          ;; joined by the script) — build-module-ctx's `:used-ops`, in place of the whole-body walk
          used    (when ops-at (vs.core/read-string (slurp ops-at)))
          _       (when (and light? (not (or (= mode "count") (= mode "fns"))))
                    (throw (ex-info "--light is count / fns only: preamble and exports need the synth-import union (--ops)"
                                    {:mode mode})))
          ;; NO restore-w-prefixes: the kernel's sources spell every wasm/ head (restore exists for the wat→vs
          ;; round trip), and restoring is not neutral here — it rewrites sha256.vs's calls to its own
          ;; `rotr` helper into the `wasm/rotr` instruction (the committed kernel.wasm has 0 `i32.rotr`).
          ;; MEASURED: the restore walk is the fragments' fixed cost — interrupted at 30 s inside it
          ;; (mapv -> $vjl -> the kernel's vector conj), and each run's heap near 2 GiB before a window.
          built   (tp/build-module-ctx k/module-form
                                       (let [o (cond used   {:used-ops used}
                                                     light? {:light? true}
                                                     :else  nil)]
                                         (if ks? (assoc (or o {}) :keystream? true) o)))
          frag    (cond
                    (= mode "count")    (str (tp/module-fn-count built))
                    (= mode "preamble") (tp/emit-preamble-str built)
                    (= mode "exports")  (tp/emit-exports-str built)
                    (= mode "fns")      (let [s (vs.core/read-string (nth args 2))
                                              n (vs.core/read-string (nth args 3))]
                                          (spit (str out ".ops") (pr-str (vec (tp/window-runtime-ops built s n))))
                                          (tp/emit-fn-window-str built s n))
                    :else (throw (ex-info (str "unknown mode: " mode) {:mode mode})))]
      (spit out frag)
      (println "wrote" out "mode=" mode "(" (.-length frag) "bytes )"))))
