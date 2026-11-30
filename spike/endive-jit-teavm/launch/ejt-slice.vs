(ns vs.tool.ejt-slice
  "ejt-slice — Track B's per-method compile through a RUNNER-NEUTRAL cache: the slice's output (a plain .wasm, no
   imports, any wasm runner can load it) is kept by content, so a method compiled once is never compiled again, on any
   runner (John, 2:31 PM: speed work is runner-neutral; a runner's own AOT format only as an optional layer beside).

     ejt-slice <class-file> <method> <descriptor> --slice <slice.wasm> [--aot-wasmtime] -- <runner argv…>

   THE CACHE: $EJT_SLICE_CACHE, else ${XDG_CACHE_HOME:-$HOME/.cache}/vs/ejt-slice.
   THE KEY:   sha256(\"slice:<sha256 of the slice module>\\nclass:<sha256 of the class file>\\nmethod:<name><desc>\\n\")
              — a changed slice, class or method is a new key, never a stale hit. Entry <cache>/<key>.wasm.
   A MISS runs the slice once on the caller's runner: <runner argv…> with {MODULE} replaced by the slice module and
   {CLASS} {METHOD} {DESC} {OUT} by the class file, method, descriptor and a temporary path in the cache (the runner
   must see host paths as they are, e.g. wasmtime's `--dir /::/`), then publishes the output by rename.
   --aot-wasmtime (OPTIONAL, beside the neutral cache, off by default): {MODULE} becomes the slice module's wasmtime
   image from vs.toolchain.image (made on first use); the runner argv must then accept a precompiled module.

   Prints the cached .wasm's path on stdout; on stderr one line:
     EJT-SLICE hit|miss · key <key> · lookup <ms> ms · run <ms> ms
   Exit 0; the runner's exit when the slice fails (its REFUSED line is its own stderr); 70 no AOT image; 2 usage.
   Run under a host that serves vs.host's :proc family (a miss spawns the runner): `vs-aot --host --inherit-env
   --dir /::/ ejt-slice.wasm …`."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.image :as image]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(defn- err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- now-ms [] (quot (System/nanoTime) 1000000))

(defn cache-dir []
  (or (System/getenv "EJT_SLICE_CACHE")
      (s/join (or (System/getenv "XDG_CACHE_HOME") (s/join (or (System/getenv "HOME") "") ".cache")) "vs/ejt-slice")))

(defn cache-key [slice-sha class-sha method desc]
  (s/sha (str "slice:" slice-sha "\nclass:" class-sha "\nmethod:" method desc "\n")))

(defn- parse [a]
  (let [i (or (first (keep-indexed (fn [j x] (when (= x "--") j)) a)) -1)]
    (when (>= i 3)
      (loop [j 3 o {:class (get a 0) :method (get a 1) :desc (get a 2) :runner (vec (drop (inc i) a))}]
        (cond
          (= j i) (when (and (:slice o) (seq (:runner o))) o)
          (and (= (get a j) "--slice") (< (inc j) i)) (recur (+ j 2) (assoc o :slice (get a (inc j))))
          (= (get a j) "--aot-wasmtime") (recur (inc j) (assoc o :aot true))
          :else nil)))))

(defn- module-for
  "the module the runner loads: the slice itself, or (optional layer) its wasmtime image; nil when no image"
  [o slice-sha]
  (if-not (:aot o)
    (:slice o)
    (let [r (image/lookup (:slice o))]
      (if (= (:rc r) 0) (:path r) (:path (image/make! (:slice o) slice-sha))))))

(defn run [a]
  (if-let [o (parse a)]
    (let [t0 (now-ms)
          slice-sha (s/sha (slurp-bytes (:slice o)))
          k (cache-key slice-sha (s/sha (slurp-bytes (:class o))) (:method o) (:desc o))
          c (cache-dir)
          entry (s/join c (str k ".wasm"))
          t1 (now-ms)]
      (if (s/exists? entry)
        (do (println entry)
            (err "EJT-SLICE hit · key " k " · lookup " (- t1 t0) " ms · run 0 ms")
            0)
        (if-let [m (module-for o slice-sha)]
          (let [_ (s/mkdirs! c)
                tmp (str entry ".tmp-" (now-ms))
                sub {"{MODULE}" m "{CLASS}" (:class o) "{METHOD}" (:method o) "{DESC}" (:desc o) "{OUT}" tmp}
                argv (mapv (fn [x] (get sub x x)) (:runner o))
                t2 (now-ms)
                r (host/proc-run argv {})
                t3 (now-ms)]
            (if (and (= (:exit r) 0) (s/exists? tmp))
              (do (s/rename! tmp entry)
                  (println entry)
                  (err "EJT-SLICE miss · key " k " · lookup " (- t1 t0) " ms · run " (- t3 t2) " ms")
                  0)
              (do (when (s/exists? tmp) (wasi/path-unlink-file tmp))
                  (err "EJT-SLICE miss · key " k " · the slice failed (exit " (:exit r) ")")
                  (if (= (:exit r) 0) 1 (:exit r)))))
          (do (err "ejt-slice: no wasmtime image of " (:slice o)) 70))))
    (do (err "usage: ejt-slice <class-file> <method> <descriptor> --slice <slice.wasm> [--aot-wasmtime] -- <runner argv…>")
        2)))

(let [code (run (vec *command-line-args*))]
  (when (not= code 0) (System/exit code)))
