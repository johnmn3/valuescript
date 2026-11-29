(ns vs.toolchain.session-engine
  "vs.toolchain.session-engine — THE SESSION's seam to engine B (Bazel build-out W2-C, session integration): the contract
   toolchain/session-start.vs calls so that an edit sent to a running session flows through the engine — the engine
   plans the actions, a VS-leg action executes on THE SESSION's own install path (the form sent as one request, exactly
   as the fast loop sends it; nothing recompiled that the session would not compile), and its result and the session's
   action log go through the CAS. This namespace is the stand-in for the engine-B planner (W2-B,
   claude/bazel-w2-engine) and the CAS (W2-A, claude/bazel-w2-cas) until those land: the four functions below are the
   seam they replace — `plan`, `lookup`, `record!`, `log!` — and their shapes are the contract.

     ACTION   {:kind \"vs-session-eval\" | \"vs-session-load\" :key <sha256 hex> :input <sha256 hex of the request's bytes>
               :op <session op>} — one action a build request (eval, load); stat · dump · quit are not build actions
               and plan to none. The key chains: sha256 of the seam's tag, the kind, the session's salt (the install
               bundle's content key, the builder image, the posture words and the startup's stale forms), the previous
               action's key and the input — so a request's key names everything the session's state at that request
               depends on, and an identical session replays identical keys.
     TIERS    tier 1 the action cache under <cas>/ac (this host's, VS_ENGINE_B_CAS, else <session cache>/engine-b);
              tier 2 a second root (VS_ENGINE_B_REMOTE: a shared directory, the remote cache's stand-in) — a tier-2 hit
              is copied into tier 1. An entry is the digest of the action's output; the output's bytes live in <cas>/cas.
     HIT      a hit still sends the request: THE SESSION's state is the process's own, and the install of a cached
              result into a live session without the request is the engine's executor (W2-B) — not this seam. The
              session's answer is then checked against the cached digest: `hit` when equal, `hit-diverged` when not
              (a determinism defect, logged, never hidden).
     LOG      one `ACT <n> <kind> <key12> <miss|hit|hit-diverged> <t1|t2|-> out=<digest12>` line an action on stderr; the
              whole log written to the CAS at the end and its digest on the SES line.

   Off unless VS_ENGINE_B=1 (the env handoff toolchain/session-start.vs reads): with it off nothing here runs and the
   fast loop is byte-for-byte as before. New namespace: carries no records (W0-B ruling)." {:vs/lang true}
  (:require [vs.toolchain.session :as s]))

(def seam-tag "session-engine 1")

(defn- env [k] (let [v (System/getenv k)] (when (and v (not= v "")) v)))

(defn config
  "the engine's configuration for a session whose cache is `cache`, or nil when VS_ENGINE_B is not 1"
  [cache]
  (when (= (env "VS_ENGINE_B") "1")
    (let [root (or (env "VS_ENGINE_B_CAS") (s/join cache "engine-b"))
          remote (env "VS_ENGINE_B_REMOTE")]
      (s/mkdirs! (s/join root "ac"))
      (s/mkdirs! (s/join root "cas"))
      {:root root :remote remote :log (atom []) :prev (atom "") :n (atom 0)})))

(defn salt
  "the session's salt: what every action's output depends on besides the requests before it"
  [bundle builder words stale-forms]
  (s/sha (apply str (interpose "\n" (concat [seam-tag (s/sha bundle) builder] words [(s/sha (apply str stale-forms))])))))

(def ^:private kinds {"eval" "vs-session-eval" "load" "vs-session-load"})

(defn plan
  "the actions one request plans: [action] for a build request, [] for any other; `input` the bytes the action reads
   (an eval's form, a load's file text and name)"
  [eng salt op input]
  (if-let [kind (get kinds op)]
    (let [in (s/sha input)
          key (s/sha (str seam-tag "\n" kind "\n" salt "\n" @(:prev eng) "\n" in))]
      (reset! (:prev eng) key)
      [{:kind kind :key key :input in :op op}])
    []))

(defn- ac-path [root key] (s/join (s/join root "ac") key))

(defn- cas-path [root d] (s/join (s/join root "cas") d))

(defn- put-blob! [root bytes]
  (let [d (s/sha bytes) p (cas-path root d)]
    (when (not (s/exists? p))
      (let [tmp (str p ".tmp-" (System/currentTimeMillis))] (spit tmp bytes) (s/rename! tmp p)))
    d))

(defn- put-ac! [root key d]
  (let [p (ac-path root key) tmp (str p ".tmp-" (System/currentTimeMillis))] (spit tmp d) (s/rename! tmp p)))

(defn lookup
  "{:tier 1|2 :out <digest>} for an action whose output the cache holds (its AC entry and its blob both present), else nil"
  [eng action]
  (let [k (:key action) r (:root eng) x (:remote eng)
        in-root (fn [root] (let [a (ac-path root k)]
                             (when (s/exists? a) (let [d (slurp a)] (when (s/exists? (cas-path root d)) d)))))]
    (if-let [d (in-root r)]
      {:tier 1 :out d}
      (when x
        (when-let [d (in-root x)]
          (put-blob! r (slurp (cas-path x d)))
          (put-ac! r k d)
          {:tier 2 :out d})))))

(defn- blank-field
  "row with its k-th space-separated field (from 0) replaced by `_`"
  [row k]
  (let [f (s/split-on row 32)] (if (> (count f) k) (apply str (interpose " " (assoc f k "_"))) row)))

(defn output-bytes
  "an action's output as the CAS keeps it: the session's rows for the request, one a line, less what is the clock's —
   MEASURED (two identical sessions, 2026-11-28, the W2-C fixture): every T row (the request's timing row) differs whole,
   a V row only in its seventh field and a D row only in its sixth (both µs walls); every other row and field is the
   same byte for byte. So T rows are dropped and those two fields read `_`; the request id (a row's second word) stays —
   the ids replay with the session"
  [rows]
  (apply str (keep (fn [r] (cond (s/starts? r "T ") nil
                                 (s/starts? r "V ") (str (blank-field r 6) "\n")
                                 (s/starts? r "D ") (str (blank-field r 5) "\n")
                                 :else (str r "\n")))
                   rows)))

(defn record!
  "the action done: its output into the CAS (and its AC entry, on a miss), its log line kept and returned"
  [eng action hit rows]
  (let [r (:root eng)
        d (put-blob! r (output-bytes rows))
        _ (when (nil? hit) (put-ac! r (:key action) d))
        status (cond (nil? hit) "miss" (= (:out hit) d) "hit" :else "hit-diverged")
        n (swap! (:n eng) inc)
        line (str "ACT " n " " (:kind action) " " (subs (:key action) 0 12) " " status " "
                  (if hit (str "t" (:tier hit)) "-") " out=" (subs d 0 12))]
    (swap! (:log eng) conj {:status status :tier (:tier hit) :line line})
    line))

(defn summary
  "the log written to the CAS -> {:actions n :miss m :hit h :t1 a :t2 b :diverged d :log <digest>}"
  [eng]
  (let [log @(:log eng)
        cnt (fn [f] (count (filter f log)))
        d (put-blob! (:root eng) (apply str (map (fn [e] (str (:line e) "\n")) log)))]
    {:actions (count log) :miss (cnt (fn [e] (= (:status e) "miss"))) :hit (cnt (fn [e] (= (:status e) "hit")))
     :t1 (cnt (fn [e] (= (:tier e) 1))) :t2 (cnt (fn [e] (= (:tier e) 2)))
     :diverged (cnt (fn [e] (= (:status e) "hit-diverged"))) :log d}))
