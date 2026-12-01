(ns ejt.nojdk-test
  "The no-JDK compiler's named tests: endive's JIT compiler (patched by endive-patch/0001..0010 so it needs no
   reflection and no class loading) built by TeaVM's C target into wasm32 (endive-compile.wasm), compiling programs
   it has never seen inside a plain wasm host, then the per-method slice, ejt-link and the linked program — every
   stage a wasm module on a wasm runner, under a 128 MiB cap.

     vs-aot --host --inherit-env --dir /::/ nojdk_test.wasm [<check-name>…]

   (`vs compile spike/endive-jit-teavm/test/nojdk_test.vs -o nojdk_test.wasm` makes the module; run it from the
   repository root.) It spawns its runners, so it runs under a host serving vs.host's :proc family, like
   track_b_test.vs.

   THE CHECKS (each prints PASS|FAIL <name> and its receipts; the last line is `<n> passed, <m> failed`; exit 0 when
   none failed, 1 otherwise, 2 when an input is missing):
     method-table        GenMethodTable --check: the generated MethodTable (ROWS, TYPES) equals what reflection over
                         endive's runtime and wasm jars says (the table is what replaced reflection)
     parity-fib,         endive-compile.wasm on wasmtime compiles the program at one function a class; every class
     parity-mini         file is sha256-equal to the same compiler's output on the JVM (ejt.nojdk.EndiveCompile), the
                         same count (fib 10108, mini-core 10110)
     pipeline-fib,       the wasm-compiled classes -> slice.wasm per unit of units.txt (wasmtime) -> ejt-link.wasm
     pipeline-mini       (wasmtime) -> the linked program prints 196418 / :mini.core/ok on wasmtime and on vs-aot (the
                         first vs-aot run of a module builds its native object)

   INPUTS: test/fixtures.vs with `nojdk` (pinned in test/fixtures/pins.txt: endive's compiler sources jar, the
   endive-compile and slice builds). EJT_FIXTURE_CACHE, EJT_M2, EJT_WORK, JAVA, WASMTIME, VS_AOT as in
   track_b_test.vs; EJT_JOBS the parallel wasi-sdk compiles of the first fixture build (default 2)."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(defn- env [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))
(defn- now-ms [] (quot (System/nanoTime) 1000000))
(def here (let [p (or (System/getenv "PWD") "/")] p))
(defn- abs [p] (if (s/starts? p "/") p (s/join here p)))
(def cache (env "EJT_FIXTURE_CACHE" (str (env "HOME" "/root") "/.cache/ejt-track-b")))
(def work (env "EJT_WORK" (str cache "/work-nojdk")))
(def java (env "JAVA" "java"))
(def wasmtime (env "WASMTIME" "wasmtime"))
(def aot (abs (env "VS_AOT" "spike/chicory-selfhost/aot/out/vs-aot")))
(def ejt (abs "spike/endive-jit-teavm"))

(defn- run [argv & [opts]] (host/proc-run (vec argv) (merge {:out :capture :err :capture :in :null} opts)))
(defn- say [& xs] (println (apply str xs)))
(defn- text [r] (str (:out r) (:err r)))
(defn- last-line [t] (or (last (remove str/blank? (s/text-lines (or t "")))) ""))

(defn- fixtures []
  (s/mkdirs! work)
  (let [fw (str work "/fixtures.wasm")
        c (run [(abs "bin/vs") "compile" (str ejt "/test/fixtures.vs") "-o" fw] {:cwd here})
        r (when (= 0 (:exit c)) (run [aot "--host" "--inherit-env" "--dir" "/::/" fw here "nojdk"]))
        out (s/text-lines (str (:out r)))
        got (into {} (keep (fn [l] (when (s/starts? l "FIXTURE ") (let [[_ n p] (str/split l #" ")] [n p]))) out))]
    (cond (not= 0 (:exit c)) {:error "fixtures.vs did not compile" :lines [(str (:err c))]}
          (not (some #(= "FIXTURES ok" %) out)) {:error "fixtures.vs failed" :lines (concat out [(str (:err r))])}
          :else {:in got})))

(def fx (fixtures))
(def in (or (:in fx) {}))

(def cap ["-W" "exceptions=y" "-W" "max-memory-size=134217728" "--dir" "/::/"])
(def prog-flags ["-W" "threads=y" "-W" "shared-memory=y" "-W" "exceptions=y" "-W" "max-memory-size=134217728"])
(def progs {"fib" {:prog "prog" :want "196418" :classes 10108} "mini" {:prog "mini" :want ":mini.core/ok" :classes 10110}})

(defn- files-under [d]
  (sort (mapcat (fn [n] (let [p (s/join d n)] (if (s/dir? p) (files-under p) [p]))) (s/list-dir d))))
(defn- sums [d] (let [n (inc (count d))] (into {} (map (fn [p] [(subs p n) (s/sha (slurp-bytes p))]) (files-under d)))))
(defn- fresh-dir [p] (when (s/exists? p) (s/rm-tree! p)) (s/mkdirs! p) p)

(defn- wasm-compile! [nm]
  (let [p (get progs nm) out (fresh-dir (str work "/w-" nm)) t0 (now-ms)
        r (run (concat [wasmtime "run"] cap [(get in "endive-compile") (get in (:prog p)) out (get in "shaded") "1"]))]
    {:r r :ms (- (now-ms) t0) :dir out}))

;; ── checks ──────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn method-table []
  (let [r (run [java "-cp" (get in "nojdk-cp") "ejt.nojdk.GenMethodTable" "--check" (get in "runtime-jar") (get in "wasm-jar")])]
    {:ok (= 0 (:exit r)) :lines [(str "  rc " (:exit r) " · " (last-line (text r)))]}))

(def compiled (atom {}))

(defn- parity [nm]
  (let [p (get progs nm)
        w (wasm-compile! nm)
        _ (swap! compiled assoc nm w)
        jd (fresh-dir (str work "/j-" nm)) t0 (now-ms)
        rj (run [java "-cp" (get in "nojdk-cp") "ejt.nojdk.EndiveCompile" (get in (:prog p)) jd (get in "shaded") "1"])
        tj (- (now-ms) t0)
        sw (when (= 0 (:exit (:r w))) (sums (:dir w))) sj (when (= 0 (:exit rj)) (sums jd))
        diff (when (and sw sj) (count (filter (fn [[k v]] (not= v (get sj k))) sw)))
        n-class (count (filter #(str/ends-with? % ".class") (keys (or sw {}))))
        ok (and sw sj (= (count sw) (count sj)) (= 0 diff) (= n-class (:classes p)))]
    {:ok (boolean ok)
     :lines [(str "  wasm: rc " (:exit (:r w)) " " (:ms w) " ms · " (last-line (text (:r w))))
             (str "  jvm:  rc " (:exit rj) " " tj " ms")
             (str "  " (count sw) " files in wasm, " (count sj) " on the JVM, " n-class " classes, " diff " differ")]}))

(defn parity-fib [] (parity "fib"))
(defn parity-mini [] (parity "mini"))

(defn- units [prog]
  (vec (keep (fn [l] (let [[p n d] (str/split (str/trim l) #" ")] (when (and d (= p prog)) {:n n :desc d})))
             (s/text-lines (slurp (str ejt "/test/units.txt"))))))

(defn- pipeline [nm]
  (let [p (get progs nm)
        w (or (get @compiled nm) (wasm-compile! nm))
        gen (:dir w)
        ud (fresh-dir (str work "/u-" nm))
        t0 (now-ms)
        sl (mapv (fn [u] (let [o (str ud "/u-" (:n u) ".wasm")
                               r (run (concat [wasmtime "run"] cap
                                              [(get in "slice") (str gen "/run/endive/$gen/CompiledMachineFuncGroup_" (:n u) ".class")
                                               (str "func_" (:n u)) (:desc u) o "1" gen (get in "rt")]))]
                           {:u u :o o :r r}))
                 (units (:prog p)))
        ts (- (now-ms) t0)
        bad-sl (remove #(= 0 (:exit (:r %))) sl)
        linked (str work "/" nm ".linked.wasm")
        l (run (concat [wasmtime "run"] cap [(get in "ejt-link-wasm") (get in (:prog p)) linked]
                       (map (fn [x] (str (:n (:u x)) "=" (:o x))) sl)))
        t1 (now-ms) rw (run (concat [wasmtime "run"] prog-flags [linked])) t2 (now-ms)
        ra (run [aot "--dir" "/::/" linked]) t3 (now-ms)
        gw (str/trim (str (:out rw))) ga (last-line (:out ra))
        ok (and (= 0 (:exit (:r w))) (seq sl) (empty? bad-sl) (= 0 (:exit l)) (str/includes? (str (:out l)) " 0 refused")
                (= 0 (:exit rw)) (= gw (:want p)) (= 0 (:exit ra)) (= ga (:want p)))]
    {:ok (boolean ok)
     :lines (concat [(str "  endive-compile.wasm: rc " (:exit (:r w)) " " (:ms w) " ms")
                     (str "  slice.wasm: " (count sl) " units, " (count bad-sl) " failed, " ts " ms")
                     (str "  ejt-link.wasm: rc " (:exit l) " · " (last-line (:out l)))
                     (str "  wasmtime: rc " (:exit rw) " printed " (pr-str gw) " " (- t2 t1) " ms")
                     (str "  vs-aot:   rc " (:exit ra) " printed " (pr-str ga) " " (- t3 t2) " ms")]
                    (map (fn [x] (str "  slice func_" (:n (:u x)) " rc " (:exit (:r x)) " · " (last-line (text (:r x))))) bad-sl))}))

(defn pipeline-fib [] (pipeline "fib"))
(defn pipeline-mini [] (pipeline "mini"))

(def checks [["method-table" method-table] ["parity-fib" parity-fib] ["parity-mini" parity-mini]
             ["pipeline-fib" pipeline-fib] ["pipeline-mini" pipeline-mini]])

(defn main []
  (if (:error fx)
    (do (say "INPUT MISSING: " (:error fx)) (doseq [l (:lines fx)] (say "  " l)) 2)
    (let [want (set *command-line-args*)
          sel (if (empty? want) checks (filter #(contains? want (first %)) checks))
          rs (mapv (fn [[n f]] (let [t0 (now-ms) r (try (f) (catch :default e {:ok false :lines [(str "  threw " (ex-message e))]}))]
                                 (say (if (:ok r) "PASS " "FAIL ") n " (" (- (now-ms) t0) " ms)")
                                 (doseq [l (:lines r)] (say l))
                                 r))
                   sel)
          np (count (filter :ok rs)) nf (- (count rs) np)]
      (say np " passed, " nf " failed")
      (if (= 0 nf) 0 1))))

(let [code (main)] (when (not= code 0) (System/exit code)))
