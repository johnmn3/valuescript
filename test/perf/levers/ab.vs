(ns perfc.lever-ab
  "lever-ab — one lever's rows file on a BASE and a NEW configuration of the same tree, so the speedup a lever buys is
   measured on the rows it targets, with one engine and one box. A configuration is a pair (a directory holding
   valuescript.wasm and valuescript-core.wasm, as byform-land's land/ or a tree's src/vs/kernel/wasm) and/or extra
   environment (a lever behind a switch, e.g. VS_T1=1). The engine is the tree's (its pinned native pack, or wasmtime),
   the same for both sides, so only the pair or the switch differs.
     bin/vs compile test/perf/levers/ab.vs -o <w>/ab.wasm
     vs-aot --host --inherit-env --dir /::/ <w>/ab.wasm --root <tree, absolute> --prog <rows file, absolute>
            [--base <pair dir>] [--new <pair dir>] [--base-env K=V,K=V] [--new-env K=V,K=V]
            [--engine native|wasmtime|both] [--runs 5] [--n 100000] [--cache <dir>] [--out <rows.tsv>]
   Each side is primed by one untimed process (VS_RUN_ENGINE=native on native, so its program is native from the first
   timed process); then RUNS processes a side, ALTERNATING base and new, so a drift of the box falls on both. A row's
   time is the median of its processes' medians (the rows file prints each row's median of 5 timed runs after 5
   warm-ups, as valuescript@ebbdac9e7:bench/perfc/prim_rows.clj). Per row: base and new [lo–hi], the speedup base ÷ new, and a verdict:
     IMPROVED   speedup ≥ 1.05 and the two sides' ranges do not overlap (new hi < base lo)
     likely     speedup ≥ 1.05 but the ranges overlap (re-run with more --runs before believing it)
     same       0.95 < speedup < 1.05
     REGRESSED  speedup ≤ 0.95 and the ranges do not overlap (new lo > base hi)
     likely-slower  speedup ≤ 0.95 but the ranges overlap
     DIFFER     the two sides answer differently (the run fails: a lever changed a result)
   The last line, per engine:
     lever-ab: <prog> · engine <e> · improved <i>/<n> (likely <l>) · regressed <r> · geomean speedup ×<g> · answers <a>/<n>
   Exit 0 · 1 a process failed or an answer differs · 2 usage."
  (:require [clojure.string :as str]
            [vs.host :as host]))

(defn err [& xs] (binding [*out* *err*] (println (apply str xs))))

(defn arg [args k d]
  (loop [a (seq args)]
    (if a (if (= (first a) k) (second a) (recur (next a))) d)))

(defn sh [argv opts]
  (host/proc-run argv (merge {:in :null :out :capture :err :capture} opts)))

(defn sh-line [argv opts]
  (let [r (sh argv opts)]
    (str/trim (first (remove (fn [l] (str/starts-with? l "Picked up ")) (str/split-lines (str (:out r) (:err r) "\n-")))))))

(defn num-of [s]
  (let [d (parse-double s)] (if (nil? d) (double (parse-long s)) d)))

(defn parse-rows
  "the rows file's lines `ROW <name> <answer> med <ns> min <ns>`, in order: [[name {:ans :med}] …]"
  [out]
  (reduce (fn [v l]
            (let [t (str/split (str/trim l) #" +")]
              (if (and (= (count t) 7) (= (nth t 0) "ROW") (= (nth t 3) "med") (= (nth t 5) "min"))
                (conj v [(nth t 1) {:ans (nth t 2) :med (num-of (nth t 4))}])
                v)))
          [] (str/split-lines (str out))))

(defn tail [s]
  (let [ls (vec (remove str/blank? (str/split-lines (str s))))]
    (str/join " | " (subvec ls (max 0 (- (count ls) 3))))))

(defn median [xs] (let [s (vec (sort xs))] (nth s (quot (count s) 2))))

;; fixed-point decimals without `format` (valuescript@ebbdac9e7:bench/perfc/scoreboard.vs `fixed`: VS's format throws under 0.1)
(defn fixed [x places]
  (let [d (double x)
        neg (< d 0.0)
        a (if neg (- 0.0 d) d)
        scale (if (= places 0) 1 (if (= places 1) 10 (if (= places 2) 100 1000)))
        r (long (+ (* a (double scale)) 0.5))
        ip (quot r scale)
        fp (str (rem r scale))
        fp (str (apply str (repeat (- (count (str scale)) 1 (count fp)) "0")) fp)]
    (str (if (and neg (> r 0)) "-" "") ip (if (> scale 1) (str "." fp) ""))))

(defn f1 [x]
  (let [d (double x) a (if (< d 0.0) (- 0.0 d) d)] (if (< a 1.0) (fixed d 3) (fixed d 1))))

(defn f2 [x] (fixed x 2))

(defn pad [s n] (let [s (str s)] (if (< (count s) n) (str s (apply str (repeat (- n (count s)) " "))) s)))

(defn load-of [] (str/join " " (take 3 (str/split (str/trim (slurp "/proc/loadavg")) #" "))))

(defn kv-env
  "`K=V,K=V` -> {K V}; an empty V unsets K"
  [s]
  (if (or (nil? s) (= s ""))
    {}
    (reduce (fn [m kv]
              (let [[k v] (str/split kv #"=" 2)]
                (assoc m k (if (or (nil? v) (= v "")) nil v))))
            {} (str/split s #","))))

(defn side-env
  "one side's environment: the engine's (one worker, run cache off, as the scoreboard), the side's pair, its switches"
  [engine pair extra cache]
  (let [e (if (= engine "wasmtime")
            {"VS_ENGINE" "wasmtime" "VS_MAX_THREADS" "1" "VS_WORKERS" nil "VS_MESH_RUN_CACHE_SKIP" "1"}
            {"VS_ENGINE" nil "VS_MAX_THREADS" "1" "VS_WORKERS" nil "VS_MESH_RUN_CACHE_SKIP" "1"})
        e (if pair (assoc e "VALUESCRIPT_PATH" (str pair "/valuescript.wasm")
                            "VALUESCRIPT_CORE_PATH" (str pair "/valuescript-core.wasm")) e)
        e (if cache (assoc e "XDG_CACHE_HOME" cache) e)]
    (merge e extra)))

(defn env-str [e]
  (str/join " " (map (fn [[a b]] (if (nil? b) (str "-u " a) (str a "=" b))) (sort-by first e))))

(defn pair-id [root pair]
  (let [p (if pair pair (str root "/src/vs/kernel/wasm"))
        s (sh-line ["sha256sum" (str p "/valuescript.wasm")] {})]
    (subs s 0 (min 16 (count s)))))

(defn check! [label r]
  (let [rows (parse-rows (:out r))]
    (when (or (not= 0 (:exit r)) (empty? rows))
      (throw (ex-info (str label ": exited " (:exit r) " with " (count rows) " rows: " (tail (str (:out r) "\n" (:err r))))
                      {:exit 1})))
    rows))

(defn summarize
  "[names {name {:med :lo :hi :ans}}] over one side's processes"
  [outs]
  (let [names (mapv first (first outs))
        acc (reduce (fn [a rows] (reduce (fn [a [nm row]] (assoc a nm (conj (get a nm []) row))) a rows)) {} outs)]
    [names
     (reduce (fn [m nm]
               (let [rs (get acc nm) ms (mapv :med rs)]
                 (assoc m nm {:med (median ms) :lo (apply min ms) :hi (apply max ms) :ans (:ans (first rs))})))
             {} names)]))

(defn verdict [b n]
  (cond (not= (:ans b) (:ans n)) "DIFFER"
        (not (> (:med n) 0.0)) "unrated"
        :else (let [s (/ (:med b) (:med n))]
                (cond (and (>= s 1.05) (< (:hi n) (:lo b))) "IMPROVED"
                      (>= s 1.05) "likely"
                      (and (<= s 0.95) (> (:lo n) (:hi b))) "REGRESSED"
                      (<= s 0.95) "likely-slower"
                      :else "same"))))

(defn geomean [rs]
  (if (empty? rs) 0.0 (Math/exp (/ (reduce + (map (fn [r] (Math/log r)) rs)) (count rs)))))

(defn run-engine
  "one engine's A/B: prime both sides, RUNS alternating processes a side -> {:names :base :new :load}"
  [root prog n k engine benv nenv]
  (let [argv [(str root "/bin/vs") "run" prog n]
        prime (fn [label env]
                (let [r (sh [(str root "/bin/vs") "run" prog "1000"]
                            {:cwd root :env (if (= engine "native") (assoc env "VS_RUN_ENGINE" "native") env)})]
                  (check! (str label " " engine " prime") r)
                  (err "lever-ab: " label " " engine " primed")))
        _ (prime "base" benv)
        _ (prime "new" nenv)
        l0 (load-of)
        [bo no] (loop [i 0 bo [] no []]
                  (if (< i k)
                    (let [b (check! (str "base " engine " " (inc i)) (sh argv {:cwd root :env benv}))
                          w (check! (str "new " engine " " (inc i)) (sh argv {:cwd root :env nenv}))]
                      (err "lever-ab: " engine " " (inc i) "/" k)
                      (recur (inc i) (conj bo b) (conj no w)))
                    [bo no]))
        [names b] (summarize bo)
        [_ w] (summarize no)]
    {:names names :base b :new w :load (str l0 " → " (load-of))}))

(defn measure [args]
  (let [root (arg args "--root" nil)
        prog (arg args "--prog" nil)
        bpair (arg args "--base" nil)
        npair (arg args "--new" nil)
        benv0 (kv-env (arg args "--base-env" nil))
        nenv0 (kv-env (arg args "--new-env" nil))
        k (parse-long (arg args "--runs" "5"))
        n (arg args "--n" "100000")
        eng (arg args "--engine" "both")
        engines (if (= eng "both") ["native" "wasmtime"] (if (or (= eng "native") (= eng "wasmtime")) [eng] nil))
        cache (arg args "--cache" nil)
        out (arg args "--out" nil)]
    (when (or (nil? root) (not (str/starts-with? root "/")) (nil? prog) (not (str/starts-with? prog "/"))
              (nil? k) (< k 1) (nil? engines)
              (and (nil? bpair) (nil? npair) (= benv0 nenv0)))
      (throw (ex-info (str "usage: lever-ab --root <tree> --prog <rows file> [--base <pair dir>] [--new <pair dir>]"
                           " [--base-env K=V,…] [--new-env K=V,…] [--engine native|wasmtime|both] [--runs 5] [--n 100000]"
                           " [--cache <dir>] [--out <rows.tsv>] — the two sides must differ by a pair or an env")
                      {:exit 2})))
    (let [at (sh-line ["date" "+%Y-%m-%d %I:%M %p ET"] {:env {"TZ" "America/New_York"}})
          commit (sh-line ["git" "-C" root "rev-parse" "--short=12" "HEAD"] {})
          results (reduce (fn [m e]
                            (assoc m e (run-engine root prog n k e (side-env e bpair benv0 cache) (side-env e npair nenv0 cache))))
                          {} engines)
          bad (atom false)
          tsv (atom [])]
      (println "lever-ab:" prog "·" at)
      (println "  tree:" commit "· base pair" (pair-id root bpair) (env-str benv0) "· new pair" (pair-id root npair) (env-str nenv0)
               "·" k "processes a side, alternating · n" n)
      (doseq [e engines]
        (let [{names :names bs :base nw :new load :load} (get results e)
              rows (mapv (fn [nm] (let [b (get bs nm) w (get nw nm)] [nm b w (verdict b w)])) names)
              sp (keep (fn [[_ b w v]] (when (and (not= v "DIFFER") (not= v "unrated")) (/ (:med b) (:med w)))) rows)
              cnt (fn [v] (count (filter (fn [r] (= v (nth r 3))) rows)))
              agree (- (count rows) (cnt "DIFFER"))]
          (println (str "  engine " e " · load " load))
          (println (apply str (pad "row" 26) (pad "base ns [lo–hi]" 30) (pad "new ns [lo–hi]" 30) (pad "speedup" 10) "verdict"))
          (doseq [[nm b w v] rows]
            (println (apply str (pad nm 26)
                            (pad (str (f1 (:med b)) " [" (f1 (:lo b)) "–" (f1 (:hi b)) "]") 30)
                            (pad (str (f1 (:med w)) " [" (f1 (:lo w)) "–" (f1 (:hi w)) "]") 30)
                            (pad (if (> (:med w) 0.0) (str "×" (f2 (/ (:med b) (:med w)))) "-") 10)
                            (if (= v "DIFFER") (str "DIFFER base " (:ans b) " new " (:ans w)) v)))
            (swap! tsv conj (str nm "\t" e "\t" (:med b) "\t" (:lo b) "\t" (:hi b) "\t" (:med w) "\t" (:lo w) "\t" (:hi w) "\t" v)))
          (when (< agree (count rows)) (reset! bad true))
          (println (str "lever-ab: " prog " · engine " e " · improved " (cnt "IMPROVED") "/" (count rows)
                        " (likely " (cnt "likely") ") · regressed " (cnt "REGRESSED")
                        " · geomean speedup ×" (f2 (geomean sp)) " · answers " agree "/" (count rows)))))
      (when out
        (spit out (apply str "row\tengine\tbase_med\tbase_lo\tbase_hi\tnew_med\tnew_lo\tnew_hi\tverdict\n"
                         (map (fn [l] (str l "\n")) @tsv))))
      (if @bad 1 0))))

(let [code (try (measure (vec *command-line-args*))
                (catch Exception e
                  (let [m (ex-message e) x (:exit (ex-data e))]
                    (when (and m (not= m "")) (err "lever-ab: " m))
                    (if (number? x) x 1))))]
  (when (not= code 0) (System/exit code)))
