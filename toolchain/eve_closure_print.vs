(ns eve-closure-print
  "eve-closure-print — THE SERVED STREAM's source closure, in require order: the files src/vs/eve_stream.vs's roots
   require, transitively, each after what it requires, each once (vs.main.compose/lib-chain, the native front's own
   walk; what the artifact carries left out, as a compile leaves it out), relative to the tree. With no stream in use (no VS_EVE_STREAM_USE in the walk's context) the walk skips
   nothing eve serves, so this is the list toolchain/eve-closure.txt holds for the roots. Run on the native host with
   the tree readable: vs-aot --host --dir /::/ eve_closure_print.wasm <tree>
   (the front's fs reads absolute paths). ECP_DEBUG=1 (with --inherit-env) prints the walk's inputs on stderr."
  (:require [vs.main.compose :as c]
            [vs.main.build :as b]
            [clojure.string :as str]))

(let [root (or (first *command-line-args*) (System/getenv "VSROOT"))
      ctx (b/table-ctx (c/with-roots (c/context root root {})))   ; the artifact's table: what it carries is no library
      pre (str root "/")
      file (str root "/src/vs/eve_stream.vs")]
  (when (System/getenv "ECP_DEBUG")
    (binding [*out* *err*]
      (println "ROOT" root "FILE?" (c/file? ctx file) "ROOTS" (count (:roots ctx)) (pr-str (take 3 (:roots ctx))))
      (println "REQUIRES" (count (c/requires-of ctx file)) (pr-str (take 3 (c/requires-of ctx file))))
      (println "EVE.ATOM" (pr-str (c/lib-path ctx "eve.atom" (c/file-dialect ctx file) file)))))
  (doseq [f (c/lib-chain ctx file)]
    (println (if (str/starts-with? f pre) (subs f (count pre)) f))))
