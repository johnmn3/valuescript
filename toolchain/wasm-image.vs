(ns vs.tool.wasm-image
  "wasm-image — THE IMAGE (vs.toolchain.image; the port of scripts/wasm-image, its verbs, output and exit codes):
     wasm-image dir                    the cache directory
     wasm-image host                   this host's key: <wasmtime version>-<commit>-<machine>
     wasm-image make <module> <sha>    precompile <module> (whose sha256 is <sha>) into the cache; prints the image's
                                       path. rc 1 when wasmtime refuses the module (its stderr on stderr)
     wasm-image path <module>          the image of <module> when one stands and checks out, rc 0; nothing and rc 1 when
                                       none exists; nothing and rc 2 when one exists and is refused (IMAGE-REFUSED on
                                       stderr)
   Run under a host that serves vs.host's :proc family: `vs-aot --host --dir /::/ wasm-image.wasm <verb> …`." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.image :as image]))

(defn- err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- run [a]
  (let [verb (get a 0)]
    (cond
      (and (= verb "dir") (= (count a) 1)) (do (println (image/image-dir)) 0)
      (and (= verb "host") (= (count a) 1)) (if-let [h (image/host-key)] (do (println h) 0) (do (println) 1))
      (and (= verb "make") (= (count a) 3))
      (let [r (image/make! (get a 1) (get a 2))]
        (if (:path r) (do (println (:path r)) 0) (do (when (not= (:error r) "") (binding [*out* *err*] (print (:error r)))) 1)))
      (and (= verb "path") (= (count a) 2))
      (let [r (image/lookup (get a 1))]
        (case (:rc r) 0 (do (println (:path r)) 0) 2 (do (err (:why r)) 2) 1))
      (= verb "make") (do (err "usage: wasm-image make <module> <sha256>") 2)
      (= verb "path") (do (err "usage: wasm-image path <module>") 2)
      :else (do (err "usage: wasm-image dir | host | make <module> <sha256> | path <module>") 2))))

(let [code (run (vec *command-line-args*))]
  (when (not= code 0) (System/exit code)))
