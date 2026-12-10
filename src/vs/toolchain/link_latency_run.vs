(ns vs.toolchain.link-latency-run
  "vs.toolchain.link-latency-run — the measurement behind toolchain/link-latency.vs (the report) and
   toolchain/check-link-latency.vs (the named gate): THE SESSION on a pipe, the cases, the run and its verdict. The
   arithmetic, the row reading and the bar are vs.toolchain.link-latency's (pure, suite-tested); this namespace owns the
   host side (vs.host's :proc and :net families, the monotonic clock). Carries no records.

   link-latency — the per-edit compile + relink latency of THE FAST LOOP (procedure.md §1 steps 2-3; campaign item 10):
   one small edit, compiled by THE SESSION and installed record by record into the RUNNING dev image (the C embedder's
   ABI per-record path, docs/dynamic-link-abi.md §3-§4: no mint, no cut, no link), then a call that must answer the new
   body. Measured N times per case on this machine; the distribution and a millisecond gate printed. Run under a host
   that serves vs.host's :proc family, `/` preopened as `/` (absolute paths):
     vs-aot --host --inherit-env --dir /::/ link-latency.wasm --root <tree> --embed <vs-embed> --work <dir> [opts]

   THE SESSION runs as toolchain/fast-loop starts it: <vs-embed> --exec-load abi --cwasm <cwasm> --dir <work>/ses::/
   <dev-image.wasm> session exec lazy session.vs, the requests on a pipe (vs.host/proc-open). Each request is ONE `eval`
   (the edited defn and a call), then a `stat` fence whose S row says every row of the request is out. Timed per request:
   total — this side's monotonic clock from the write to the fence's S row (the pipe round trip included); answered —
   the same clock to the request's R row (the new body's answer: compile + install + call, as this side sees it);
   compiled-row — to its D row; compile —
   THE SESSION's own D row (µs); load — the embedder's Q row (µs, the records installed into the running image).

   Cases (each: a warm request first, not measured, then N edits, every body distinct so the per-definition cache misses):
     mini      the miniature's pair (test/fixtures/build/mini: mini.core/stamp, its caller mini.app/go). The edit
               redefines mini.core/stamp; the call is (mini.app/go) — a caller compiled ONCE, reaching the new body
               through the Var (the relink): answers :mini.core/e<k>.
     pathlast  a leg-needing core form, core.vs prog-h-coll-pathlast? (toolchain/fast-loop's case), its `(+ i <k>)`
               edited; the call answers true for odd k, false for even k.

     reload    (item 11, W6-A prep; not in the gate set) install + reload: test/fixtures/build/reload, rl.app capturing
               rl.base/base at load time. Each edit redefines rl.base/base (k); vs.build-install plans it from engine B
               (rl.app pending, rl.other untouched) and --reload <policy> decides the crossing eval (str (rl.app/go)):
               wait-crossing (the default) one request, install + reload + call, answers 10k; proceed-stale the install +
               call answers the stale 10(k-1) with a pending-reload note, then a drain request (case reload-drain:
               the reload + call) answers 10k. Every edit checks the action log: rl.other never installed or reloaded.

   Rows on stdout: LL-MACHINE, LL-CMD, one LL-EDIT per edit, LL-STAT per case and for all, then the gate:
     LINK-LATENCY: <right>/<n> right · <b> bad rows · total p95 <ms> (gate <= <p95-ms>) · max <ms> (gate < <max-ms>) -> GREEN|RED
   GREEN: every answer right, no E / X / trapped row, the p95 of total at most --p95-ms and every total under --max-ms.

   Options: --root <tree> (the directory holding src/vs) · --embed <vs-embed> · --work <dir> (the session's preopen is
   <dir>/ses, emptied first; its stderr <dir>/err, its rows <dir>/rows, each `<µs since its request's write> <row>`) · --image <wasm> (default
   <root>/src/vs/kernel/wasm/valuescript-dev.wasm, its .symtab beside it) · --cwasm <path> (default <work>/dev.cwasm: the
   embedder's compiled image, made on first use) · --n <edits per case> (default 40) · --p95-ms (default 250: the bar John accepted 2026-11-29 5:32 PM ET, vs.toolchain.link-latency/bar) ·
   --max-ms (default 1000: the same bar; prices.tsv t-edit's) · --cases <a,b> (default mini,pathlast; diagnostic: pathlast-nocall,
   core-fresh, core-fresh2, user-fresh; item 11: reload) · --reload wait-crossing|proceed-stale (the reload case's policy;
   vs.build-install/config: default :wait-crossing) · --reload-scope captures|namespace (what a reload re-sends: the
   dependent's captures — its non-fn forms naming a changed value, vs.build-install/capture-forms — the default; or every
   form of the namespace) · --tsv <path> (one row
   per edit). Exit 0 GREEN · 1 RED or refused · 2 usage.

   link-latency time --runs <k> --label <l> [--cwd <dir>] [--log <prefix>] -- <argv…> times a leg that is not a session
   request — the static link (`bin/vs build --link <work>`), a harvest — whole, k runs: LL-TIME rows, LL-TIME-STAT." {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.session :as s]
            [vs.toolchain.link-latency :as ll]
            [vs.build-engine :as eng]
            [vs.build-install :as bi]
            [vs.toolchain.repl-build :as rb]
            [vs.host :as host]))

(def gate-cases ["mini" "pathlast"])

(defn err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- die [code & xs] (throw (ex-info (apply str xs) {:exit code})))

(defn- usage []
  (die 2 "usage: link-latency | check-link-latency --root <tree> --embed <vs-embed> --work <dir> [--image w] [--cwasm c] [--n k] [--p95-ms m] [--max-ms m] [--cases a,b] [--reload wait-crossing|proceed-stale] [--reload-scope captures|namespace] [--tsv f]"))

(defn- now-us [] (quot (System/nanoTime) 1000))

(def value-opts #{"root" "embed" "work" "image" "cwasm" "n" "p95-ms" "max-ms" "cases" "tsv" "runs" "label" "cwd" "log" "reload" "reload-scope"})

(defn- parse-args [args]
  (loop [a (seq args) o {}]
    (if (nil? a)
      o
      (let [x (first a) k (when (str/starts-with? x "--") (subs x 2))]
        (if (and k (contains? value-opts k) (next a))
          (recur (next (next a)) (assoc o k (second a)))
          nil)))))

(defn- uint-opt [o k dflt]
  (if-let [v (get o k)] (or (s/parse-uint v) (usage)) dflt))

;; ── the session pipe ─────────────────────────────────────────────────────────────────────────────────────────────
(defn- chunk! [h] (let [x (host/net-read h 65536 :b64)] (when (some? x) (s/b64-decode x))))

(defn- next-row!
  "the session's next stdout line (its newline dropped), nil at the end of its output"
  [st]
  (let [buf (:buf st)]
    (loop []
      (let [bb @buf i (s/index-of-byte bb 10 0)]
        (if (>= i 0)
          (do (reset! buf (.slice bb (inc i))) (.slice bb 0 i))
          (let [x (chunk! (:out (:ph st)))]
            (if (nil? x)
              (when (pos? (.-length bb)) (reset! buf "") bb)
              (do (swap! buf (fn [a] (b/join-bytes [a x]))) (recur)))))))))

(defn- send! [st x] (host/net-write (:in (:ph st)) (s/b64-encode x) :b64))

(defn req!
  "ONE eval request of payload, then a stat fence, its rows read as they come and folded by vs.toolchain.link-latency
   (row-event, fold-event): {:us total :ur answered :ud compiled-row :dus compile :qus load :ans :bad [rows] :eof?}"
  [st payload]
  (let [id (swap! (:rid st) (fn [r] (+ r 2))) sid (str id) fid (str (inc id)) t0 (now-us)]
    (send! st (str (s/request "eval" id payload) (s/request "stat" (inc id) "")))
    (loop [acc ll/empty-request]
      (let [row (next-row! st) t (- (now-us) t0)]
        (if (nil? row)
          (assoc acc :us t :eof true)
          (let [_ (swap! (:log st) conj (str t " " row)) ev (ll/row-event row sid fid)]
            (if (= (:kind ev) :fence) (assoc acc :us t) (recur (ll/fold-event acc ev t)))))))))

;; ── the cases ────────────────────────────────────────────────────────────────────────────────────────────────────
(def pl-head "(defn prog-h-coll-pathlast? [sn i] (>= (+ i ")
(def pl-tail ") (if (< sn 0) (- sn) sn)))")

(defn case-of
  "{:name :setup [payloads] :warm [payload want] :edit (fn [k] [payload want])}"
  [nm]
  (cond
    (= nm "mini")
    {:name "mini"
     :setup ["(in-ns 'mini.core)" "(defn stamp [] :mini.core/ok)" "(in-ns 'mini.app)" "(defn go [] (mini.core/stamp))"
             "(in-ns 'mini.core)"]
     :warm ["(defn stamp [] :mini.core/w)\n(str (mini.app/go))" ":mini.core/w"]
     :edit (fn [k] [(str "(defn stamp [] :mini.core/e" k ")\n(str (mini.app/go))") (str ":mini.core/e" k)])}
    (= nm "pathlast")
    {:name "pathlast"
     :setup ["(in-ns 'vs.core)"]
     :warm [(str pl-head 0 pl-tail "\n(str (prog-h-coll-pathlast? 5 3))") "false"]
     ;; body (+ i k); the call's sn: 3+k for odd k (3+k >= 3+k: true), 4+k for even k (false)
     :edit (fn [k] [(str pl-head k pl-tail "\n(str (prog-h-coll-pathlast? " (if (odd? k) (+ 3 k) (+ 4 k)) " 3))")
                    (if (odd? k) "true" "false")])}
    ;; diagnostic cases (not in the default set): where the core edit's extra time goes
    (= nm "pathlast-nocall")   ; the core member redefined, the call names nothing of it
    {:name "pathlast-nocall"
     :setup ["(in-ns 'vs.core)"]
     :warm [(str pl-head 0 pl-tail "\n(str 1)") "1"]
     :edit (fn [k] [(str pl-head k pl-tail "\n(str " k ")") (str k)])}
    (= nm "core-fresh")        ; a NEW fn in vs.core (no image member of the name), called
    {:name "core-fresh"
     :setup ["(in-ns 'vs.core)" "(defn ll-probe [] 0)"]
     :warm ["(defn ll-probe [] -1)\n(str (ll-probe))" "-1"]
     :edit (fn [k] [(str "(defn ll-probe [] " k ")\n(str (ll-probe))") (str k)])}
    (= nm "core-fresh2")       ; a NEW two-parameter fn in vs.core, its body pathlast's shape (arity 2, as the member)
    {:name "core-fresh2"
     :setup ["(in-ns 'vs.core)" "(defn ll-probe2 [sn i] (>= (+ i 0) sn))"]
     :warm ["(defn ll-probe2 [sn i] (>= (+ i -1) sn))\n(str (ll-probe2 5 3))" "false"]
     :edit (fn [k] [(str "(defn ll-probe2 [sn i] (>= (+ i " k ") (if (< sn 0) (- sn) sn)))\n(str (ll-probe2 " (if (odd? k) (+ 3 k) (+ 4 k)) " 3))")
                    (if (odd? k) "true" "false")])}
    (= nm "user-fresh")        ; the same new fn in user
    {:name "user-fresh"
     :setup ["(in-ns 'user)" "(defn ll-probe [] 0)"]
     :warm ["(defn ll-probe [] -1)\n(str (ll-probe))" "-1"]
     :edit (fn [k] [(str "(defn ll-probe [] " k ")\n(str (ll-probe))") (str k)])}
    ;; item 11: install + reload (vs.build-install), the policy from --reload (run-reload-case!)
    (= nm "reload") {:name "reload" :reload true}
    :else (die 2 "link-latency: unknown case " nm)))

(defn- run-case! [st c n]
  (doseq [p (:setup c)]
    (let [r (req! st p)]
      (when (or (:eof r) (seq (:bad r)) (str/starts-with? (or (:ans r) "") "E:"))
        (die 1 "link-latency: case " (:name c) " setup refused: " p " -> " (or (:ans r) "-") " " (str/join " | " (:bad r))))))
  (let [[wp ww] (:warm c) w (req! st wp)]
    (println (str "LL-WARM " (:name c) " total " (ll/ms (:us w)) " compile " (ll/ms (:dus w)) " load " (ll/ms (:qus w))
                  " answer " (or (:ans w) "-") " want " ww (if (= (:ans w) ww) " OK" " BAD")))
    (when (:eof w) (die 1 "link-latency: the session ended during " (:name c) "'s warm request")))
  (loop [k 1 out []]
    (if (> k n)
      out
      (let [[p want] ((:edit c) k) r (req! st p) ok (and (= (:ans r) want) (empty? (:bad r)))
            e (assoc r :case (:name c) :k k :want want :ok ok)]
        (println (str "LL-EDIT " (:name c) " " k " total " (ll/ms (:us r)) " answered " (ll/ms (:ur r)) " compiled-row " (ll/ms (:ud r)) " compile " (ll/ms (:dus r)) " load " (ll/ms (:qus r))
                      " answer " (or (:ans r) "-") " want " want (if ok " OK" " BAD")))
        (if (:eof r) (conj out e) (recur (inc k) (conj out e)))))))

;; ── reload: install + reload on the fast loop (item 11, W6-A prep; vs.build-install plans, this side sends) ──────────
(def reload-fixture "test/fixtures/build/reload")

(defn- reload-ok? [r want] (and (= (:ans r) want) (empty? (:bad r)) (not (:eof r))))

(defn- reload-req!
  "one reload-mode request, refused setup a die"
  [st what p]
  (let [r (req! st p)]
    (when (or (:eof r) (str/starts-with? (or (:ans r) "") "E:"))
      (die 1 "link-latency: reload " what " refused: " p " -> " (or (:ans r) "-") " " (str/join " | " (:bad r))))
    r))

(defn- reload-texts
  "the reload requests of nss (dependency-first) after the edit of the units in changed, under scope"
  [scope src-of nss changed]
  (vec (keep (fn [ns] (bi/reload-payload scope ns (src-of ns) (vec (concat changed nss)) s/split-forms-text)) nss)))

(defn run-reload-case!
  "the reload case under policy (:wait-crossing | :proceed-stale, vs.build-install's switch): the fixture's graph from
   build-gen (vs.toolchain.repl-build/project-graph), its namespaces loaded into the running image, then n edits of
   rl.base/base. Each edit: engine B's edit (vs.build-install/install: rl.app pending), the eval (str (rl.app/go))
   decided by vs.build-install/on-eval. :wait-crossing — ONE request: the install, the reload of rl.app, the call:
   answers 10k. :proceed-stale — the install and the call: answers the stale 10(k-1) with its pending-reload note; then
   the drain request (the reload and the call again): answers 10k, timed as its own row (case reload-drain). Every
   edit ends with the action-log proof: rl.other is never installed or reloaded"
  [st n policy scope root]
  (let [froot (s/join root reload-fixture)
        g0 (rb/project-graph froot)
        cfg (bi/config nil policy)
        nss (vec (eng/topo-units g0 (keys (:units g0))))
        src-of (fn [ns] (slurp (s/join froot (get-in g0 [:units ns :path]))))
        load-text (fn [ns] (bi/reload-text ns (src-of ns) s/split-forms-text))
        g1 (reduce (fn [g ns] (eng/set-digest g ns (rb/unit-digest (src-of ns)))) g0 nss)
        nm (if (= policy :wait-crossing) "reload-wait" "reload-stale")
        call "(str (rl.app/go))"
        base-src (fn [k] (str/replace (src-of 'rl.base) "(def base 0)" (str "(def base " k ")")))]
    (println (str "LL-RELOAD " nm " policy " policy " scope " scope " (switch source " (name (:source cfg)) ") · units " (str/join " " nss)
                  " · deps " (pr-str (:deps g1))))
    (doseq [ns nss] (reload-req! st (str "load " ns) (load-text ns)))
    (let [w (reload-req! st "warm" call)]
      (println (str "LL-WARM " nm " total " (ll/ms (:us w)) " answer " (or (:ans w) "-") " want 0" (if (= (:ans w) "0") " OK" " BAD"))))
    (loop [k 1 g g1 state (bi/empty-state) out []]
      (if (> k n)
        out
        (let [{st2 :state g2 :graph rl :reload} (bi/install state g ['rl.base] {'rl.base (rb/unit-digest (base-src k))})
              install (str "(in-ns 'rl.base)\n(def base " k ")")
              d (bi/on-eval st2 cfg g2 (bi/crossed call nss))
              fresh (str (* 10 k))
              line (fn [c r want ok extra]
                     (println (str "LL-EDIT " c " " k " total " (ll/ms (:us r)) " answered " (ll/ms (:ur r)) " compiled-row " (ll/ms (:ud r))
                                   " compile " (ll/ms (:dus r)) " load " (ll/ms (:qus r)) " answer " (or (:ans r) "-") " want " want
                                   (if ok " OK" " BAD") extra)))]
          (if (= policy :wait-crossing)
            (let [p (str/join "\n" (concat [install] (reload-texts scope src-of (:reload-first d) [(quote rl.base)]) [call]))
                  r (req! st p)
                  st3 (bi/reloaded st2 cfg (:reload-first d))
                  clean (not (contains? (bi/touched st3) 'rl.other))
                  ok (and (reload-ok? r fresh) (= ['rl.app] rl) (= ['rl.app] (:reload-first d)) (empty? (:notes d)) clean)
                  e (assoc r :case nm :k k :want fresh :ok ok)]
              (line nm r fresh ok (str " · reloaded " (str/join " " (:reload-first d)) " · touched " (str/join " " (sort (map str (bi/touched st3))))))
              (if (:eof r) (conj out e) (recur (inc k) g2 st3 (conj out e))))
            (let [stale (str (* 10 (dec k)))
                  r (req! st (str install "\n" call))
                  ok (and (reload-ok? r stale) (= ['rl.app] (:stale d)) (= 1 (count (:notes d))) (empty? (:reload-first d)))
                  e (assoc r :case nm :k k :want stale :ok ok)
                  _ (line nm r stale ok (str " · " (first (:notes d))))
                  dr (bi/drain st2 g2)
                  r2 (req! st (str/join "\n" (concat (reload-texts scope src-of dr [(quote rl.base)]) [call])))
                  st3 (bi/reloaded st2 cfg dr)
                  ok2 (and (reload-ok? r2 fresh) (= ['rl.app] dr) (empty? (:pending st3)) (not (contains? (bi/touched st3) 'rl.other)))
                  e2 (assoc r2 :case "reload-drain" :k k :want fresh :ok ok2)]
              (line "reload-drain" r2 fresh ok2 (str " · reloaded " (str/join " " dr) " · touched " (str/join " " (sort (map str (bi/touched st3))))))
              (if (or (:eof r) (:eof r2)) (conj out e e2) (recur (inc k) g2 st3 (conj out e e2))))))))))

;; ── the machine ──────────────────────────────────────────────────────────────────────────────────────────────────
(defn- slurp-or [p d] (try (slurp p) (catch Exception _ d)))

(defn- machine-line [image]
  (let [cpu (slurp-or "/proc/cpuinfo" "")
        ls (str/split-lines cpu)
        cpus (count (filter (fn [l] (str/starts-with? l "processor")) ls))
        model (or (some (fn [l] (when (str/starts-with? l "model name") (str/trim (subs l (inc (str/index-of l ":")))))) ls) "-")
        mem (or (some (fn [l] (when (str/starts-with? l "MemTotal:") (str/trim (subs l 9)))) (str/split-lines (slurp-or "/proc/meminfo" ""))) "-")
        load (str/join " " (take 3 (str/split (str/trim (slurp-or "/proc/loadavg" "- - -")) #" ")))
        host (str/trim (slurp-or "/etc/hostname" "-"))
        key (str/trim (slurp-or (str (subs image 0 (- (count image) 5)) ".key") "-"))]
    (str "LL-MACHINE host " host " · cpus " cpus " · " model " · mem " mem " · load " load " · dev image " image " key " key)))

;; ── time: a leg that is not a session request (the static link, a harvest), timed whole ─────────────────────────
(defn time-mode
  "time --runs <k> --label <l> [--cwd <dir>] [--log <prefix>] -- <argv…>: runs argv k times (vs.host/proc-run, its
   stdout and stderr into <prefix>.<i>.out / .err, default /tmp/link-latency-<label>), each timed by this side's
   monotonic clock: one LL-TIME row a run, then LL-TIME-STAT (ms). Exit 1 when any run's exit is not 0"
  [args]
  (let [i (or (first (keep-indexed (fn [j x] (when (= x "--") j)) args)) -1)
        _ (when (< i 0) (usage))
        o (or (parse-args (take i args)) (usage))
        argv (vec (drop (inc i) args))
        k (uint-opt o "runs" 3)
        label (or (get o "label") "leg")
        prefix (or (get o "log") (str "/tmp/link-latency-" label))
        opts (fn [j] (merge {:in :null :out :file :out-file (str prefix "." j ".out") :err :file :err-file (str prefix "." j ".err")}
                            (if-let [d (get o "cwd")] {:cwd d} {})))]
    (when (empty? argv) (usage))
    (println (machine-line (or (get o "image") "-")))
    (println (str "LL-CMD link-latency time " (str/join " " args)))
    (let [rs (mapv (fn [j]
                     (let [t0 (now-us) r (host/proc-run argv (opts j)) us (- (now-us) t0)]
                       (println (str "LL-TIME " label " run " j " " (ll/ms us) " ms exit " (:exit r) " (" prefix "." j ".out)"))
                       {:us us :exit (:exit r)}))
                   (range 1 (inc k)))
          t (ll/summary (map :us rs))]
      (println (str "LL-TIME-STAT " label " n " (:n t) " min " (ll/ms (:min t)) " med " (ll/ms (:med t)) " max " (ll/ms (:max t)) " ms"))
      (if (every? (fn [r] (= 0 (:exit r))) rs) 0 1))))

;; ── main ─────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn measure
  "the measurement and its verdict over args (link-latency's options) -> exit code (0 GREEN). check? true: the named
   gate (toolchain/check-link-latency.vs) — the gate's own cases only (no --cases, no diagnostic case), and a last
   check-link-latency: PASS|FAIL line naming the bar"
  [args check?]
  (let [o (or (parse-args args) (usage))
        _ (when (and check? (get o "cases")) (die 2 "check-link-latency: --cases is not an option of the gate (its cases are " (str/join "," gate-cases) ")"))
        root (or (get o "root") (usage))
        embed (or (get o "embed") (usage))
        work (or (get o "work") (usage))
        image (or (get o "image") (s/join root "src/vs/kernel/wasm/valuescript-dev.wasm"))
        cwasm (or (get o "cwasm") (s/join work "dev.cwasm"))
        n (uint-opt o "n" 40)
        p95-ms (uint-opt o "p95-ms" (:p95-ms ll/bar))
        max-ms (uint-opt o "max-ms" (:max-ms ll/bar))
        names (if-let [c (get o "cases")] (str/split c #",") gate-cases)
        cases (mapv case-of names)
        policy (:default (bi/config nil (get o "reload")))
        scope (let [x (get o "reload-scope")] (cond (nil? x) :captures (contains? bi/scopes (keyword x)) (keyword x) :else (die 2 "link-latency: --reload-scope is captures or namespace")))
        expected (reduce + 0 (map (fn [c] (if (and (:reload c) (= policy :proceed-stale)) (* 2 n) n)) cases))
        ses (s/join work "ses")
        _ (when (< n 1) (usage))
        _ (s/mkdirs! work)
        _ (s/rm-tree! ses)
        _ (s/mkdirs! ses)
        argv [embed "--exec-load" "abi" "--cwasm" cwasm "--dir" (str ses "::/") image "session" "exec" "lazy" "session.vs"]]
    (println (machine-line image))
    (println (str "LL-CMD " (if check? "check-link-latency " "link-latency ") (str/join " " args)))
    (println (str "LL-SESSION " (str/join " " argv)))
    (let [t0 (now-us)
          ph (host/proc-open argv {:in :pipe :out :pipe :err :file :err-file (s/join work "err")})
          st {:ph ph :buf (atom "") :rid (atom 0) :log (atom [])}
          es (try (vec (mapcat (fn [c] (if (:reload c) (run-reload-case! st n policy scope root) (run-case! st c n))) cases))
                  (catch Exception e
                    (spit (s/join work "rows") (str (str/join "\n" @(:log st)) "\n"))
                    (host/proc-kill (:id ph))
                    (throw e)))
          _ (send! st (s/request "quit" (+ 2 @(:rid st)) ""))
          _ (host/net-close (:in ph))
          _ (loop [] (when (next-row! st) (recur)))
          _ (host/net-close (:out ph))
          w (host/proc-wait (:id ph))
          v (ll/verdict es expected p95-ms max-ms)]
      (spit (s/join work "rows") (str (str/join "\n" @(:log st)) "\n"))
      (when-let [tsv (get o "tsv")]
        (spit tsv (apply str "case\tk\ttotal_us\tanswered_us\tcompiled_row_us\tcompile_us\tload_us\tanswer\twant\tok\n"
                         (map (fn [e] (str (:case e) "\t" (:k e) "\t" (:us e) "\t" (:ur e) "\t" (:ud e) "\t" (:dus e) "\t" (:qus e) "\t" (:ans e) "\t"
                                           (:want e) "\t" (if (:ok e) "OK" "BAD") "\n")) es))))
      (doseq [c (distinct (map :case es))] (println (ll/stat-line c (filter (fn [e] (= (:case e) c)) es))))
      (println (ll/stat-line "all" es))
      (println (str "LL-RUN session exit " (:exit w) " · wall " (ll/ms (- (now-us) t0)) " ms (embedder start, image compile or cwasm load, every request)"))
      (println (:line v))
      (when check? (println (ll/check-line v p95-ms max-ms)))
      (if (:green v) 0 1))))

