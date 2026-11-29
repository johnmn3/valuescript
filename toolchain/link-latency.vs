(ns vs.tool.link-latency
  "link-latency — the per-edit compile + relink latency of THE FAST LOOP (procedure.md §1 steps 2-3; campaign item 10):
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
     mini      the miniature's pair (test-fixtures/build/mini: mini.core/stamp, its caller mini.app/go). The edit
               redefines mini.core/stamp; the call is (mini.app/go) — a caller compiled ONCE, reaching the new body
               through the Var (the relink): answers :mini.core/e<k>.
     pathlast  a leg-needing core form, core.vs prog-h-coll-pathlast? (toolchain/fast-loop's case), its `(+ i <k>)`
               edited; the call answers true for odd k, false for even k.

   Rows on stdout: LL-MACHINE, LL-CMD, one LL-EDIT per edit, LL-STAT per case and for all, then the gate:
     LINK-LATENCY: <right>/<n> right · <b> bad rows · total p95 <ms> (gate <= <p95-ms>) · max <ms> (gate < <max-ms>) -> GREEN|RED
   GREEN: every answer right, no E / X / trapped row, the p95 of total at most --p95-ms and every total under --max-ms.

   Options: --root <tree> (the directory holding src/vs) · --embed <vs-embed> · --work <dir> (the session's preopen is
   <dir>/ses, emptied first; its stderr <dir>/err, its rows <dir>/rows) · --image <wasm> (default
   <root>/src/vs/kernel/wasm/valuescript-dev.wasm, its .symtab beside it) · --cwasm <path> (default <work>/dev.cwasm: the
   embedder's compiled image, made on first use) · --n <edits per case> (default 40) · --p95-ms (default 250: the gate this file proposes, docs/linker-latency/REPORT.md) ·
   --max-ms (default 1000, prices.tsv t-edit's bar) · --cases <a,b> (default mini,pathlast) · --tsv <path> (one row
   per edit). Exit 0 GREEN · 1 RED or refused · 2 usage.

   link-latency time --runs <k> --label <l> [--cwd <dir>] [--log <prefix>] -- <argv…> times a leg that is not a session
   request — the static link (`bin/vs build --link <work>`), a harvest — whole, k runs: LL-TIME rows, LL-TIME-STAT." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(defn- err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn- die [code & xs] (throw (ex-info (apply str xs) {:exit code})))

(defn- usage []
  (die 2 "usage: link-latency --root <tree> --embed <vs-embed> --work <dir> [--image w] [--cwasm c] [--n k] [--p95-ms m] [--max-ms m] [--cases a,b] [--tsv f]"))

(defn- now-us [] (quot (System/nanoTime) 1000))

(def value-opts #{"root" "embed" "work" "image" "cwasm" "n" "p95-ms" "max-ms" "cases" "tsv" "runs" "label" "cwd" "log"})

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

;; ── numbers ──────────────────────────────────────────────────────────────────────────────────────────────────────
(defn ms
  "µs as milliseconds with one decimal: 36153 -> \"36.2\""
  [us]
  (let [t (quot (+ us 50) 100)] (str (quot t 10) "." (rem t 10))))

(defn rank
  "the nearest-rank q-quantile (q in percent) of the sorted vector v: v[ceil(q n / 100) - 1]"
  [v q]
  (let [n (count v) i (dec (quot (+ (* q n) 99) 100))]
    (nth v (max 0 (min (dec n) i)))))

(defn summary
  "{:n :min :med :p95 :max :mean} of the numbers xs (µs)"
  [xs]
  (let [v (vec (sort xs)) n (count v)]
    (if (zero? n)
      {:n 0 :min 0 :med 0 :p95 0 :max 0 :mean 0}
      {:n n :min (first v) :med (rank v 50) :p95 (rank v 95) :max (peek v) :mean (quot (reduce + 0 v) n)})))

(defn- stat-line [label es]
  (let [t (summary (map :us es)) a (summary (map :ur es)) c (summary (map :dus es)) l (summary (map :qus es))]
    (str "LL-STAT " label " n " (:n t)
         " total min " (ms (:min t)) " med " (ms (:med t)) " p95 " (ms (:p95 t)) " max " (ms (:max t)) " mean " (ms (:mean t))
         " · answered min " (ms (:min a)) " med " (ms (:med a)) " p95 " (ms (:p95 a)) " max " (ms (:max a))
         " · compile med " (ms (:med c)) " p95 " (ms (:p95 c))
         " · load med " (ms (:med l)) " p95 " (ms (:p95 l)) " ms")))

;; ── the session pipe ─────────────────────────────────────────────────────────────────────────────────────────────
(defn- chunk! [h] (let [x (host/net-read h 65536 :b64)] (when (some? x) (s/b64-decode x))))

(defn- next-row!
  "the session's next stdout line (its newline dropped), nil at the end of its output"
  [st]
  (let [buf (:buf st)]
    (loop []
      (let [bb @buf i (s/index-of-byte bb 10 0)]
        (if (>= i 0)
          (do (reset! buf (subs bb (inc i))) (subs bb 0 i))
          (let [x (chunk! (:out (:ph st)))]
            (if (nil? x)
              (when (pos? (count bb)) (reset! buf "") bb)
              (do (swap! buf (fn [a] (b/join-bytes [a x]))) (recur)))))))))

(defn- send! [st x] (host/net-write (:in (:ph st)) (s/b64-encode x) :b64))

(defn- field [f i] (when (< i (count f)) (nth f i)))

(defn- bad-row? [tag row] (or (= tag "X") (and (= tag "L") (str/includes? row "ran-trapped"))))

(defn req!
  "ONE eval request of payload, then a stat fence: {:us total :dus compile :qus load :ans the R row's text (an E row's
   as E:<text>) :bad [rows] :eof?}"
  [st payload]
  (let [id (swap! (:rid st) (fn [r] (+ r 2))) sid (str id) fid (str (inc id)) t0 (now-us)]
    (send! st (str (s/request "eval" id payload) (s/request "stat" (inc id) "")))
    (loop [ans nil dus 0 qus 0 bad [] ud 0 ur 0]
      (let [row (next-row! st)]
        (if (nil? row)
          {:us (- (now-us) t0) :ud ud :ur ur :dus dus :qus qus :ans ans :bad bad :eof true}
          (let [_ (swap! (:log st) conj row)
                f (s/split-on row 32) tag (first f) rid (field f 1)]
            (cond
              (and (= tag "S") (= rid fid)) {:us (- (now-us) t0) :ud ud :ur ur :dus dus :qus qus :ans ans :bad bad}
              (and (= tag "R") (= rid sid)) (recur (str/join " " (drop 7 f)) dus qus bad ud (- (now-us) t0))
              (and (= tag "E") (= rid sid)) (recur (str "E:" (str/join " " (drop 7 f))) dus qus (conj bad row) ud (- (now-us) t0))
              (and (= tag "D") (= rid sid) (= (peek f) "-")) (recur ans (or (s/parse-uint (or (field f 5) "")) 0) qus bad (- (now-us) t0) ur)
              (and (= tag "Q") (= rid sid)) (recur ans dus (or (s/parse-uint (or (field f 3) "")) 0) bad ud ur)
              (bad-row? tag row) (recur ans dus qus (conj bad row) ud ur)
              :else (recur ans dus qus bad ud ur))))))))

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
    :else (die 2 "link-latency: unknown case " nm)))

(defn- run-case! [st c n]
  (doseq [p (:setup c)]
    (let [r (req! st p)]
      (when (or (:eof r) (seq (:bad r)) (str/starts-with? (or (:ans r) "") "E:"))
        (die 1 "link-latency: case " (:name c) " setup refused: " p " -> " (or (:ans r) "-") " " (str/join " | " (:bad r))))))
  (let [[wp ww] (:warm c) w (req! st wp)]
    (println (str "LL-WARM " (:name c) " total " (ms (:us w)) " compile " (ms (:dus w)) " load " (ms (:qus w))
                  " answer " (or (:ans w) "-") " want " ww (if (= (:ans w) ww) " OK" " BAD")))
    (when (:eof w) (die 1 "link-latency: the session ended during " (:name c) "'s warm request")))
  (loop [k 1 out []]
    (if (> k n)
      out
      (let [[p want] ((:edit c) k) r (req! st p) ok (and (= (:ans r) want) (empty? (:bad r)))
            e (assoc r :case (:name c) :k k :want want :ok ok)]
        (println (str "LL-EDIT " (:name c) " " k " total " (ms (:us r)) " answered " (ms (:ur r)) " compiled-row " (ms (:ud r)) " compile " (ms (:dus r)) " load " (ms (:qus r))
                      " answer " (or (:ans r) "-") " want " want (if ok " OK" " BAD")))
        (if (:eof r) (conj out e) (recur (inc k) (conj out e)))))))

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
(defn- time-mode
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
                       (println (str "LL-TIME " label " run " j " " (ms us) " ms exit " (:exit r) " (" prefix "." j ".out)"))
                       {:us us :exit (:exit r)}))
                   (range 1 (inc k)))
          t (summary (map :us rs))]
      (println (str "LL-TIME-STAT " label " n " (:n t) " min " (ms (:min t)) " med " (ms (:med t)) " max " (ms (:max t)) " ms"))
      (if (every? (fn [r] (= 0 (:exit r))) rs) 0 1))))

;; ── main ─────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- main [args]
  (let [o (or (parse-args args) (usage))
        root (or (get o "root") (usage))
        embed (or (get o "embed") (usage))
        work (or (get o "work") (usage))
        image (or (get o "image") (s/join root "src/vs/kernel/wasm/valuescript-dev.wasm"))
        cwasm (or (get o "cwasm") (s/join work "dev.cwasm"))
        n (uint-opt o "n" 40)
        p95-ms (uint-opt o "p95-ms" 250)
        max-ms (uint-opt o "max-ms" 1000)
        names (str/split (or (get o "cases") "mini,pathlast") #",")
        cases (mapv case-of names)
        ses (s/join work "ses")
        _ (when (< n 1) (usage))
        _ (s/mkdirs! work)
        _ (s/rm-tree! ses)
        _ (s/mkdirs! ses)
        argv [embed "--exec-load" "abi" "--cwasm" cwasm "--dir" (str ses "::/") image "session" "exec" "lazy" "session.vs"]]
    (println (machine-line image))
    (println (str "LL-CMD link-latency " (str/join " " args)))
    (println (str "LL-SESSION " (str/join " " argv)))
    (let [t0 (now-us)
          ph (host/proc-open argv {:in :pipe :out :pipe :err :file :err-file (s/join work "err")})
          st {:ph ph :buf (atom "") :rid (atom 0) :log (atom [])}
          es (try (vec (mapcat (fn [c] (run-case! st c n)) cases))
                  (catch Exception e
                    (spit (s/join work "rows") (str (str/join "\n" @(:log st)) "\n"))
                    (host/proc-kill (:id ph))
                    (throw e)))
          _ (send! st (s/request "quit" (+ 2 @(:rid st)) ""))
          _ (host/net-close (:in ph))
          _ (loop [] (when (next-row! st) (recur)))
          _ (host/net-close (:out ph))
          w (host/proc-wait (:id ph))
          right (count (filter :ok es))
          bad (reduce + 0 (map (fn [e] (count (:bad e))) es))
          t (summary (map :us es))
          green (and (= right (count es)) (= (count es) (* n (count cases))) (zero? bad)
                     (<= (:p95 t) (* 1000 p95-ms)) (< (:max t) (* 1000 max-ms)))]
      (spit (s/join work "rows") (str (str/join "\n" @(:log st)) "\n"))
      (when-let [tsv (get o "tsv")]
        (spit tsv (apply str "case\tk\ttotal_us\tanswered_us\tcompiled_row_us\tcompile_us\tload_us\tanswer\twant\tok\n"
                         (map (fn [e] (str (:case e) "\t" (:k e) "\t" (:us e) "\t" (:ur e) "\t" (:ud e) "\t" (:dus e) "\t" (:qus e) "\t" (:ans e) "\t"
                                           (:want e) "\t" (if (:ok e) "OK" "BAD") "\n")) es))))
      (doseq [c cases] (println (stat-line (:name c) (filter (fn [e] (= (:case e) (:name c))) es))))
      (println (stat-line "all" es))
      (println (str "LL-RUN session exit " (:exit w) " · wall " (ms (- (now-us) t0)) " ms (embedder start, image compile or cwasm load, every request)"))
      (println (str "LINK-LATENCY: " right "/" (count es) " right · " bad " bad rows · total p95 " (ms (:p95 t))
                    " ms (gate <= " p95-ms ") · max " (ms (:max t)) " ms (gate < " max-ms ") -> " (if green "GREEN" "RED")))
      (if green 0 1))))

(let [code (try (let [a (vec *command-line-args*)] (if (= (first a) "time") (time-mode (vec (rest a))) (main a)))
                (catch Exception e
                  (let [m (ex-message e) x (:exit (ex-data e))]
                    (when (and m (not= m "")) (err m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
