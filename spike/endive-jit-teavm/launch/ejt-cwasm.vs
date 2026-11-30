(ns vs.tool.ejt-cwasm
  "ejt-cwasm — Track B's launcher: runs a TeaVM-built module (the TeaVM-in-wasm compiler, or the per-method slice)
   from its PRECOMPILED IMAGE, the .cwasm Track A's cache law keeps (vs.toolchain.image, the port of
   scripts/wasm-image — nothing new decided here):
     the cache   $VS_IMAGE_CACHE, else ${XDG_CACHE_HOME:-$HOME/.cache}/vs-session/images
     the key     <module sha256>-<wasmtime version>-<commit>-<machine>.cwasm, its .key beside it
     the check   the key names this host, the image's bytes hash to the key, wasmtime deserializes it
   A module with no image is precompiled on first run (`wasmtime compile`, published by rename) and then run; a
   refused image is rebuilt. The run is `wasmtime run --allow-precompiled` with the image's own engine flags.

     ejt-cwasm <module.wasm> [--max-memory <bytes>] [--dir <host>::<guest>]… [-- <args…>]

   One line on stderr, after the run:
     EJT-CWASM hit|made|remade · lookup <ms> · make <ms> · run <ms> · image <path>
   Exit: the module's exit; 70 when no image can be made (wasmtime's refusal on stderr); 2 usage.
   Run under a host that serves vs.host's :proc family: `vs-aot --host --inherit-env --dir /::/ ejt-cwasm.wasm …`."
  {:vs/lang true}
  (:require [vs.toolchain.image :as image]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(defn- err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- now-ms [] (quot (System/nanoTime) 1000000))

(defn- parse
  "-> {:module m :max-memory n-or-nil :dirs [..] :args [..]}, nil on a usage error"
  [a]
  (when (seq a)
    (loop [i 1 o {:module (get a 0) :dirs [] :args []}]
      (if (>= i (count a))
        o
        (let [x (get a i)]
          (cond
            (= x "--") (assoc o :args (vec (drop (inc i) a)))
            (and (= x "--max-memory") (< (inc i) (count a))) (recur (+ i 2) (assoc o :max-memory (get a (inc i))))
            (and (= x "--dir") (< (inc i) (count a))) (recur (+ i 2) (update o :dirs conj (get a (inc i))))
            :else nil))))))

(defn- image-of!
  "the image of module m: [path how lookup-ms make-ms], or [nil error-text]"
  [m]
  (let [t0 (now-ms)
        r (image/lookup m)
        t1 (now-ms)]
    (if (= (:rc r) 0)
      [(:path r) "hit" (- t1 t0) 0]
      (let [_ (when (= (:rc r) 2) (err (:why r)))
            made (image/make! m (s/sha (slurp-bytes m)))
            t2 (now-ms)]
        (if (:path made)
          [(:path made) (if (= (:rc r) 2) "remade" "made") (- t1 t0) (- t2 t1)]
          [nil (:error made)])))))

(defn run
  [a]
  (if-let [o (parse a)]
    (let [[path how lookup-ms make-ms] (image-of! (:module o))]
      (if (nil? path)
        (do (err "ejt-cwasm: no image of " (:module o) ": " how) 70)
        (let [argv (vec (concat ["wasmtime" "run" "--allow-precompiled"] image/flags
                                (when (:max-memory o) ["-W" (str "max-memory-size=" (:max-memory o))])
                                (mapcat (fn [d] ["--dir" d]) (:dirs o))
                                [path] (:args o)))
              t0 (now-ms)
              r (host/proc-run argv {})
              run-ms (- (now-ms) t0)]
          (err "EJT-CWASM " how " · lookup " lookup-ms " ms · make " make-ms " ms · run " run-ms " ms · image " path)
          (:exit r))))
    (do (err "usage: ejt-cwasm <module.wasm> [--max-memory <bytes>] [--dir <host>::<guest>]… [-- <args…>]") 2)))

(let [code (run (vec *command-line-args*))]
  (when (not= code 0) (System/exit code)))
