(ns vs.tool.cohost-boot
  "cohost-boot — cohost on the VS kernel, the rig (it replaced cohost-boot/run.sh and cohost-boot/mkslice.py, deleted).
     vs-aot --host --inherit-env --dir /::/ cohost-boot.wasm <vsroot> [slice|build|boot|bench|all] [N…]   (scripts/cohost-boot)
   slice: stock clojure/core.clj (vendor/cohost/resources/cohost/clojure-1.12.0, or COHOST_CORE_CLJ) split into its
   top-level forms, the first N written to .work/cohost-boot/slices/<N>/clojure/core.clj (N >= 9999: slices/all, the
   whole file; default 9999) — mkslice.py's scan, char for char. build: cohost-boot/vs_cohost_boot.vs compiled by the
   FROZEN scripts/vs-wasm-leg as THE SESSION (VS_CLI_HOST=embed VS_CLI_COMPILE=session: eve.host/defcore reaches the
   program through the REPL prelude, vs.repl.embed → vs.http, and only the session expands it) into
   .work/cohost-boot/vs_cohost_boot.wasm, its log build.log. boot: the module run natively (vs-aot, the tree at
   its own absolute path, VS_REPL_ATTACH=1, VS_REPL_PATH the vendored cohost root) with cohost-boot/boot-all.repl on stdin, its
   log boot.log; the VS-COHOST / BOOT: / CHECK: / REPL: lines printed. bench: the boot, then cohost-boot/bench.repl
   (each workload native, over VS's core in the REPL, over the booted stock core; per-workload ratios and the geomean),
   its log bench.log. all (default): slice, build, boot.
   Exit 0 · 1 a stage failed · 2 usage."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as host]
            [vs.toolchain.mintplan :as mp]))

;; ── slice: mkslice.py's forms(), the same scan ─────────────────────────────────────────────────────────────────────
(defn- space? [c] (or (= c 32) (and (>= c 9) (<= c 13)) (and (>= c 28) (<= c 31))))
(defn- alnum? [c] (or (and (>= c 48) (<= c 57)) (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (> c 127)))
(defn- delim? [c] (or (= c 40) (= c 41) (= c 91) (= c 93) (= c 123) (= c 125)))

(defn forms
  "the top-level forms of text t, as mkslice.py reads them: comments and top-level strings skipped, a bracketed form
   from its opening bracket (or the prefix char before it) to its closing one, a bare atom to its delimiter"
  [t]
  (let [n (count t)
        ch (fn [i] (.charCodeAt t i))]
    (loop [i 0 depth 0 start -1 out (transient [])]
      (if (>= i n)
        (persistent! out)
        (let [c (ch i)]
          (cond
            (= c 59)                                                   ; ;
            (recur (loop [i i] (if (and (< i n) (not= (ch i) 10)) (recur (inc i)) i)) depth start out)
            (= c 92)                                                   ; \
            (recur (loop [i (+ i 2)] (if (and (< i n) (alnum? (ch i))) (recur (inc i)) i)) depth start out)
            (= c 34)                                                   ; "
            (recur (inc (loop [i (inc i)] (if (not= (ch i) 34) (recur (inc (if (= (ch i) 92) (inc i) i))) i)))
                   depth start out)
            (or (= c 40) (= c 91) (= c 123))
            (recur (inc i) (inc depth) (if (and (= depth 0) (< start 0)) i start) out)
            (or (= c 41) (= c 93) (= c 125))
            (let [d (dec depth)]
              (if (= d 0)
                (recur (inc i) d -1 (conj! out (subs t start (inc i))))
                (recur (inc i) d start out)))
            (and (= depth 0) (< start 0) (not (space? c)))
            (if (contains? #{35 94 39 96 64 126} c)                    ; # ^ ' ` @ ~ : a prefix, the form follows
              (recur (inc i) depth i out)
              (let [j (loop [j i] (if (and (< j n) (not (space? (ch j))) (not (delim? (ch j)))) (recur (inc j)) j))]
                (recur j depth -1 (conj! out (subs t i j)))))
            :else (recur (inc i) depth start out)))))))

(defn- slice! [vs w ns]
  (let [env (System/getenv "COHOST_CORE_CLJ")
        dflt (str vs "/vendor/cohost/resources/cohost/clojure-1.12.0/clojure/core.clj")
        src (if (and env (not= env "")) env dflt)
        fs (forms (slurp src))
        lines (transient [(str "forms " (count fs))])]
    (println "cohost-boot: slice" src "->" (count fs) "forms")
    (doseq [k ns]
      (let [d (str w "/slices" (if (>= k 9999) "/all" (str "/" k)) "/clojure")]
        (mp/mkdir! (str w "/slices"))
        (mp/mkdir! (subs d 0 (- (count d) 8)))
        (mp/mkdir! d)
        (spit (str d "/core.clj") (str (str/join "\n\n" (take k fs)) "\n"))
        (let [last-form (nth fs (dec (min k (count fs))))]
          (conj! lines (str k " " (str/replace (subs last-form 0 (min 60 (count last-form))) "\n" " "))))))
    (spit (str w "/slice.log") (str (str/join "\n" (persistent! lines)) "\n"))
    0))

;; ── build: the session compile through the frozen leg ──────────────────────────────────────────────────────────────
(defn- build! [vs w]
  (let [roots (str vs "/vendor/cohost/src")
        out (str w "/vs_cohost_boot.wasm")
        log (str w "/build.log")
        r (host/proc-run ["bash" (str vs "/scripts/vs-wasm-leg") "--cli" "compile" "--repl" "--debug" "vs_cohost_boot.vs"
                          "-o" out]
                         {:cwd (str vs "/cohost-boot") :in :null :out :file :out-file log :err :file :err-file (str w "/build.err")
                          :env {"VS_CLI_HOST" "embed" "VS_CLI_COMPILE" "session"
                                "VS_CLJ_ROOTS" roots "VS_HOST_ROOTS" roots
                                "VS_COMPILE_WINDOW_BYTES" "120000" "VS_JAVA_QUOTED" "0"}})]
    (if (and (= 0 (:exit r)) (> (mp/file-size out) 0))
      (do (println "cohost-boot: built" (mp/file-size out) "B") 0)
      (let [err (str (slurp log) (slurp (str w "/build.err")))
            xs (filter (fn [l] (or (str/starts-with? l "X ") (str/starts-with? l "E ") (str/starts-with? l "vs:")))
                       (str/split-lines err))]
        (println "cohost-boot: build failed, exit" (:exit r) "(" log ")")
        (doseq [l (take 20 xs)] (println " " (subs l 0 (min 300 (count l)))))
        1))))

;; ── boot: the module on the native runtime, boot-all.repl on stdin ─────────────────────────────────────────────────
;; The program runtime resolves every file path against the FIRST preopened directory, its leading / stripped
;; (program_runtime.vs $ppath): a guest name is never read. So the root is preopened as `/::/` and boot-all.repl's
;; /valuescript paths (the wasmtime remap run.sh used) are rewritten to this tree's own absolute paths.
;; MEASURED with `--dir <vs>::/valuescript` (2026-12-04): every load-file and require -> "No such file".
(defn- boot! [vs w bench?]
  (let [wasm (str w "/vs_cohost_boot.wasm")
        tag (if bench? "bench" "boot")
        log (str w "/" tag ".log")
        script (str/join "\n" (map (fn [f] (slurp (str vs "/cohost-boot/" f)))
                                   (if bench? ["boot-all.repl" "bench.repl"] ["boot-all.repl"])))
        t0 (System/currentTimeMillis)
        r (host/proc-run [(str vs "/spike/chicory-selfhost/aot/out/vs-aot") "--dir" "/::/"
                          "--env" "VS_REPL_ATTACH=1" "--env" (str "VS_REPL_PATH=" vs "/vendor/cohost/src") wasm]
                         {:in :text :in-text (str/replace script "/valuescript/" (str vs "/"))
                          :out :file :out-file log :err :file :err-file (str w "/" tag ".err")})
        secs (quot (- (System/currentTimeMillis) t0) 1000)
        text (slurp log)
        keep (filter (fn [l] (or (str/includes? l "VS-COHOST") (str/includes? l "BOOT:") (str/includes? l "CHECK:")
                                 (str/includes? l "REPL:") (str/includes? l "BENCH:") (str/includes? l "BOOT-TIME:")
                                 (str/includes? l "Execution error") (str/includes? l "Syntax error")))
                     (str/split-lines text))
        errs (count (filter (fn [l] (or (str/includes? l "Execution error") (str/includes? l "Syntax error"))) keep))
        booted (some (fn [l] (and (str/starts-with? l "BOOT:") (str/includes? l "{:ok"))) keep)]
    (doseq [l keep] (println (subs l 0 (min 300 (count l)))))
    (println "cohost-boot:" tag "exit" (:exit r) "in" secs "s ·" (count (filter (fn [l] (str/includes? l "CHECK:")) keep))
             "CHECK lines ·" (count (filter (fn [l] (and (str/includes? l "CHECK:") (str/includes? l "=> ERR"))) keep))
             "ERR ·" errs "error lines ·" (if booted "booted" "NO BOOT: LINE"))
    ;; a boot that printed no BOOT: line did not boot: the checks then ask stock VS, not the booted core. MEASURED
    ;; (2026-12-04): cohost.boot failed to load, every CHECK still answered, and the rig reported exit 0 · 0 ERR
    (if (and (= 0 (:exit r)) booted (some (fn [l] (str/includes? l "REPL: whole core done")) keep)
             (or (not bench?) (some (fn [l] (str/includes? l "REPL: bench done")) keep)))
      0 1)))

(defn- run [a]
  (let [vs (first a)
        what (or (second a) "all")
        ns (mapv parse-long (drop 2 a))
        ns (if (empty? ns) [9999] ns)]
    (if (or (nil? vs) (not (contains? #{"slice" "build" "boot" "bench" "all"} what)))
      (do (println "usage: cohost-boot <vsroot> [slice|build|boot|bench|all] [N…]") 2)
      (let [w (str vs "/.work/cohost-boot")]
        (mp/mkdir! (str vs "/.work"))
        (mp/mkdir! w)
        (or (some (fn [step] (let [rc (step)] (when (not= rc 0) rc)))
                  (concat (when (contains? #{"build" "all"} what) [(fn [] (build! vs w))])
                          (when (contains? #{"slice" "boot" "bench" "all"} what) [(fn [] (slice! vs w ns))])
                          (when (contains? #{"boot" "all"} what) [(fn [] (boot! vs w false))])
                          (when (= what "bench") [(fn [] (boot! vs w true))])))
            0)))))

(System/exit
 (try (run (vec *command-line-args*))
      (catch Exception e (println (str "cohost-boot: ERROR " (ex-message e))) 1)))
