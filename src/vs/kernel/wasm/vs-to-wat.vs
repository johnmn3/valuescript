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
   emitted text is the plaintext build, byte-identical to before." {:vs/lang true}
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
      (println "wrote" out "(" (count wat) "bytes )"))
    (= mode "census")
    ;; <output> census <defns-out>: THE KERNEL'S CENSUS INPUT, for the WAT-free kernel leg (toolchain/vs-build.vs) —
    ;; <output> the module's CONTEXT (every item as it is, every defn cut to its signature: head, name, opts, params;
    ;; what toolchain/kernel-encode reads for a defn's index space and toolchain/kernel-assemble for the module's
    ;; items, wat-port.vs `plan --context`'s shape), <defns-out> each defn in full, one a line. Unlike the skeleton no
    ;; global's value is zeroed: so every printed item and defn is read back here and compared with the form it was
    ;; printed from, and one that does not read back equal (the skeleton's lossy bigint / float literals) is named and
    ;; refuses the census (exit 1) rather than reach the encoder changed.
    ;; THE ONE MEMORY: a memory op's `:memory <name>` naming the module's one memory (its memory import's `:as`) is
    ;; dropped from the defns' text — memory 0, the only memory transpile and the encoder write (2,772 ops spell it,
    ;; `:memory data`, MEASURED 2026-12-08). The census's encoder is the installed pair's vs.wasm.encode, and
    ;; encode.vs refuses the option (a fix to it reaches the census only with the landing that serves it). A second memory, or a
    ;; `:memory` naming anything else, refuses the census.
    (let [items (rest k/module-form)
          mems (keep (fn [f] (when (and (list? f) (= (first f) 'wasm/import) (some (fn [x] (= x :memory)) f))
                               (second (drop-while (fn [x] (not= x :as)) f))))
                     items)
          mem0 (first mems)
          dropped (atom 0)
          strip (fn strip [f]
                  (cond (list? f) (apply list (loop [xs (seq f) acc []]
                                                (cond (nil? xs) acc
                                                      (and (= (first xs) :memory) (next xs) (= (second xs) mem0))
                                                      (do (swap! dropped inc) (recur (nnext xs) acc))
                                                      :else (recur (next xs) (conj acc (strip (first xs)))))))
                        (vector? f) (mapv strip f)
                        :else f))
          defn? (fn [f] (and (list? f) (or (= (first f) 'wasm/defn) (= (first f) 'wasm/defn-))))
          cut (fn [f] (if (defn? f) (skel-item f) f))
          ctx-items (map cut items)
          ctx (str "(wasm/module " (cs/join " " (map pr-str ctx-items)) ")")
          defs (doall (map strip (filter defn? items)))
          lines (map pr-str defs)
          other (filter (fn [l] (cs/includes? l ":memory ")) lines)
          _ (when (or (> (count mems) 1) (seq other))
              (println (str "CENSUS-INPUT REFUSED: memories " (pr-str (vec mems)) " · defns naming another " (count other)))
              (System/exit 1))
          nl (filter (fn [l] (cs/includes? l "\n")) lines)
          lossy (keep (fn [[f l]] (when (not= f (read-string l)) (second f))) (map vector defs lines))
          ctx-lossy (keep (fn [[f g]] (when (not= f g) (if (defn? f) (second f) (take 2 f)))) (map vector ctx-items (rest (read-string ctx))))]
      (spit out ctx)
      (spit (nth args 2) (cs/join "\n" lines))
      (println (str "CENSUS-INPUT: items " (count items) " · defns " (count defs) " · context " (count ctx) " B · lossy "
                    (+ (count lossy) (count ctx-lossy)) " · multi-line " (count nl) " · one memory " mem0 " (dropped " @dropped ")"))
      (doseq [x (concat lossy ctx-lossy)] (println (str "LOSSY " (pr-str x))))
      (when (or (seq lossy) (seq ctx-lossy) (seq nl)) (System/exit 1)))
    (= mode "skeleton")
    ;; one pr-str per item, joined in one pass (clojure.string/join) — pr-str of the whole vector folds its
    ;; pieces pairwise, re-copying the growing text per item
    (let [txt (str "[" (cs/join " " (map (fn [f] (pr-str (skel-item f))) (rest k/module-form))) "]")]
      (spit out txt)
      (println "wrote" out "mode= skeleton (" (count txt) "bytes )"))
    :else
    (let [light?  (some (fn [a] (= a "--light")) args)
          ks?     (some (fn [a] (= a "--keystream")) args)
          ops-at  (second (drop-while (fn [a] (not= a "--ops")) args))
          ;; `--ops <file>`: the runtime-op union the fns windows wrote (`<out>.ops`, one vector each,
          ;; joined by the script) — build-module-ctx's `:used-ops`, in place of the whole-body walk
          used    (when ops-at (read-string (slurp ops-at)))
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
                    (= mode "fns")      (let [s (read-string (nth args 2))
                                              n (read-string (nth args 3))]
                                          (spit (str out ".ops") (pr-str (vec (tp/window-runtime-ops built s n))))
                                          (tp/emit-fn-window-str built s n))
                    :else (throw (ex-info (str "unknown mode: " mode) {:mode mode})))]
      (spit out frag)
      (println "wrote" out "mode=" mode "(" (count frag) "bytes )"))))
