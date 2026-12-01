(ns ejt.track-b-test
  "Track B's named tests (DESIGN §7.12): the per-method TeaVM slice and its bundle-time link, each check a real run of
   the real pieces — the slice module on a wasm runner, the slice on the JVM, endive's SliceEquiv, ejt-link, the linked
   programs and the ejt-slice cache tool — over inputs built from this tree and pinned sources (test/fixtures.vs,
   whose cache keeps them between runs).

     vs-aot --host --inherit-env --dir /::/ track_b_test.wasm [<check-name>…]

   (`vs compile spike/endive-jit-teavm/test/track_b_test.vs -o track_b_test.wasm` makes the module.) It spawns its
   runners, so it runs under a host serving vs.host's :proc family; `vs test` runs a program with --dir alone
   (MEASURED 2026-11-30: (vs.host/serves? :proc) is false there), which is why these are not a `vs test` suite.

   THE CHECKS (each prints PASS|FAIL <name> and its receipts; the last line is `<n> passed, <m> failed`, exit 0 when
   none failed, 1 otherwise, 2 when an input is missing — named, never skipped):
     slice-byte-identity   every unit of units.txt (fib 15, mini-core 51: 54 hot + 12 bulk-op) compiled by the slice
                           module on the wasm runner AND by MethodSlice on the JVM: the same bytes; each in-wasm heap
                           peak within the build's 8 MiB.
     jvm-value-equality    SliceEquiv on fib and mini-core hot methods: every check equal, none refused; and the
                           negative control (func_654 against func_48's slice) reports a difference.
     heap-cap-clean-oom    units that need more than 8 MiB exit 134 with TeaVM's own out-of-memory message, never an
                           out-of-bounds trap.
     link-fib, link-mini   ejt-link (built here from link/ejt-link.c) links the in-wasm units into the program; the
                           import set is the program's (ejt-link --imports); wasmtime loads it (validation) and it
                           prints 196418 / :mini.core/ok under a 128 MiB cap, and so does vs-aot (its first run of a
                           module builds the native object, about 150 s); the same link with --no-inline
                           --no-intrinsics, on wasmtime.
     cache-key-memo        ejt-slice through a fresh cache: a miss, then a hit at the same entry, its bytes the JVM's;
                           a byte copy of the slice at another path hits; a copy with a custom section appended misses
                           with a new key and the same output; the stat memo holds the slice's sha.

   INPUTS: every input comes from this tree, built or fetched by test/fixtures.vs (compiled and run here first) into
   its content-addressed cache, sha256-pinned in test/fixtures/pins.txt; this test re-checks the slice and program
   pins before any check runs (a mismatch: exit 2, named). The first run builds the slice (C generation + wasi-sdk
   clang, about 3–10 minutes by load); later runs find every fixture in the cache.
     EJT_FIXTURE_CACHE    fixtures.vs's cache (and this test's scratch, <cache>/work)   $HOME/.cache/ejt-track-b
     EJT_M2               a Maven repository fixtures.vs may read pinned jars from      $HOME/.m2/repository
     EJT_WORK             scratch (made; never removed)                                 <cache>/work
     JAVA, WASMTIME, CC, VS_AOT                                                          java, wasmtime, cc,
                                                                                         spike/chicory-selfhost/aot/out/vs-aot
   Run from the repository root (bin/vs compiles fixtures.vs and the ejt-slice tool)."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.session :as s]
            [vs.base.bin :as vbin]
            [vs.host :as host]))

(defn- env [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))
(defn- now-ms [] (quot (System/nanoTime) 1000000))
(def here (let [p (or (System/getenv "PWD") "/")] p))
(defn- abs [p] (if (s/starts? p "/") p (s/join here p)))
(def cache (env "EJT_FIXTURE_CACHE" (str (env "HOME" "/root") "/.cache/ejt-track-b")))

(def base
  {:work (env "EJT_WORK" (str cache "/work"))
   :java (env "JAVA" "java") :wasmtime (env "WASMTIME" "wasmtime") :cc (env "CC" "cc")
   :aot (abs (env "VS_AOT" "spike/chicory-selfhost/aot/out/vs-aot"))
   :ejt (abs "spike/endive-jit-teavm")})

(defn- run0 [argv & [opts]] (host/proc-run (vec argv) (merge {:out :capture :err :capture :in :null} opts)))
(defn- sha0 [p] (when (s/exists? p) (s/sha (slurp-bytes p))))

(defn- pins []
  (keep (fn [l] (let [t (str/trim l)]
                  (when (and (not= t "") (not (s/starts? t "#")))
                    (let [[kind nm sha] (str/split t #" ")] [(str kind "/" nm) sha]))))
        (s/text-lines (slurp (str (:ejt base) "/test/fixtures/pins.txt")))))

(defn- fixtures
  "compiles and runs test/fixtures.vs, compiles launch/ejt-slice.vs; -> {:in {…} :lines […]} or {:error why :lines […]}"
  []
  (s/mkdirs! (:work base))
  (let [vs (abs "bin/vs") fw (str (:work base) "/fixtures.wasm") tw (str (:work base) "/ejt-slice.wasm")
        t0 (now-ms)
        c1 (run0 [vs "compile" (str (:ejt base) "/test/fixtures.vs") "-o" fw] {:cwd here})
        c2 (run0 [vs "compile" (str (:ejt base) "/launch/ejt-slice.vs") "-o" tw] {:cwd here})
        r (when (and (= 0 (:exit c1)) (= 0 (:exit c2)))
            (run0 [(:aot base) "--host" "--inherit-env" "--dir" "/::/" fw here]))
        out (s/text-lines (str (:out r)))
        got (into {} (keep (fn [l] (when (s/starts? l "FIXTURE ") (let [[_ n p] (str/split l #" ")] [n p]))) out))
        in (merge base {:slice (get got "slice") :rt (get got "rt") :tool tw
                        :gen {"prog" (get got "gen-prog") "mini" (get got "gen-mini")}
                        :program {"prog" (get got "prog") "mini" (get got "mini")}
                        :slice-cp (get got "slice-cp") :equiv-cp (get got "equiv-cp")})
        pin (into {} (pins))
        pinned [["slice" (:slice in) (get pin "slice/slice")] ["prog" (get (:program in) "prog") (get pin "program/prog")]
                ["mini" (get (:program in) "mini") (get pin "program/mini")]]
        checked (mapv (fn [[n p want]] (let [h (sha0 p)] [n (and h (= h want)) h want])) pinned)
        lines (concat [(str "  fixtures: " (- (now-ms) t0) " ms · cache " cache)]
                      (map (fn [[n ok h want]] (str "  pin " n " " (if ok "ok " "MISMATCH ") (when h (subs h 0 12))
                                                    (when-not ok (str " (pin " want ")"))))
                           checked))]
    (cond (not= 0 (:exit c1)) {:error "fixtures.vs did not compile" :lines [(str (:err c1))]}
          (not= 0 (:exit c2)) {:error "ejt-slice.vs did not compile" :lines [(str (:err c2))]}
          (not (some #(= "FIXTURES ok" %) out)) {:error "fixtures.vs failed" :lines (concat out [(str (:err r))])}
          (not (every? second checked)) {:error "a fixture is not its pin" :lines lines}
          :else {:in in :lines lines})))

(def fx (fixtures))
(def in (or (:in fx) base))

(defn- say [& xs] (println (apply str xs)))
(defn- run [argv & [opts]] (host/proc-run (vec argv) (merge {:out :capture :err :capture :in :null} opts)))
(defn- sha-of [p] (when (s/exists? p) (s/sha (slurp-bytes p))))
(defn- class-of [prog n] (str (get (:gen in) prog) "/run/endive/$gen/CompiledMachineFuncGroup_" n ".class"))
(defn- units []
  (vec (keep (fn [l] (let [[p n d] (str/split (str/trim l) #" ")] (when d {:prog p :n n :desc d})))
             (s/text-lines (slurp (str (:ejt in) "/test/units.txt"))))))

(def wasm-slice ["-W" "exceptions=y" "-W" "max-memory-size=134217728" "--dir" "/::/"])
(def wasm-prog ["-W" "threads=y" "-W" "shared-memory=y" "-W" "exceptions=y" "-W" "max-memory-size=134217728"])

(defn- slice-wasm! [u out]
  (run (concat [(:wasmtime in) "run"] wasm-slice
               [(:slice in) (class-of (:prog u) (:n u)) (str "func_" (:n u)) (:desc u) out "1"
                (get (:gen in) (:prog u)) (:rt in)])))
(defn- slice-jvm! [u out]
  (run [(:java in) "-cp" (:slice-cp in) "ejt.slice.MethodSlice" (class-of (:prog u) (:n u)) (str "func_" (:n u))
        (:desc u) out "1" (get (:gen in) (:prog u)) (:rt in)]))
(defn- heap-peak [text] (when-let [m (re-find #"heapPeak=([0-9]+)B" (or text ""))] (parse-long (second m))))
(defn- wdir [& xs] (apply str (:work in) "/" xs))

;; ── the checks: each -> {:ok bool :lines [receipt…]} ─────────────────────────────────────────────────────────────────

(defn slice-byte-identity []
  (let [us (units)
        rows (mapv (fn [u]
                     (let [w (wdir "w-" (:prog u) "-" (:n u) ".wasm") j (wdir "j-" (:prog u) "-" (:n u) ".wasm")
                           t0 (now-ms) rw (slice-wasm! u w) t1 (now-ms) rj (slice-jvm! u j)
                           hp (heap-peak (str (:out rw) (:err rw))) sw (sha-of w) sj (sha-of j)
                           ok (and (= 0 (:exit rw)) (= 0 (:exit rj)) sw (= sw sj) hp (<= hp 8388608))]
                       {:ok ok :line (str (if ok "  same " "  DIFF ") (:prog u) " func_" (:n u) " wasm-rc " (:exit rw)
                                          " jvm-rc " (:exit rj) " sha " (when sw (subs sw 0 12)) " heap " hp " B "
                                          (- t1 t0) " ms")}))
                   us)
        bad (remove :ok rows)]
    {:ok (and (= 66 (count us)) (empty? bad))
     :lines (concat [(str "  " (- (count rows) (count bad)) "/" (count rows) " units byte-identical (wasm vs JVM)")]
                    (map :line bad))}))

(defn- equiv! [prog fns props n]
  (run (concat [(:java in) "-Xmx3g"] props ["-cp" (:equiv-cp in) "ejt.endive.SliceEquiv" (get (:program in) prog)
                                           (:rt in) (wdir "eq-" prog) "check" fns n])))
(defn- equiv-summary [r] (some (fn [l] (when (s/starts? l "SliceEquiv: ") (when (str/includes? l "checks") l)))
                               (s/text-lines (str (:out r) (:err r)))))

(defn jvm-value-equality []
  (let [cases [["prog" "654,2204,48,767,768"] ["mini" "664,665,191,48,27,779"]]
        rows (mapv (fn [[p fns]]
                     (let [r (equiv! p fns [] "2") l (equiv-summary r)
                           ok (and (= 0 (:exit r)) l (re-find #" 0 failed, 0 functions refused" l)
                                   (not (re-find #"^SliceEquiv: 0 checks" l)))]
                       {:ok (boolean ok) :line (str "  " p " " fns ": rc " (:exit r) " · " l)}))
                   cases)
        ;; 8 checks (calls 1, 2, 4 … 128): MEASURED 2026-11-30, func_48's slice agrees with func_654 at calls 1, 2
        ;; and 4 (both 0) and differs from call 8 on
        ctl (equiv! "prog" "654" ["-Dejt.control=654:48"] "8")
        cl (equiv-summary ctl)
        ctl-ok (boolean (and cl (not (re-find #" 0 failed" cl))))]
    {:ok (and (every? :ok rows) ctl-ok)
     :lines (concat (map :line rows) [(str "  negative control func_654 vs func_48's slice: rc " (:exit ctl) " · " cl
                                           (if ctl-ok " (a difference, as it must)" " (NO difference: the check is blind)"))])}))

(defn heap-cap-clean-oom []
  (let [rows (mapv (fn [[n d]]
                     (let [u {:prog "mini" :n n :desc d} r (slice-wasm! u (wdir "oom-" n ".wasm"))
                           t (str (:out r) (:err r))
                           ok (and (= 134 (:exit r)) (str/includes? t "Application crashed due to lack of free memory")
                                   (not (str/includes? t "out of bounds")))]
                       {:ok (boolean ok) :line (str "  mini func_" n ": rc " (:exit r) (if ok " · TeaVM's out-of-memory abort"
                                                                                         " · NOT the clean abort"))}))
                   [["4382" "(IIILrun/endive/runtime/Memory;Lrun/endive/runtime/Instance;)I"]
                    ["4997" "(ILrun/endive/runtime/Memory;Lrun/endive/runtime/Instance;)I"]
                    ["8127" "(IIIIIILrun/endive/runtime/Memory;Lrun/endive/runtime/Instance;)I"]])]
    {:ok (every? :ok rows) :lines (map :line rows)}))

(defn- link! [prog out flags]
  (let [us (filter #(= prog (:prog %)) (units))
        argv (concat [(wdir "ejt-link") (get (:program in) prog) out] flags
                     (map (fn [u] (str (:n u) "=" (wdir "w-" prog "-" (:n u) ".wasm"))) us))]
    (run argv)))

(defn- imports-of [m] (let [r (run [(wdir "ejt-link") "--imports" m])] (when (= 0 (:exit r)) (:out r))))

(defn- link-check [prog want]
  (let [cc (run [(:cc in) "-O2" "-o" (wdir "ejt-link") (str (:ejt in) "/link/ejt-link.c")])
        orig-imports (imports-of (get (:program in) prog))
        rows (mapv (fn [[tag flags on-aot]]
                     (let [out (wdir prog "." tag ".wasm") l (link! prog out flags)
                           summary (last (filter #(s/starts? % "ejt-link: ") (s/text-lines (or (:out l) ""))))
                           same-imports (and orig-imports (= orig-imports (imports-of out)))
                           t0 (now-ms) r (run (concat [(:wasmtime in) "run"] wasm-prog [out])) t1 (now-ms)
                           got (str/trim (or (:out r) ""))
                           ;; vs-aot: its first run of a module builds the native object (about 150 s), later runs load it
                           ra (when on-aot (run [(:aot in) "--dir" "/::/" out]))
                           got-aot (when ra (last (remove str/blank? (s/text-lines (or (:out ra) "")))))
                           ok (and (= 0 (:exit l)) (str/includes? (or summary "") " 0 refused") same-imports
                                   (= 0 (:exit r)) (= got want) (or (not on-aot) (and (= 0 (:exit ra)) (= got-aot want))))]
                       {:ok (boolean ok)
                        :line (str "  " tag ": link rc " (:exit l) " · " summary " · imports " (if same-imports "unchanged" "CHANGED")
                                   " · wasmtime rc " (:exit r) " printed " (pr-str got) " " (- t1 t0) " ms"
                                   (when ra (str " · vs-aot rc " (:exit ra) " printed " (pr-str got-aot))))}))
                   [["linked" [] true] ["plain" ["--no-inline" "--no-intrinsics"] false]])]
    {:ok (and (= 0 (:exit cc)) (every? :ok rows))
     :lines (concat (when-not (= 0 (:exit cc)) [(str "  cc failed: " (:err cc))]) (map :line rows))}))

(defn link-fib [] (link-check "prog" "196418"))
(defn link-mini [] (link-check "mini" ":mini.core/ok"))

(defn- tool! [cache slice u]
  (run [(:aot in) "--host" "--inherit-env" "--dir" "/::/" (:tool in) (class-of (:prog u) (:n u)) (str "func_" (:n u))
        (:desc u) "--slice" slice "--path" (get (:gen in) (:prog u)) "--path" (:rt in) "--"
        (:wasmtime in) "run" "-W" "exceptions=y" "-W" "max-memory-size=134217728" "--dir" "/::/"
        "{MODULE}" "{CLASS}" "{METHOD}" "{DESC}" "{OUT}" "1" "{PATHS}"]
       {:env {"EJT_SLICE_CACHE" cache}}))
(defn- tool-kind [r] (second (re-find #"EJT-SLICE (hit|miss) · key ([0-9a-f]+)" (or (:err r) ""))))
(defn- tool-key [r] (nth (re-find #"EJT-SLICE (hit|miss) · key ([0-9a-f]+)" (or (:err r) "")) 2 nil))
(defn- tool-path [r] (last (remove str/blank? (s/text-lines (or (:out r) "")))))

(defn cache-key-memo []
  (let [u (first (units))
        cache (wdir "cache-" (now-ms))
        jvm (wdir "j-" (:prog u) "-" (:n u) ".wasm")
        r1 (tool! cache (:slice in) u) r2 (tool! cache (:slice in) u)
        copy (wdir "slice-copy.wasm") _ (spit copy (slurp-bytes (:slice in)))
        r3 (tool! cache copy u)
        bumped (wdir "slice-custom.wasm")
        ;; a 5-byte custom section (id 0, size 3, name "x", one payload byte): a valid module, another sha
        _ (spit bumped (vbin/join [(slurp-bytes (:slice in)) (vbin/of-ints [0 3 1 120 0])]))
        r4 (tool! cache bumped u)
        memo (s/list-dir (s/join cache "memo"))
        memo-shas (set (map (fn [f] (first (s/text-lines (slurp (s/join cache (str "memo/" f)))))) memo))
        checks [["first lookup is a miss" (= "miss" (tool-kind r1))]
                ["its entry is the JVM's bytes" (and (sha-of jvm) (= (sha-of jvm) (sha-of (tool-path r1))))]
                ["the second is a hit at the same entry" (and (= "hit" (tool-kind r2)) (= (tool-path r1) (tool-path r2)))]
                ["a byte copy at another path hits" (and (= "hit" (tool-kind r3)) (= (tool-path r1) (tool-path r3)))]
                ["a changed slice misses with a new key" (and (= "miss" (tool-kind r4)) (not= (tool-key r4) (tool-key r1)))]
                ["the changed slice is 5 bytes longer, still a module" (= (+ 5 (count (slurp-bytes (:slice in)))) (count (slurp-bytes bumped)))]
                ["and compiles the same bytes" (= (sha-of (tool-path r1)) (sha-of (tool-path r4)))]
                ["the stat memo holds the slice's sha" (contains? memo-shas (sha-of (:slice in)))]]]
    {:ok (every? second checks)
     :lines (concat (map (fn [[n ok]] (str "  " (if ok "yes " "NO  ") n)) checks)
                    [(str "  keys " (tool-key r1) " / " (tool-key r4) " · cache " cache)])}))

(def checks [["slice-byte-identity" slice-byte-identity] ["jvm-value-equality" jvm-value-equality]
             ["heap-cap-clean-oom" heap-cap-clean-oom] ["link-fib" link-fib] ["link-mini" link-mini]
             ["cache-key-memo" cache-key-memo]])

(defn- missing-inputs []
  (remove nil? (concat (map (fn [[k p]] (when-not (s/exists? p) (str (name k) " " p)))
                            [[:slice (:slice in)] [:rt (:rt in)] [:tool (:tool in)] [:aot (:aot in)]
                             [:gen-prog (get (:gen in) "prog")] [:gen-mini (get (:gen in) "mini")]
                             [:prog (get (:program in) "prog")] [:mini (get (:program in) "mini")]]))))

(defn main [names]
  (doseq [l (:lines fx)] (say l))
  (let [miss (if (:error fx) [(str "fixtures: " (:error fx))] (missing-inputs))]
    (if (seq miss)
      (do (doseq [m miss] (say "MISSING input " m)) (say "0 passed, " (count checks) " failed") 2)
      (let [_ (s/mkdirs! (:work in))
            sel (if (seq names) (filter (fn [[n _]] (some #(= n %) names)) checks) checks)
            res (mapv (fn [[n f]]
                        (let [t0 (now-ms) r (try (f) (catch :default e {:ok false :lines [(str "  threw " (ex-message e))]}))]
                          (say (if (:ok r) "PASS " "FAIL ") n " (" (- (now-ms) t0) " ms)")
                          (doseq [l (:lines r)] (say l))
                          (:ok r)))
                      sel)
            np (count (filter true? res)) nf (- (count res) np)]
        (say np " passed, " nf " failed")
        (if (= nf 0) 0 1)))))

(let [code (main (vec *command-line-args*))]
  (when (not= code 0) (System/exit code)))
