(ns vs.vs-module-test
  "vs.module's named tests: a guest loads new modules at run time through VS's own runner (vs-load serving the
   vs.module imports load, call, free: aot/vs-module.h), which compiles each to native code on load (vs-aot --build),
   instantiates and links it, and calls its exports.

     vs-aot --host --inherit-env --dir /::/ vs_module_test.wasm [<check-name>…]

   (`vs compile spike/chicory-selfhost/aot/test/vs-module/vs_module_test.vs -o vs_module_test.wasm`; run from the
   repository root, the engine built: aot/out/vs-aot.)

   THE CHECKS (PASS|FAIL <name> and receipts; last line `<n> passed, <m> failed`; exit 0 / 1, 2 an input missing):
     load-call-fib        guest loads fiblib.wasm (built here from fiblib.c), calls fib(27) = 196418, add64 on i64
                          cells, half (f64 result) and third (f32 result); the refusals are their statuses: a float
                          parameter 3, a missing export 1, a wrong count 2
     trap-contained       fiblib's boom traps inside call: status 4, and the guest goes on (the next call returns 0)
     link-by-name         plus.wasm imports fiblib.fib and fiblib.bump from the instance loaded under the name
                          \"fiblib\": fib_plus1(10) = 56, and the two share fiblib's state (bump 1, then bump2 3); a
                          second load under a taken name is -4
     free                 free 0, again -1, a freed handle's call 1, the name reusable after free
     runtime-compiled-fib the fib program compiled with no JDK (endive-compile.wasm -> slice.wasm -> ejt-link.wasm,
                          the inputs of spike/endive-jit-teavm/test/fixtures.vs nojdk) is loaded by the guest at run
                          time, built to native code on that load, and its _start called: it prints 196418, call
                          returns 256 (its proc_exit(0))

   INPUTS: fixtures.vs nojdk (wasi-sdk 27, endive-compile.wasm, slice.wasm, ejt-link.wasm, the fib program).
   EJT_FIXTURE_CACHE as there; VSM_WORK scratch (default <cache>/work-vs-module); WASMTIME, VS_AOT."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(defn- env [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))
(defn- now-ms [] (quot (System/nanoTime) 1000000))
(def here (let [p (or (System/getenv "PWD") "/")] p))
(defn- abs [p] (if (s/starts? p "/") p (s/join here p)))
(def cache (env "EJT_FIXTURE_CACHE" (str (env "HOME" "/root") "/.cache/ejt-track-b")))
(def work (env "VSM_WORK" (str cache "/work-vs-module")))
(def wasmtime (env "WASMTIME" "wasmtime"))
(def aot (abs (env "VS_AOT" "spike/chicory-selfhost/aot/out/vs-aot")))
(def src (abs "spike/chicory-selfhost/aot/test/vs-module"))
(def ejt (abs "spike/endive-jit-teavm"))

(defn- run [argv & [opts]] (host/proc-run (vec argv) (merge {:out :capture :err :capture :in :null} opts)))
(defn- say [& xs] (println (apply str xs)))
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

(def cap ["-W" "exceptions=y" "-W" "max-memory-size=134217728" "--dir" "/::/"])

(defn- clang [in & args] (run (concat [(str (get in "wasi-sdk") "/bin/clang") "--target=wasm32-wasip1" "-O2"] args)))

(defn- inputs
  "builds fiblib.wasm, plus.wasm, guest.wasm with wasi-sdk, and the fib program with no JDK; -> {paths} or {:error}"
  [in]
  (let [fl (str work "/fiblib.wasm") pl (str work "/plus.wasm") gu (str work "/guest.wasm")
        c1 (clang in "-nostdlib" "-Wl,--no-entry" "-o" fl (str src "/fiblib.c"))
        c2 (clang in "-nostdlib" "-Wl,--no-entry" "-Wl,--allow-undefined" "-o" pl (str src "/plus.c"))
        c3 (clang in "-Wl,--allow-undefined" "-o" gu (str src "/guest.c"))
        gen (str work "/gen-fib") ud (str work "/units-fib") linked (str work "/fib.linked.wasm")
        _ (doseq [d [gen ud]] (when (s/exists? d) (s/rm-tree! d)) (s/mkdirs! d))
        t0 (now-ms)
        e (run (concat [wasmtime "run"] cap [(get in "endive-compile") (get in "prog") gen (get in "shaded") "1"]))
        us (vec (keep (fn [l] (let [[p n d] (str/split (str/trim l) #" ")] (when (and d (= p "prog")) [n d])))
                      (s/text-lines (slurp (str ejt "/test/units.txt")))))
        sl (mapv (fn [[n d]] (let [o (str ud "/u-" n ".wasm")]
                               [(run (concat [wasmtime "run"] cap
                                             [(get in "slice") (str gen "/run/endive/$gen/CompiledMachineFuncGroup_" n ".class")
                                              (str "func_" n) d o "1" gen (get in "rt")]))
                                (str n "=" o)]))
                 us)
        l (run (concat [wasmtime "run"] cap [(get in "ejt-link-wasm") (get in "prog") linked] (map second sl)))
        t1 (now-ms)]
    (cond (not (every? #(= 0 (:exit %)) [c1 c2 c3])) {:error (str "wasi-sdk clang failed: " (:err c1) (:err c2) (:err c3))}
          (not (and (= 0 (:exit e)) (every? #(= 0 (:exit (first %))) sl) (= 0 (:exit l))))
          {:error (str "the no-JDK compile of fib failed: " (last-line (str (:out e) (:err e))) " · " (last-line (:out l)))}
          :else {:fiblib fl :plus pl :guest gu :program linked
                 :lines [(str "  no-JDK compile of fib: " (count sl) " units, " (- t1 t0) " ms · " (last-line (:out l)))]})))

(def fx (fixtures))
(def ins (when-let [in (:in fx)] (inputs in)))

(def guest-run
  (delay (let [t0 (now-ms)
               r (run [aot "--dir" "/::/" (:guest ins) (:fiblib ins) (:plus ins) (:program ins)])]
           (assoc r :ms (- (now-ms) t0)
                    :lines (into {} (keep (fn [l] (let [[k & vs] (str/split (str/trim l) #" ")]
                                                    (when (and k (seq vs)) [k (str/join " " vs)])))
                                          (s/text-lines (str (:out r)))))))))

(defn- expect [pairs]
  (let [g @guest-run
        rows (mapv (fn [[k want]] (let [got (get (:lines g) k)] {:ok (= got want) :line (str "  " k ": " (pr-str got) (when (not= got want) (str " (want " (pr-str want) ")")))}))
                   pairs)]
    {:ok (and (= 0 (:exit g)) (every? :ok rows) (contains? (set (s/text-lines (str (:out g)))) "guest-done"))
     :lines (concat [(str "  guest under vs-aot: rc " (:exit g) " " (:ms g) " ms")] (map :line rows))}))

(defn load-call-fib []
  (expect [["load-fiblib" "0"] ["call-fib" "0 196418"] ["call-add64" "0 4294967295"] ["call-half" "0 0.5"]
           ["call-third" "0 0.333333"] ["call-scale" "3"] ["call-missing" "1"] ["call-wrong-count" "2"]]))
(defn trap-contained [] (expect [["call-boom" "4"] ["call-boom-after" "0 0"]]))
(defn link-by-name [] (expect [["load-plus" "0"] ["call-fib_plus1" "0 56"] ["call-bump-shared" "0 1 3"] ["load-same-name" "-4"]]))
(defn free-check [] (expect [["free-plus" "0"] ["free-plus-again" "-1"] ["call-freed" "1"] ["free-fiblib" "0"] ["reload-name-after-free" "0"]]))
(defn runtime-compiled-fib []
  (let [r (expect [["load-program" "0"] ["call-program-start" "256"]])
        printed (contains? (set (map str/trim (s/text-lines (str (:out @guest-run))))) "196418")]
    (-> r (update :ok #(and % printed)) (update :lines concat [(str "  the program printed 196418: " printed)] (:lines ins)))))

(def checks [["load-call-fib" load-call-fib] ["trap-contained" trap-contained] ["link-by-name" link-by-name]
             ["free" free-check] ["runtime-compiled-fib" runtime-compiled-fib]])

(defn main []
  (cond (:error fx) (do (say "INPUT MISSING: " (:error fx)) (doseq [l (:lines fx)] (say "  " l)) 2)
        (:error ins) (do (say "INPUT MISSING: " (:error ins)) 2)
        :else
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
