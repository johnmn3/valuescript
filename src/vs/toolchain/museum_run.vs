(ns vs.toolchain.museum-run
  "vs.toolchain.museum-run — the host side of toolchain/museum.vs (test/perf/museum's runner in the language): harness.sh's
   exec_probe and run.sh's loop over the manifest, lib/gen.py's files, lib/peer.py's loopback peer and the bridge host
   the socket probes run on. The arithmetic, the hash, the row and the board are vs.toolchain.museum's (pure,
   suite-tested). Run under a host that serves vs.host's :proc and :net families, `/` preopened as `/`:
     vs-aot --host --inherit-env --dir /::/ museum.wasm run <vs-tree> [--sizes \"s m\"] [--sets base|lanes]
            [--only ID-REGEX] [--workers \"1 4\"] [--museum <dir>] [--results <file>] [--data <dir>] [--work <dir>]

   One probe run (exec_probe), with $MUSEUM_DATA (--data) as the probe's working directory, every path it gets relative:
   - its input, gen.py's bytes (vs.toolchain.museum/gen), written once as <kind>-<n>.txt;
   - modes run, disk, d2d: `<tree>/bin/vs run <museum>/<file> <args>` (more than one worker: `vs run --workers N`;
     run.sh's `vs mesh` verb is gone, bin/vs: \"There is no mesh verb\");
   - modes d2s, s2d, a2s: the probe compiled once a run by the tree's `vs compile`, then run on the tree's native bridge
     host `<tree>/src/engine/aot/out/vs-term --bridge <probe.wasm> <args>` (aot/vs-term.c: the Python
     host's command line, its bridge vs-load --host's: net, fetch, timer, proc). The Python host compiled the .vs itself
     with the same `vs compile`; the native one runs linked modules only, so the compile is here.
   - the peer is this program: a listener on 127.0.0.1 port 0 (vs.host :net), one connection accepted; a sink keeps
     every byte received until the probe closes, a source sends the input's bytes and closes (peer.py's two modes). The
     probe's stdout is read on a pipe beside it, so a probe that dies before it connects ends the wait.
   - each under `timeout $MUSEUM_TIMEOUT` (default 1800 s), VS_ROW VS_PAR VS_ZH VS_SBV unset, then the switches set.
   Each run appends run.sh's row to results.tsv; a run over the museum's own results.tsv renders SCOREBOARD.md.
   Exit 0 · 1 a refusal · 2 usage." {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.toolchain.museum :as m]
            [vs.toolchain.mintplan :as mp]
            [vs.toolchain.session :as s]
            [vs.toolchain.sha256 :as sha]
            [vs.host :as host]))

(defn err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- die [code & xs] (throw (ex-info (apply str xs) {:exit code})))

(defn- now [] (m/stamp (System/currentTimeMillis)))

(defn log [& xs] (err "[" (now) "] " (apply str xs)))

(defn- env-or [k d] (let [v (System/getenv k)] (if (or (nil? v) (= v "")) d v)))

(defn- slurp-or [p d] (try (slurp p) (catch Exception _ d)))

(defn- mkdirs! [d]
  (let [parts (str/split d #"/")]
    (reduce (fn [acc p] (let [x (if (= acc "") (str "/" p) (str acc "/" p))] (when (not= p "") (try (mp/mkdir! x) (catch Exception _ nil))) x))
            "" (filter (fn [p] (not= p "")) parts))
    nil))

(defn- load1 [] (first (str/split (str/trim (slurp-or "/proc/loadavg" "-")) #" ")))

(defn- usage []
  (die 2 "usage: museum run <vs-tree> [--sizes \"s m\"] [--sets base|lanes] [--only ID-REGEX] [--workers \"1 4\"] "
       "[--museum <dir>] [--results <file>] [--data <dir>] [--work <dir>] · museum gen <kind> <n> <out> · museum render <museum-dir>"))

;; ── the inputs ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn data-file!
  "harness.sh data_file: <kind>-<n>.txt under `data`, written by gen on first use (a file with bytes is kept); its name,
   nil when the kind is unknown"
  [data kind n]
  (let [f (str kind "-" n ".txt") p (str data "/" f)]
    (if (> (mp/file-size p) 0)
      f
      (when-let [bytes (m/gen kind (parse-long (str n)))]
        (spit p bytes)
        f))))

;; ── the probe ───────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- switch-env
  "the child's env overrides: VS_ROW VS_PAR VS_ZH VS_SBV unset, then each NAME=VALUE of `switches` set"
  [switches]
  (reduce (fn [e kv] (let [i (str/index-of kv "=")] (if i (assoc e (subs kv 0 i) (subs kv (inc i))) e)))
          {"VS_ROW" nil "VS_PAR" nil "VS_ZH" nil "VS_SBV" nil}
          (remove (fn [x] (= x "")) (str/split (or switches "") #" "))))

(defn- compile-probe!
  "the socket probe's linked module, compiled once a run by the tree's own `vs compile` into <work>/wasm/<id>.wasm:
   [path nil], or [nil {:exit rc :err text}] when the compile fails"
  [st tree museum file id]
  (let [w (str (:work st) "/wasm/" id ".wasm")]
    (if (contains? @(:compiled st) w)
      [w nil]
      (let [_ (mkdirs! (str (:work st) "/wasm"))
            r (host/proc-run [(str tree "/bin/vs") "compile" (str museum "/" file) "-o" w]
                             {:cwd tree :in :null :out :capture :err :capture})]
        (if (and (= (:exit r) 0) (> (mp/file-size w) 0))
          (do (swap! (:compiled st) conj w) [w nil])
          [nil {:exit (if (= (:exit r) 0) 93 (:exit r)) :err (str (:out r) (:err r))}])))))

(defn- decode [x] (if (or (nil? x) (= x "")) "" (s/b64-decode x)))

(def ^:private chunk 65536)

(defn- peer-loop!
  "the loop of run-with-peer!: the probe (proc-open's handles `ph`, stdout on a pipe) and the listener `lh` of a peer of
   `kind` (:sink · :source, sending `src`). Every read is outstanding at once and answered in any order (vs.host
   await-any!); the probe's stdout ending with the accept still outstanding gives the accept 2 s more (a probe that
   connected and wrote before it ended is in the listener's backlog) before the listener is closed: peer.py's
   no-connection exit. {:stdout :peer}"
  [ph lh kind src]
  (let [out (mp/buf) got (mp/buf)]
    (loop [o (host/net-read-request (:out ph) chunk :b64) a (host/net-accept-request lh) c nil cr nil grace nil]
      (let [rids (vec (remove nil? [o a cr grace]))]
        (if (empty? rids)
          {:stdout (mp/buf-str out) :peer (when (= kind :sink) (mp/buf-str got))}
          (let [[rid msg] (host/await-any! rids)]
            (cond
              (= rid o)
              (let [v (get msg "v")]
                (if (or (contains? msg "error") (get v "eof"))
                  (do (host/net-close (:out ph))
                      (recur nil a c cr (when a (host/request! [:timer :wait 2000]))))
                  (do (mp/buf-add! out (decode (get v "data")))
                      (recur (host/net-read-request (:out ph) chunk :b64) a c cr grace))))
              (= rid a)
              (if (contains? msg "error")
                (do (host/net-close lh) (recur o nil c cr nil))
                (let [h (long (get msg "v"))]
                  (host/net-close lh)
                  (if (= kind :sink)
                    (recur o nil h (host/net-read-request h chunk :b64) nil)
                    (do (when (> (count src) 0) (host/net-write h (s/b64-encode src) :b64))
                        (host/net-close h)
                        (recur o nil nil nil nil)))))
              (= rid cr)
              (let [v (get msg "v")]
                (if (or (contains? msg "error") (get v "eof"))
                  (do (host/net-close c) (recur o a nil nil grace))
                  (do (mp/buf-add! got (decode (get v "data")))
                      (recur o a c (host/net-read-request c chunk :b64) grace))))
              (= rid grace)
              (do (when a (host/net-close lh)) (recur o nil c cr nil))
              :else (recur o a c cr grace))))))))

(defn exec-probe!
  "harness.sh exec_probe on a ValueScript tree: {:rc :hash :allocs :units :ns} (strings for the meta's numbers)"
  [st {:keys [tree museum data]} id mode file input n w switches]
  (let [tag (str id "-" n "-" (System/currentTimeMillis))
        in (when (not= input "-") (data-file! data input n))]
    (if (and (not= input "-") (nil? in))
      {:rc 90 :hash "gen-failed" :allocs "0" :units "0" :ns "0"}
      (let [peer (m/peer-mode mode)
            [wasm cerr] (if peer (compile-probe! st tree museum file id) [nil nil])]
        (if cerr
          (do (log id " n=" n " vs:" tree " compile rc=" (:exit cerr) ": " (subs (:err cerr) 0 (min 400 (count (:err cerr)))))
              {:rc (:exit cerr) :hash (m/probe-hash "" nil) :allocs "0" :units "0" :ns "0"})
          (let [l (when peer (host/net-listen 0))
                out (m/out-name mode tag)
                args (m/probe-args mode n in out (:port l))
                cmd (cond peer [(str tree "/src/engine/aot/out/vs-term") "--bridge" wasm]
                          (> w 1) [(str tree "/bin/vs") "run" "--workers" (str w) (str museum "/" file)]
                          :else [(str tree "/bin/vs") "run" (str museum "/" file)])
                argv (into (into ["timeout" (:timeout st)] cmd) args)
                so (str data "/.so-" tag) se (str data "/.se-" tag)
                env (switch-env switches)
                r (if peer
                    (let [ph (host/proc-open argv {:cwd data :env env :in :null :out :pipe :err :file :err-file se})
                          src (when (= peer :source) (slurp-or (str data "/" in) ""))
                          pr (peer-loop! ph (:handle l) peer src)
                          wr (host/proc-wait (:id ph))]
                      {:exit (:exit wr) :stdout (:stdout pr)
                       ;; a sink's bytes are what the peer received; a source's probe writes its output file
                       :out (or (:peer pr) (when (= peer :source) (try (slurp (str data "/" out)) (catch Exception _ nil))))})
                    (let [wr (host/proc-run argv {:cwd data :env env :in :null :out :file :out-file so :err :file :err-file se})]
                      {:exit (:exit wr) :stdout (slurp-or so "")
                       :out (when out (try (slurp (str data "/" out)) (catch Exception _ nil)))}))
                rc (:exit r)
                hash (m/probe-hash (:stdout r) (:out r))
                meta (m/meta-of (:stdout r))
                rc (if (and (= rc 0) (nil? meta)) 92 rc)]
            (when (not= rc 0)
              (let [e (slurp-or se "")]
                (log id " n=" n " vs:" tree " rc=" rc ": " (str/replace (subs e 0 (min 400 (count e))) "\n" " ")
                     " … " (str/replace (subs e (max 0 (- (count e) 300))) "\n" " "))
                (mkdirs! (:work st))
                (try (spit (str (:work st) "/fail-" id "-" n ".err") e) (catch Exception _ nil))))
            (doseq [p [so se (when out (str data "/" out))]] (when p (try (mp/delete! p) (catch Exception _ nil))))
            {:rc rc :hash hash :allocs (or (:allocs meta) "0") :units (or (:units meta) "0") :ns (or (:ns meta) "0")}))))))

;; ── the run: run.sh ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn- parse-run-args [a]
  (loop [i 0 o {:sizes "s m" :sets "base" :only "." :workers "1"}]
    (if (>= i (count a))
      o
      (let [k (get a i) v (get a (inc i))]
        (cond (= k "--fg") (recur (inc i) o)
              (and (str/starts-with? k "--") (some? v)) (recur (+ i 2) (assoc o (keyword (subs k 2)) v))
              (nil? (:tree o)) (recur (inc i) (assoc o :tree k))
              :else (die 2 "unknown option " k))))))

(defn- words [s] (vec (remove (fn [x] (= x "")) (str/split (or s "") #"[ \t]+"))))

(defn run!
  "run.sh <vs-tree> …: every manifest row the --only regex finds, at each size, switch set and worker count, one row
   each appended to results.tsv; SCOREBOARD.md rendered when the results are the museum's own. 0"
  [a]
  (let [o (parse-run-args a)
        tree (or (:tree o) (usage))
        tree (if (str/starts-with? tree "/") tree (str (env-or "PWD" "/") "/" tree))
        museum (or (:museum o) (str tree "/test/perf/museum"))
        results (or (:results o) (str museum "/results.tsv"))
        data (or (:data o) (env-or "MUSEUM_DATA" "/workspace/jobs/vol/1brc/museum-data"))
        work (or (:work o) (env-or "MUSEUM_WORK" "/workspace/jobs/vol/1brc/museum-work"))
        st {:work work :timeout (env-or "MUSEUM_TIMEOUT" "1800") :compiled (atom #{})}
        ctx {:tree tree :museum museum :data data}
        _ (mkdirs! data) _ (mkdirs! work)
        builder (m/hash16 (slurp (str tree "/src/vs/kernel/wasm/valuescript.wasm")))
        _ (when (= (mp/file-size results) 0) (spit results m/results-header))
        refs (slurp-or (str museum "/refs.tsv") "")
        known-text (str (slurp-or (str tree "/scripts/mesh-fast") "") "\n" (slurp-or (str tree "/scripts/vs-wasm-leg") ""))
        sizes (words (:sizes o)) workers (mapv parse-long (words (:workers o)))
        made (atom #{})]
    (log "START builder " builder " tree " tree " sizes '" (:sizes o) "' sets " (:sets o) " only '" (:only o) "' workers '" (:workers o) "'")
    (doseq [[id _cat file mode input ns nm lanes] (m/manifest-rows (slurp (str museum "/manifest.tsv")) (:only o))
            sz sizes]
      (let [n (if (= sz "m") nm ns)
            [sets skip] (m/switch-sets lanes (= (:sets o) "lanes") (fn [s] (m/known-in? known-text s)))]
        (doseq [s skip] (log id ": " s " not served by this tree, skipped"))
        (when (not= input "-") (swap! made conj (str data "/" input "-" n ".txt")))
        (doseq [sw sets w workers :when (m/runs-at? w lanes mode)]
          (let [l1 (load1)
                r (exec-probe! st ctx id mode file input n w sw)
                ref (m/ref-of refs id sz n)
                ok (m/ok-of (:rc r) ref (:hash r))
                line (m/row {:builder builder :date (now) :id id :sz sz :n n :switches sw :workers w :ok ok :hash (:hash r)
                             :allocs (:allocs r) :units (:units r) :ns (:ns r) :load1 l1 :rc (:rc r)})
                f (str/split line #"\t")]
            (spit results (str (slurp-or results "") line))   ; `spit … :append true` goes to vs.interop, and this link threw "Wrong number of args (4)" there (MEASURED 2026-11-30): the file is read and written whole
            (log id " " sz " n=" n " [" sw "] w=" w ": hash " ok " (" (:hash r) ") allocs " (:allocs r) " (" (get f 11)
                 "/unit) ns/unit " (get f 12) " load1 " l1 " rc " (:rc r))))))
    (doseq [p @made] (try (mp/delete! p) (catch Exception _ nil)))
    (when (= results (str museum "/results.tsv"))
      (spit (str museum "/SCOREBOARD.md") (m/render (slurp (str museum "/manifest.tsv")) (slurp results)))
      (log "SCOREBOARD.md rendered"))
    (log "END builder " builder)
    0))

(defn main
  "museum run … · museum gen <kind> <n> <out> (gen.py's file) · museum render <museum-dir> (render.py): the exit code"
  [a]
  (let [verb (get a 0)]
    (cond
      (= verb "run") (run! (subvec a 1))
      (and (= verb "gen") (= (count a) 4))
      (if-let [b (m/gen (get a 1) (parse-long (get a 2)))] (do (spit (get a 3) b) 0) (die 2 "gen: unknown kind " (get a 1)))
      (and (= verb "render") (= (count a) 2))
      (let [d (get a 1)] (spit (str d "/SCOREBOARD.md") (m/render (slurp (str d "/manifest.tsv")) (slurp-or (str d "/results.tsv") ""))) 0)
      :else (usage))))
