(ns vs.tool.ejt-slice
  "ejt-slice — Track B's per-method compile through a RUNNER-NEUTRAL cache: the slice's output (a plain .wasm whose
   imports are plain wasm imports — env.memory/env.*/f.func_M for endive methods — that any wasm runner can bind) is
   kept by content, so a method compiled once is never compiled again, on any runner (John, 2:31 PM: speed work is
   runner-neutral; a runner's own AOT format only as an optional layer beside).

     ejt-slice <class-file> <method> <descriptor> --slice <slice.wasm> [--path <class-dir>]… [--aot-wasmtime]
               -- <runner argv…>

   THE CACHE: $EJT_SLICE_CACHE, else ${XDG_CACHE_HOME:-$HOME/.cache}/vs/ejt-slice.
   EVERY INPUT IS IN THE KEY. The primary key is
     sha256(\"slice:<sha of the slice module>\\nclass:<sha of the class file>\\nmethod:<name><desc>\\npath:<dirs>\\n\")
   and <cache>/<primary>.deps (written on a miss from the slice's <out>.deps) lists `<sha> <path>` for every class
   file the unit read from the class path (endive's CompiledMachineShaded, OpcodeImpl, …). A hit needs every listed
   file to hash as recorded; the entry is <cache>/<sha256(primary \\n manifest)>.wasm — a changed slice, class,
   helper class or method is a new key, never a stale hit. (Not caught: a NEW class file that would shadow a listed
   one from an earlier --path dir; endive writes its generated dir whole per module.)
   STAT MEMO (vs.toolchain.image's): a file's sha is kept at <cache>/memo/<stat>, stat = device.inode.size.mtime-ns,
   so a lookup hashes nothing it has hashed before — the 4.4 MB slice module included.
   A MISS runs the slice once on the caller's runner: <runner argv…> with {MODULE} replaced by the slice module,
   {CLASS} {METHOD} {DESC} {OUT} by the class file, method, descriptor and a temporary path in the cache, and an
   argument {PATHS} by the --path dirs (the runner must see host paths as they are, e.g. wasmtime's `--dir /::/`),
   then publishes the output by rename.
   --aot-wasmtime (OPTIONAL, beside the neutral cache, off by default): {MODULE} becomes the slice module's wasmtime
   image from vs.toolchain.image (made on first use); the runner argv must then accept a precompiled module.

   Prints the cached .wasm's path on stdout; on stderr one line:
     EJT-SLICE hit|miss · key <key> · lookup <ms> ms · run <ms> ms
   Exit 0; the runner's exit when the slice fails (its REFUSED line is its own stderr); 66 the slice module or class
   file cannot be read (relative paths resolve against $PWD); 70 no AOT image; 2 usage.
   Run under a host that serves vs.host's :proc family (a miss spawns the runner): `vs-aot --host --inherit-env
   --dir /::/ ejt-slice.wasm …`."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.image :as image]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(defn- err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- now-ms [] (quot (System/nanoTime) 1000000))

(defn abs
  "p made absolute against $PWD (the host is launched with --inherit-env and --dir /::/, where a relative path
   names nothing: MEASURED 2026-11-30, a relative --slice hashed as nil and its key never moved with the module)"
  [p]
  (if (or (nil? p) (s/starts? p "/")) p (s/join (or (System/getenv "PWD") "/") p)))

(defn cache-dir []
  (abs (or (System/getenv "EJT_SLICE_CACHE")
           (s/join (or (System/getenv "XDG_CACHE_HOME") (s/join (or (System/getenv "HOME") "") ".cache")) "vs/ejt-slice"))))

(defn primary-key [slice-sha class-sha method desc paths]
  (s/sha (str "slice:" slice-sha "\nclass:" class-sha "\nmethod:" method desc "\npath:" (str/join ":" paths) "\n")))

(defn entry-key [primary manifest] (s/sha (str primary "\n" manifest)))

(defn- put!
  "writes text to p by a temporary file and a rename"
  [p text]
  (let [tmp (str p ".tmp-" (now-ms))] (spit tmp text) (s/rename! tmp p)))

(defn file-sha
  "sha256 of the file at p, nil when it is missing; memoized at <cache>/memo/<stat>, so an unchanged file is one stat"
  [c p]
  (when (s/exists? p)
    (if-let [st (image/stat-key p)]
      (let [memo (s/join c (str "memo/" st))]
        (if (s/exists? memo)
          (first (s/text-lines (slurp memo)))
          (let [sha (s/sha (slurp-bytes p))]
            (s/mkdirs! (s/join c "memo"))
            (put! memo (str sha "\n"))
            sha)))
      (s/sha (slurp-bytes p)))))

(defn- manifest-ok?
  "every `<sha> <path>` line of the manifest text still hashes as recorded"
  [c text]
  (every? (fn [l] (let [i (str/index-of l " ")]
                    (and i (= (subs l 0 i) (file-sha c (subs l (inc i)))))))
          (remove str/blank? (s/text-lines text))))

(defn- parse [a]
  (let [i (or (first (keep-indexed (fn [j x] (when (= x "--") j)) a)) -1)]
    (when (>= i 3)
      (loop [j 3 o {:class (get a 0) :method (get a 1) :desc (get a 2) :paths [] :runner (vec (drop (inc i) a))}]
        (cond
          (= j i) (when (and (:slice o) (seq (:runner o)))
                    (-> o (update :class abs) (update :slice abs) (update :paths (fn [ps] (mapv abs ps)))))
          (and (= (get a j) "--slice") (< (inc j) i)) (recur (+ j 2) (assoc o :slice (get a (inc j))))
          (and (= (get a j) "--path") (< (inc j) i)) (recur (+ j 2) (update o :paths conj (get a (inc j))))
          (= (get a j) "--aot-wasmtime") (recur (inc j) (assoc o :aot true))
          :else nil)))))

(defn- module-for
  "the module the runner loads: the slice itself, or (optional layer) its wasmtime image; nil when no image"
  [o slice-sha]
  (if-not (:aot o)
    (:slice o)
    (let [r (image/lookup (:slice o))]
      (if (= (:rc r) 0) (:path r) (:path (image/make! (:slice o) slice-sha))))))

(defn- unlink-if [p] (when (s/exists? p) (wasi/path-unlink-file p)))

(defn- miss! [o c primary slice-sha lookup-ms]
  (if-let [m (module-for o slice-sha)]
    (let [_ (s/mkdirs! c)
          tmp (s/join c (str primary ".tmp-" (now-ms) ".wasm"))
          deps (str tmp ".deps")
          sub {"{MODULE}" m "{CLASS}" (:class o) "{METHOD}" (:method o) "{DESC}" (:desc o) "{OUT}" tmp}
          argv (vec (mapcat (fn [x] (if (= x "{PATHS}") (:paths o) [(get sub x x)])) (:runner o)))
          t2 (now-ms)
          r (host/proc-run argv {})
          t3 (now-ms)]
      (if (and (= (:exit r) 0) (s/exists? tmp))
        (let [listed (if (s/exists? deps) (remove str/blank? (s/text-lines (slurp deps))) [])
              manifest (apply str (map (fn [p] (str (file-sha c p) " " p "\n")) listed))
              k (entry-key primary manifest)
              entry (s/join c (str k ".wasm"))]
          (s/rename! tmp entry)
          (unlink-if deps)
          (put! (s/join c (str primary ".deps")) manifest)
          (println entry)
          (err "EJT-SLICE miss · key " k " · lookup " lookup-ms " ms · run " (- t3 t2) " ms")
          0)
        (do (unlink-if tmp)
            (unlink-if deps)
            (err "EJT-SLICE miss · key " primary " · the slice failed (exit " (:exit r) ")")
            (if (= (:exit r) 0) 1 (:exit r)))))
    (do (err "ejt-slice: no wasmtime image of " (:slice o)) 70)))

(defn run [a]
  (if-let [o (parse a)]
    (let [t0 (now-ms)
          c (cache-dir)
          slice-sha (file-sha c (:slice o))
          class-sha (file-sha c (:class o))
          primary (primary-key slice-sha class-sha (:method o) (:desc o) (:paths o))
          mpath (s/join c (str primary ".deps"))
          manifest (when (s/exists? mpath) (slurp mpath))
          k (when manifest (entry-key primary manifest))
          entry (when (and k (manifest-ok? c manifest))
                  (let [e (s/join c (str k ".wasm"))] (when (s/exists? e) e)))
          t1 (now-ms)]
      (cond
        (nil? slice-sha) (do (err "ejt-slice: cannot read the slice module " (:slice o)) 66)
        (nil? class-sha) (do (err "ejt-slice: cannot read the class file " (:class o)) 66)
        entry
        (do (println entry)
            (err "EJT-SLICE hit · key " k " · lookup " (- t1 t0) " ms · run 0 ms")
            0)
        :else (miss! o c primary slice-sha (- t1 t0))))
    (do (err "usage: ejt-slice <class-file> <method> <descriptor> --slice <slice.wasm> [--path <class-dir>]… "
             "[--aot-wasmtime] -- <runner argv…>")
        2)))

(let [code (run (vec *command-line-args*))]
  (when (not= code 0) (System/exit code)))
