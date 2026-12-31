(ns vs.tool.cohost-boot
  "cohost-boot — cohost on the VS kernel, the rig (it replaced cohost-boot/run.sh and cohost-boot/mkslice.py, deleted).
     vs-aot --host --inherit-env --dir /::/ cohost-boot.wasm <vsroot> [slice|build|boot|bench|emit|dispatch|bench-emit|bench-aot|all] [N…]   (scripts/cohost-boot)
   slice: stock clojure/core.clj (vendor/cohost/resources/cohost/clojure-1.12.0, or COHOST_CORE_CLJ) split into its
   top-level forms, the first N written to .work/cohost-boot/slices/<N>/clojure/core.clj (N >= 9999: slices/all, the
   whole file; default 9999) — mkslice.py's scan, char for char. build: cohost-boot/vs_cohost_boot.vs compiled by the
   FROZEN scripts/vs-wasm-leg as THE SESSION (VS_CLI_HOST=embed VS_CLI_COMPILE=session: eve.host/defcore reaches the
   program through the REPL prelude, vs.repl.embed → vs.http, and only the session expands it) into
   .work/cohost-boot/vs_cohost_boot.wasm, its log build.log. boot: the module run natively (vs-aot, the tree at
   its own absolute path, VS_REPL_ATTACH=1, VS_REPL_PATH the vendored cohost root) with cohost-boot/boot-all.repl on stdin, its
   log boot.log; the VS-COHOST / BOOT: / CHECK: / REPL: lines printed. bench: the boot, then cohost-boot/bench.repl
   (each workload native, over VS's core in the REPL, over the booted stock core; per-workload ratios and the geomean),
   its log bench.log. emit: the whole core sliced, booted with the recorder on, cohost-boot/emit.repl over the events
   (logs emit-<i>.log, one a chunk of forms side by side, then emit.log assembling them; `emit <k>`: k chunks, default
   4); cohost.core written to vendor/cohost-core/src/cohost/core.vs with vendor/cohost-core/PIN (the
   cohost commit, the sha256 of every input and of the output). bench-emit: cohost.bench's cases recorded through
   cohost's loader over a recorded boot and emitted (cohost-boot/bench-emit.repl); its core must equal the vendored one;
   the program module kept as the stock side. dispatch: the
   vendored core's class dispatchers written again by the emitter's rule, no boot. bench-aot: the stock side, the same cases over VS's core and
   cohost-boot/bench_run.vs joined, compiled by bin/vs and run natively: BENCH lines and the geomean, both sides compiled.
   all (default): slice, build, boot.
   Exit 0 · 1 a stage failed · 2 usage."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.host :as host]
            [vs.file :as file]
            [vs.toolchain.sha256 :as sha]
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

;; ── build: the session compile through the launcher ──────────────────────────────────────────────────────────────
(defn- build! [vs w]
  (let [roots (str vs "/vendor/cohost/src")
        out (str w "/vs_cohost_boot.wasm")
        log (str w "/build.log")
        ;; the native front, not scripts/vs-wasm-leg: the leg takes src/edit's routes for Java shims (java.vs shim-trees has the
        ;; rule and its measure), and the module failed on veil.app.server's js/JSON.stringify (2026-12-24, 2026-12-30)
        r (host/proc-run [(str vs "/bin/vs") "compile" "--repl" "vs_cohost_boot.vs"
                          "-o" out]
                         {:cwd (str vs "/src/hosts/cohost-boot") :in :null :out :file :out-file log :err :file :err-file (str w "/build.err")
                          :env {"VS_CORE" "vs" "VS_CLJ_ROOTS" roots "VS_HOST_ROOTS" roots
                                "VS_COMPILE_WINDOW_BYTES" "120000"}})]
    (if (and (= 0 (:exit r)) (> (mp/file-size out) 0))
      (do (println "cohost-boot: built" (mp/file-size out) "B") 0)
      (let [err (str (slurp log) (slurp (str w "/build.err")))
            xs (filter (fn [l] (or (str/starts-with? l "X ") (str/starts-with? l "E ") (str/starts-with? l "vs:")))
                       (str/split-lines err))]
        (println "cohost-boot: build failed, exit" (:exit r) "(" log ")")
        (doseq [l (take 20 xs)] (println " " (subs l 0 (min 300 (count l)))))
        1))))

;; ── boot / bench / emit: the module on the native runtime, a REPL script on stdin ──────────────────────────────────────
;; The program runtime resolves every file path against the FIRST preopened directory, its leading / stripped
;; (program_runtime.vs $ppath): a guest name is never read. So the root is preopened as `/::/` and the scripts'
;; /valuescript paths (the wasmtime remap run.sh used) are rewritten to this tree's own absolute paths.
;; MEASURED with `--dir <vs>::/valuescript` (2026-12-04): every load-file and require -> "No such file".
(defn- session-start
  "the module spawned natively with the cohost-boot/ scripts `files`, then the text `extra`, on stdin; its log
   <w>/<tag>.log -> {:id :tag :t0}"
  [vs w tag files extra]
  (let [wasm (str w "/vs_cohost_boot.wasm")
        script (str (str/join "\n" (map (fn [f] (slurp (str vs "/src/hosts/cohost-boot/" f))) files)) "\n" (or extra ""))]
    {:tag tag :t0 (System/currentTimeMillis)
     :id (host/proc-spawn [(str vs "/src/engine/aot/out/vs-aot") "--dir" "/::/"
                           "--env" "VS_REPL_ATTACH=1" "--env" (str "VS_REPL_PATH=" vs "/vendor/cohost/src") wasm]
                          {:in :text :in-text (str/replace script "/valuescript/" (str vs "/"))
                           :out :file :out-file (str w "/" tag ".log") :err :file :err-file (str w "/" tag ".err")})}))

(defn- session-end
  "waits for the session s; the kept lines of its log printed. 0 when it exited 0, printed a BOOT: line with the boot's
   map, and printed every line of `done`"
  [vs w s done]
  (let [r (host/proc-wait (:id s))
        tag (:tag s)
        secs (quot (- (System/currentTimeMillis) (:t0 s)) 1000)
        text (slurp (str w "/" tag ".log"))
        keep (filter (fn [l] (or (str/includes? l "VS-COHOST") (str/includes? l "BOOT:") (str/includes? l "CHECK:")
                                 (str/includes? l "REPL:") (str/includes? l "BENCH:") (str/includes? l "BOOT-TIME:")
                                 (str/includes? l "EMIT") (str/includes? l "Execution error") (str/includes? l "Syntax error")))
                     (str/split-lines text))
        errs (count (filter (fn [l] (or (str/includes? l "Execution error") (str/includes? l "Syntax error"))) keep))
        booted (some (fn [l] (and (str/starts-with? l "BOOT:") (str/includes? l "{:ok"))) keep)]
    (doseq [l keep] (println (str "[" tag "] " (subs l 0 (min 300 (count l))))))
    (println "cohost-boot:" tag "exit" (:exit r) "in" secs "s ·" (count (filter (fn [l] (str/includes? l "CHECK:")) keep))
             "CHECK lines ·" (count (filter (fn [l] (and (str/includes? l "CHECK:") (str/includes? l "=> ERR"))) keep))
             "ERR ·" errs "error lines ·" (if booted "booted" "NO BOOT: LINE"))
    (when (not= 0 (:exit r))
      (doseq [l (take-last 3 (str/split-lines (slurp (str w "/" tag ".err"))))] (println (str "[" tag "] stderr: " (subs l 0 (min 300 (count l)))))))
    ;; a boot that printed no BOOT: line did not boot: the checks then ask stock VS, not the booted core. MEASURED
    ;; (2026-12-04): cohost.boot failed to load, every CHECK still answered, and the rig reported exit 0 · 0 ERR
    ;; an Execution error or Syntax error line fails the session: MEASURED before (2026-12-04), every chunk's spit failed
    ;; with `Execution error: … (No such file or directory)` and the session still exited 0 with its done lines printed
    (if (and (= 0 (:exit r)) booted (= 0 errs) (every? (fn [d] (some (fn [l] (str/includes? l d)) keep)) done)) 0 1)))

(defn- session!
  "the module run natively with the cohost-boot/ scripts `files` on stdin (session-start, session-end)"
  [vs w tag files done]
  (session-end vs w (session-start vs w tag files nil) done))

(defn- boot! [vs w bench?]
  (if bench?
    (session! vs w "bench" ["boot-all.repl" "bench.repl"] ["REPL: whole core done" "REPL: bench done"])
    (session! vs w "boot" ["boot-all.repl"] ["REPL: whole core done"])))

;; ── emit: cohost.core as VS source, vendored (specs/cohost-in-vs/PLAN.md K1) ─────────────────────────────────────────
(defn- pin-line [p] (str (sha/hex (file/read-file p)) " " p))

(defn- emit!
  "THE CHUNKED EMIT (cohost-boot/emit.repl): k sessions side by side, the i-th expanding the core's emitting forms
   [i·c, (i+1)·c) (the last open-ended) into <w>/emit-chunk-<i>.edn, then one session reading them back and assembling
   <w>/core.vs; every chunk must report 0 failures"
  [vs w k]
  (let [c (quot (+ 560 (dec k)) k)
        ;; the scripts spell the tree /valuescript/ (session-start rewrites it to this tree's path): an absolute path
        ;; written into them is rewritten too. MEASURED before (2026-12-04): <vs>/.work/… became /home/user/home/user/…,
        ;; every chunk's spit and the assembly's slurp failed, and the assembly wrote a core of 0 forms
        gw (str "/valuescript/" (subs w (inc (count vs))))
        chunk (fn [i] (let [lo (* i c) hi (if (= i (dec k)) 1000000000 (* (inc i) c)) f (str gw "/emit-chunk-" i ".edn")]
                        (str "(def emit-only #{\"cohost.core\"})\n(def emit-range [" lo " " hi "])\n"
                             "(load-file \"/valuescript/src/hosts/cohost-boot/emitter.repl\")\n"
                             "(def chunk-out (mod-body \"cohost.core\"))\n"
                             "(spit \"" f "\" (pr-str chunk-out))\n"
                             "(println \"EMIT: chunk " i " [" lo " " hi ") forms\" (count chunk-out) \"failures\" (count @emit-failures) (pr-str (map def-name @emit-failures)))\n"
                             "(println \"REPL: emit chunk done\")\n")))
        ss (mapv (fn [i] (session-start vs w (str "emit-" i) ["emit.repl"] (chunk i))) (range k))
        rcs (mapv (fn [i s] (session-end vs w s ["REPL: emit chunk done" "failures 0 ()"])) (range k) ss)
        _ (println "cohost-boot: emit chunks" (pr-str rcs))
        files (mapv (fn [i] (str gw "/emit-chunk-" i ".edn")) (range k))
        ;; the forms the chunks expanded, from their own lines: the assembly must read back exactly that many
        expected (reduce + (map (fn [i] (let [l (some (fn [l] (when (str/starts-with? l "EMIT: chunk ") l))
                                                      (str/split-lines (slurp (str w "/emit-" i ".log"))))
                                              x (when l (second (str/split l #" forms ")))]
                                          (or (when x (parse-long (first (str/split x #" ")))) 0)))
                                (range k)))
        asm (str "(def emit-only #{\"cohost.core\"})\n(def emit-range nil)\n"
                 "(load-file \"/valuescript/src/hosts/cohost-boot/emitter.repl\")\n"
                 "(def bodies {\"cohost.core\" (vec (map second (sort-by first (mapcat (fn [f] (read-string (slurp f))) "
                 (pr-str files) "))))})\n"
                 "(println \"EMIT: assembled\" (count (get bodies \"cohost.core\")) \"forms from " k " chunks\")\n"
                 "(load-file \"/valuescript/src/hosts/cohost-boot/emitter-tail.repl\")\n"
                 "(println \"REPL: emit done s\" (quot (- (cohost.vs-boot/now-ns) emit-t0) 1000000000))\n")]
    (if (every? zero? rcs)
      (session-end vs w (session-start vs w "emit" ["emit.repl"] asm)
                   ["REPL: emit done" "EMIT: written" "EMIT: failures 0 ()" (str "EMIT: assembled " expected " forms")])
      (do (println "cohost-boot: emit failed in a chunk (" (str w "/emit-<i>.log") ")") 1))))

;; ── dispatch: the emitted core's class dispatchers alone ────────────────────────────────────────────────────────────
;; The is$<class> and cast$<class> lines at the head of cohost.core say nothing about the recorded boot: each is the
;; emitter's rule (emitter-tail.repl dispatcher-def) over a class name the body uses. This writes them again by that rule
;; from the vendored core itself, every other byte kept, when the rule alone moved. (`emit` needs the rig's REPL module,
;; whose compile fails at this commit: `Unable to resolve symbol: js/JSON.stringify`, 2026-12-24.) PIN: the rule's file,
;; this tool and the output move; the boot's inputs stay the ones it was recorded over.
(defn- dispatch-line
  "the line `l` of cohost.core as emitter-tail.repl dispatcher-def writes it now; any other line itself"
  [l]
  (if-let [[_ kind nm cls] (re-matches #"\(def (is|cast)\$(\S+) \((?:fn \[x\] \(cohost\.shim/(?:instance-of\?|check-cast)|cohost\.shim/(?:instance|cast)-fn) \(quote ([^()\s]+)\)(?: x\))?\)\)" l)]
    (str "(def " kind "$" nm " (cohost.shim/" (if (= kind "is") "instance-fn" "cast-fn") " (quote " cls ")))")
    l))

(defn- dispatch! [vs]
  (let [core (str vs "/vendor/cohost-core/src/cohost/core.vs") pin (str vs "/vendor/cohost-core/PIN")
        ls (str/split (slurp core) #"\n" -1)
        out (mapv dispatch-line ls)
        head? (fn [l] (or (str/starts-with? l "(def is$") (str/starts-with? l "(def cast$")))
        heads (count (filter head? ls))
        by-rule (count (filter (fn [l] (and (head? l) (or (str/includes? l " (cohost.shim/instance-fn ") (str/includes? l " (cohost.shim/cast-fn ")))) out))]
    (println "cohost-boot: dispatch" heads "class dispatchers," (count (filter true? (map not= ls out))) "rewritten")
    (if (not= heads by-rule)
      (do (println "cohost-boot: dispatch:" (- heads by-rule) "dispatcher lines are not of the emitter's shape") 1)
      (let [sha (fn [p] (subs (pin-line p) 0 64))]
        (spit core (str/join "\n" out))
        (spit pin (str/join "\n"
                            (map (fn [l]
                                   (cond (str/ends-with? l "cohost-boot/emitter-tail.repl")
                                         (str (sha (str vs "/src/hosts/cohost-boot/emitter-tail.repl")) " src/hosts/cohost-boot/emitter-tail.repl")
                                         (str/ends-with? l " toolchain/cohost-boot.vs") (str (sha (str vs "/toolchain/cohost-boot.vs")) " toolchain/cohost-boot.vs")
                                         (str/ends-with? l "core.vs (output)") (str (sha core) " vendor/cohost-core/src/cohost/core.vs (output)")
                                         :else l))
                                 (str/split (slurp pin) #"\n" -1))))
        0))))

(defn- vendor-core!
  "<w>/core.vs (emit!) written to vendor/cohost-core/src/cohost/core.vs with vendor/cohost-core/PIN"
  [vs w]
  (let [out (str w "/core.vs")]
      (let [d (str vs "/vendor/cohost-core")
            core (slurp out)
            cpin (some (fn [l] (when (str/starts-with? l "commit ") (subs l 7))) (str/split-lines (slurp (str vs "/vendor/cohost/PIN"))))
            rel (fn [p] (subs p (inc (count vs))))
            inputs ["vendor/cohost/resources/cohost/clojure-1.12.0/clojure/core.clj" "src/hosts/cohost-boot/emit.repl"
                    "src/hosts/cohost-boot/emitter.repl" "src/hosts/cohost-boot/emitter-tail.repl" "src/hosts/cohost-boot/lib.repl"
                    "src/hosts/cohost-boot/vs_cohost_boot.vs" "toolchain/cohost-boot.vs" "src/vs/kernel/wasm/valuescript.wasm"]]
        (mp/mkdir! d) (mp/mkdir! (str d "/src")) (mp/mkdir! (str d "/src/cohost"))
        (spit (str d "/src/cohost/core.vs") core)
        (spit (str d "/PIN")
              (str "# vendor/cohost-core/PIN — written by `scripts/cohost-boot <vs> emit` (toolchain/cohost-boot.vs emit!): cohost.core\n"
                   "# is GENERATED, never edited — stock clojure/core.clj booted by cohost (vendor/cohost, the commit below) on the VS\n"
                   "# kernel with the boot recorder on, then cohost-boot/emit.repl over the events. The sha256 of every input (paths\n"
                   "# under the tree; the builder is the shipped pair that ran the boot) and of the output. Re-emit when one moves.\n"
                   "cohost " cpin "\n"
                   (str/join "\n" (map (fn [p] (let [l (pin-line (str vs "/" p))] (str (subs l 0 64) " " p))) inputs)) "\n"
                   (subs (pin-line (str d "/src/cohost/core.vs")) 0 64) " vendor/cohost-core/src/cohost/core.vs (output)\n"))
        (println "cohost-boot: emitted" (count core) "chars ->" (rel (str d "/src/cohost/core.vs")) "· PIN written")
        0)))

;; ── bench-emit / bench-aot: the bench with both sides compiled (specs/cohost-in-vs/PLAN.md K5) ──────────────────────
(def ^:private prog-mark "\n\n;; ── cohost-bench.cases (recorded) ──\n")

(defn- bench-emit! [vs w]
  (let [rc (session! vs w "bench-emit" ["bench-emit.repl"] ["REPL: bench-emit done" "EMIT: failures 0 "])
        out (str w "/bench_stock.vs")]
    (if (not= rc 0)
      (do (println "cohost-boot: bench-emit failed (" (str w "/bench-emit.log") ")") 1)
      (let [t (slurp out)
            i (.indexOf t prog-mark)
            core (when (>= i 0) (subs t 0 i))
            vend (slurp (str vs "/vendor/cohost-core/src/cohost/core.vs"))]
        (cond (< i 0) (do (println "cohost-boot: bench-emit wrote no cohost-bench.cases module") 1)
              ;; the program's run must not have changed the core it compiles against
              (not= core vend) (do (println "cohost-boot: bench-emit's cohost.core differs from vendor/cohost-core (" (count core) "vs"
                                            (count vend) "chars): re-emit the core, or the program refers names it lacks") 1)
              :else (do (spit (str w "/bench_stock_program.vs") (str/replace (subs t (+ i (count prog-mark))) "(ns cohost-bench.cases" "(ns cohost-bench.stock"))
                        (println "cohost-boot: bench-emit: the core is vendor/cohost-core's, byte for byte; the stock side ->" (str w "/bench_stock_program.vs"))
                        0))))))

(defn- bench-aot! [vs w]
  (let [src (str w "/bench_aot.vs")
        wasm (str w "/bench_aot.wasm")
        host (str/replace (slurp (str w "/bench_cases.vs")) "(ns cohost-bench.cases)" "(ns cohost-bench.host)")
        _ (spit src (str ";; GENERATED by scripts/cohost-boot <vs> bench-aot: the stock side (bench-emit), the host side, the driver\n"
                         (slurp (str w "/bench_stock_program.vs")) "\n\n" host "\n\n" (slurp (str vs "/src/hosts/cohost-boot/bench_run.vs"))))
        t0 (System/currentTimeMillis)
        c (host/proc-run [(str vs "/bin/vs") "compile" src "-o" wasm]
                         {:cwd w :in :null :out :file :out-file (str w "/bench-aot.compile.log") :err :file :err-file (str w "/bench-aot.compile.err")})
        csecs (quot (- (System/currentTimeMillis) t0) 1000)]
    (println "cohost-boot: bench-aot compile exit" (:exit c) "in" csecs "s")
    (if (not= 0 (:exit c))
      (do (doseq [l (take 20 (str/split-lines (str (slurp (str w "/bench-aot.compile.log")) (slurp (str w "/bench-aot.compile.err")))))]
            (println " " (subs l 0 (min 300 (count l)))))
          1)
      (let [r (host/proc-run [(str vs "/src/engine/aot/out/vs-aot") "--dir" "/::/" wasm]
                             {:in :null :out :file :out-file (str w "/bench-aot.log") :err :file :err-file (str w "/bench-aot.err")})
            ls (str/split-lines (slurp (str w "/bench-aot.log")))]
        (doseq [l ls] (when (or (str/starts-with? l "BENCH:") (str/starts-with? l "REPL:")) (println l)))
        (println "cohost-boot: bench-aot run exit" (:exit r))
        (if (and (= 0 (:exit r)) (some (fn [l] (= l "REPL: bench done")) ls)) 0 1)))))

(defn- run [a]
  (let [vs (first a)
        what (or (second a) "all")
        ns (mapv parse-long (drop 2 a))
        ns (if (empty? ns) [9999] ns)]
    (if (or (nil? vs) (not (contains? #{"slice" "build" "boot" "bench" "emit" "dispatch" "bench-emit" "bench-aot" "all"} what)))
      (do (println "usage: cohost-boot <vsroot> [slice|build|boot|bench|emit|dispatch|bench-emit|bench-aot|all] [N…]") 2)
      (let [w (str vs "/.work/cohost-boot")]
        (mp/mkdir! (str vs "/.work"))
        (mp/mkdir! w)
        (or (some (fn [step] (let [rc (step)] (when (not= rc 0) rc)))
                  (concat (when (contains? #{"build" "all"} what) [(fn [] (build! vs w))])
                          (when (contains? #{"slice" "boot" "bench" "emit" "bench-emit" "all"} what)
                            [(fn [] (slice! vs w (if (contains? #{"emit" "bench-emit"} what) [9999] ns)))])
                          (when (contains? #{"boot" "all"} what) [(fn [] (boot! vs w false))])
                          (when (= what "bench") [(fn [] (boot! vs w true))])
                          (when (= what "emit") [(fn [] (emit! vs w (if (and (seq (drop 2 a)) (< (first ns) 9999)) (first ns) 4)))
                                                 (fn [] (vendor-core! vs w))])
                          (when (= what "dispatch") [(fn [] (dispatch! vs))])
                          (when (= what "bench-emit") [(fn [] (bench-emit! vs w))])
                          (when (= what "bench-aot") [(fn [] (bench-aot! vs w))])))
            0)))))

(System/exit
 (try (run (vec *command-line-args*))
      (catch Exception e (println (str "cohost-boot: ERROR " (ex-message e))) 1)))
