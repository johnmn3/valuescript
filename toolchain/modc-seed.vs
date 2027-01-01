(ns vs.tool.modc-seed
  "modc-seed — the module translator's C, src/engine/aot/vs-modc-seed.c, made from its ValueScript and held to it. From the
   tree's root:

     bin/vs compile toolchain/modc-seed.vs -o modc-seed.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir \"$PWD::/\" modc-seed.wasm make     writes the file
     src/engine/aot/out/vs-aot --host --inherit-env --dir \"$PWD::/\" modc-seed.wasm check    compares; exit 1 and what
                                                      differs when it is not what the sources make

   (it starts mkdir, wat2wasm and vs-aot: vs.host's :proc, which `vs-aot --host` serves and `vs run` does not.)

   The translator (a module's C, its register code, the interpreter's adapters) is src/engine/emit-c/modc-vs, one wasm module
   written in the spelling of vs.toolchain.modc-surface. The sources are expanded to the wasm DSL, vs.wasm.transpile writes
   that as WAT, wat2wasm (wabt, toolchain/pins.tsv) assembles it, and the translator this engine already has,
   src/engine/aot/out/vs-aot --modc, writes the module as C. So the engine is built from the file alone, by a C compiler: no
   ValueScript, no Java and no older engine is needed to build one.

   The file is `the C`, under two lines: the sha256 of the sources it was made from (test/vs/modc_seed_test.vs compares it with the
   tree's at every run of the suite, so an edit without a make is red there), and VS_MODC_ID, the sha256 of `the C`: which
   translator this is, in the key of every module it translates (vs-aot.c toolchain_id).

   A change to what the translator writes shows in its own C one build later: make, build the engine, make again. `check`
   is the end of that: the engine built from the file writes the file. So it asks first that the engine is the file's
   (<aot>/out/engine.sources), and a pack is made only after it passes (toolchain/engine-prebuilt/build-and-pack.sh)."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as host]
            [vs.toolchain.modc-surface :as sf]
            [vs.toolchain.modc-sources :as src]
            [vs.toolchain.sha256 :as sha256]
            [vs.wasm.transpile :as tp]))

(def aot "src/engine/aot")
(def work ".work/modc-seed")

(defn- fail [& xs] (throw (ex-info (apply str xs) {:modc-seed true})))
(defn- now [] (quot (System/nanoTime) 1000000))

(defn- run! [what argv]
  (let [r (host/proc-run argv {:in :null :out :capture :err :capture})]
    (when-not (= 0 (:exit r)) (fail what " failed (exit " (:exit r) "): " (str/trim (str (:err r) (:out r)))))
    r))

(defn- engine-current!
  "that <aot>/out is built from this tree's translator: its row of the engine's source manifest is the file's sha256"
  []
  (let [manifest (try (slurp (str aot "/out/engine.sources")) (catch Exception _ ""))
        sha (sha256/hex (slurp (str aot "/vs-modc-seed.c")))]
    (when-not (str/includes? manifest sha)
      (fail aot "/out is not built from this tree's vs-modc-seed.c: build the engine first (" aot "/build.c)"))))

(defn- wasm!
  "<work>/modc.wasm from the sources; [functions, ms]"
  []
  (let [t0 (now)
        x (sf/expand (vec (mapcat (fn [f] (sf/read-forms (slurp f))) src/files)))
        ;; the DSL reads a head without a namespace as the op of that name (transpile.vs restore-w-prefixes), so a call of a
        ;; function named `block` would be a block
        _ (doseq [d (:defns x)]
            (when-not (= (list (second d)) (tp/restore-w-prefixes (list (second d))))
              (fail "a function named as an op of the wasm DSL: " (second d))))
        wat (tp/vs-to-wat (sf/module-form x))]
    (run! "mkdir" ["mkdir" "-p" work])
    (spit (str work "/modc.wat") wat)
    (run! "wat2wasm" ["wat2wasm" "--enable-exceptions" (str work "/modc.wat") "-o" (str work "/modc.wasm")])
    [(count (:defns x)) (- (now) t0)]))

(defn- seed-text
  "the file, whole, as this engine's translator writes the sources' module"
  []
  (let [out (str work "/modc.c")]
    (run! "vs-aot --modc" [(str aot "/out/vs-aot") "--modc" (str work "/modc.wasm") out])
    (let [c (slurp out)]
      (str "/* made by toolchain/modc-seed.vs from src/engine/emit-c/modc-vs; edit those. Their sha256: " (src/digest) " */\n"
           "#define VS_MODC_ID \"" (sha256/hex c) "\"\n"
           c))))

(defn- first-difference [a b]
  (loop [n 1 as (str/split-lines a) bs (str/split-lines b)]
    (cond (and (empty? as) (empty? bs)) "their ends"
          (not= (first as) (first bs)) (str "line " n ":\n  the file: " (first as) "\n  the sources: " (first bs))
          :else (recur (inc n) (rest as) (rest bs)))))

(defn- main [verb]
  (let [file (str aot "/vs-modc-seed.c")]
    (case verb
      "make" (let [[n ms] (wasm!) t (seed-text) old (try (slurp file) (catch Exception _ ""))]
               (when-not (= t old) (spit file t))
               (println (str "MODC-SEED " (if (= t old) "unchanged" "made") ": " file ", " (count t) " characters, " n
                             " functions, the module in " ms " ms"
                             (when-not (= t old) "; build the engine, then `check`"))))
      "check" (let [_ (engine-current!) [n ms] (wasm!) t (seed-text) old (slurp file)]
                (when-not (= t old)
                  (fail file " is not what its sources make (`make`, build the engine, `check`): " (first-difference old t)))
                (println (str "MODC-SEED ok: " file " is what its " n " functions make of themselves; the module in " ms " ms")))
      (do (println "usage: modc-seed.wasm make|check, under vs-aot --host, from the tree's root") (System/exit 2)))))

(try
  (main (first *command-line-args*))
  (catch Exception e
    (println (str "MODC-SEED FAIL: " (ex-message e)))
    (System/exit 1)))
