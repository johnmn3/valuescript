(ns vs.nrepl.server
  "vs.nrepl.server — the nREPL protocol over the REPL engine (vs/repl/REPL-DECISIONS.md rulings 2 and 6). No IO
   here: `handle` takes a connection id, a decoded request (a map with string keys, vs.nrepl.bencode) and a `send`
   function (send conn reply-map); it answers by calling `send`, as many times as the op needs. The program
   (vs/repl/nrepl.vs) frames the wire; the host (vs/repl/vs-nrepl) owns TCP.

   Ops: clone close describe ls-sessions eval load-file interrupt stdin info lookup complete completions.

   Sessions are binding sets over ONE runtime (ruling 6): each nREPL session is a vs.repl.session map (*ns*, *1 *2
   *3 *e); vars and loaded namespaces are the instance's, shared. A request without a session uses the implicit
   default session (\"\").

   Interrupt and crash are the host's (ruling 2): it kills a busy engine and starts a fresh one that replays the
   journal; then it tells the fresh engine what was abandoned (`abandoned!`), and the engine answers the
   interrupted request itself — status interrupted, done — and the interrupt request — done. A request whose
   interrupt-id names nothing running answers session-idle. The journal also records session clones and closes
   (an entry whose text is \"\": ns \"\" closes, any other ns clones), so a rebuild restores the sessions too." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.repl.eval :as ev]
            [vs.repl.session :as rs]
            [vs.repl.vocab :as vocab]))

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare text-field)

;; ── state ───────────────────────────────────────────────────────────────────────────────────────────────────

(def sessions (atom {"" (rs/new-session)}))   ;; id -> session map; "" is the default session
(def counter (atom 0))                         ;; clones made (the replay restores it)
(def abandoned (atom nil))                     ;; {:conn :id :session :why} — what the last rebuild abandoned
(def nonce (atom "vs"))                        ;; the session-id prefix (the host's, constant across rebuilds)

(def op-names ["clone" "close" "complete" "completions" "describe" "eval" "info" "interrupt" "load-file" "lookup"
               "ls-sessions" "stdin"])

(defn- reply
  "a reply to msg: its id and session, then m"
  [msg m]
  (merge (into {} (filter (fn [[k v]] (and (some? v) (not= "" v))) {"id" (get msg "id") "session" (get msg "session")}))
         m))

(defn- done [send conn msg & statuses] (send conn (reply msg {"status" (vec (concat statuses ["done"]))})))

;; ── sessions ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- new-id [] (str @nonce "-" (swap! counter inc)))

(defn- cloned
  "a new session map with parent's *ns* and output settings (nREPL's clone copies the parent's bindings)"
  [parent nm]
  (merge (assoc (rs/new-session) :ns nm) (select-keys (or parent {}) rs/knob-keys)))

(defn clone!
  "a new session id, its bindings copied from session `from` (its *ns*, its output settings), journaled with its
   parent (kind `from:<id>`) so a rebuild copies the same settings"
  [from]
  (let [id (new-id)
        p (get @sessions from)
        nm (or (:ns p) "user")]
    (swap! sessions assoc id (cloned p nm))
    (swap! rs/journal conj {:session id :ns nm :text "" :kind (str "from:" from)})
    id))

(defn close! [id]
  (swap! sessions dissoc id)
  (swap! rs/journal conj {:session id :ns "" :text ""})
  nil)

(defn replay!
  "re-runs journal entries (a rebuild): clones, closes and inputs, output suppressed -> the number of entries"
  [entries]
  (doseq [e entries]
    (let [id (:session e)]
      (cond
        (and (= "" (:text e)) (= "" (:ns e))) (close! id)
        (= "" (:text e)) (let [k (or (:kind e) "")
                               parent (if (str/starts-with? k "from:") (get @sessions (subs k 5)) nil)]
                           (swap! counter inc)
                           (swap! sessions assoc id (cloned parent (:ns e)))
                           (swap! rs/journal conj e))
        :else (let [s (assoc (or (get @sessions id) (rs/new-session)) :ns (:ns e))
                    [s2 _] (rs/eval-input s id (:text e) (fn [_] nil) nil (= "file" (:kind e)))]
                (swap! sessions assoc id s2)))))
  (count entries))

;; ── eval ────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- ex-class [r]
  (cond (:read-error r) "vs.repl/ReadError"
        (:abort r) "vs.repl/OutputLimit"          ;; printed past *output-limit*: stopped (OUTPUT-CONTROL.md §5.2)
        (str/starts-with? (str (:error r)) "Syntax error") "vs.repl/CompilerError"
        :else "vs.repl/ExecutionError"))

(defn eval-code
  "evaluates code in the request's session (in its ns when the request names one), streaming out, one value or
   error per form, then done"
  [conn msg send code file?]
  (let [sid (or (get msg "session") "")
        s0 (get @sessions sid)
        s0 (if (text-field msg "ns") (assoc s0 :ns (text-field msg "ns")) s0)
        on-out (fn [text] (send conn (reply msg {"out" text})))
        on-result (fn [r]
                    (if (:error r)
                      (do (send conn (reply msg {"err" (str (:error r) "\n")}))
                          (send conn (reply msg {"ex" (ex-class r) "root-ex" (ex-class r) "status" ["eval-error"]})))
                      (send conn (reply msg {"value" (:printed r) "ns" (ev/current-ns)}))))
        [s2 _] (rs/eval-input s0 sid code on-out on-result file?)]
    (swap! sessions assoc sid s2)
    (done send conn msg)))

;; ── lookup ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- arglists-lines
  "a vocabulary arglists string \"([x] [x y])\" as nREPL's arglists-str: one arglist per line"
  [al]
  (if al (str/replace (subs al 1 (dec (count al))) "] [" "]\n[") nil))

(defn info-map
  "what a symbol names in namespace nm: {name ns doc arglists-str}, or nil"
  [nm sym]
  (let [sp (ev/split-name sym)
        nsp (nth sp 0)
        base (nth sp 1)
        full (if nsp (let [a (vs.analyzer-scope/nsc-resolve-alias (rs/nsc-for nm) nsp)] (if (string? a) a nsp)) nil)
        cands (if nsp [(str full "/" base)] [(str nm "/" sym) (str "user/" sym)])
        metas @ev/var-meta
        qn (some (fn [k] (if (contains? metas k) k nil)) cands)]
    (cond
      qn (let [m (get metas qn) q (ev/split-name qn)]
           (into {} (filter (fn [[_ v]] (some? v))
                            {"ns" (nth q 0) "name" (nth q 1) "doc" (:doc m)
                             "arglists-str" (if (seq (:arglists m)) (str/join "\n" (map pr-str (:arglists m))) nil)})))
      (some (fn [k] (contains? @ev/globals k)) cands)
      (let [k (some (fn [k] (if (contains? @ev/globals k) k nil)) cands) q (ev/split-name k)]
        {"ns" (nth q 0) "name" (nth q 1)})
      (contains? @ev/vocab (if (and full (or (= full "clojure.core") (= full "vs.core"))) base sym))
      (let [k (if (and full (or (= full "clojure.core") (= full "vs.core"))) base (if full (str full "/" base) sym))
            q (ev/split-name k)
            al (get vocab/arglists k)]
        (into {} (filter (fn [[_ v]] (some? v))
                         {"ns" (or (nth q 0) "clojure.core") "name" (nth q 1)
                          "arglists-str" (arglists-lines al)})))
      (and full (contains? @ev/vocab (str full "/" base)))
      (let [al (get vocab/arglists (str full "/" base))]
        (into {} (filter (fn [[_ v]] (some? v))
                         {"ns" full "name" base "arglists-str" (arglists-lines al)})))
      :else nil)))

;; ── the ops ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn- session-ns [msg] (or (:ns (get @sessions (or (get msg "session") ""))) "user"))

;; a client may send a field it has no value for as the integer 0 (Calva encodes null / undefined as i0e)
(defn- text-field [msg k] (let [v (get msg k)] (if (and (string? v) (not= "" v)) v nil)))
(defn- msg-ns [msg] (or (text-field msg "ns") (session-ns msg)))
(defn- sym-of [msg] (or (text-field msg "sym") (text-field msg "symbol") ""))

(defn- op-clone [conn msg send]
  (send conn (reply msg {"new-session" (clone! (or (get msg "session") "")) "status" ["done"]})))

(defn- op-close [conn msg send]
  (close! (get msg "session"))
  (done send conn msg "session-closed"))

(defn- op-describe [conn msg send]
  (send conn (reply msg {"ops" (into {} (map (fn [o] [o {}]) op-names))
                         "versions" {"nrepl" {"major" 1 "minor" 3 "incremental" 0 "version-string" "1.3.0"}
                                     "valuescript" {"major" 0 "minor" 1 "incremental" 0 "version-string" "0.1.0"}}
                         "aux" {"current-ns" (session-ns msg)}
                         "status" ["done"]})))

(defn- op-ls-sessions [conn msg send]
  (send conn (reply msg {"sessions" (vec (sort (remove (fn [k] (= "" k)) (keys @sessions)))) "status" ["done"]})))

(defn- op-eval [conn msg send]
  (eval-code conn msg send (or (text-field msg "code") "") false))

(defn- op-load-file [conn msg send]
  (eval-code conn (dissoc msg "ns") send (or (text-field msg "file") "") true))

(defn- op-interrupt [conn msg send]
  (let [a @abandoned
        target (get msg "interrupt-id")]
    (if (and a (= (:session a) (or (get msg "session") "")) (or (nil? target) (= target (:id a))))
      (do (reset! abandoned nil)
          (send (:conn a) {"id" (:id a) "session" (:session a) "status" ["interrupted"]})
          (send (:conn a) {"id" (:id a) "session" (:session a) "status" ["done"]})
          (done send conn msg))
      (done send conn msg "session-idle"))))

(defn- op-stdin [conn msg send]
  ;; v1 evaluates nothing that reads *in*: the input is accepted and dropped
  (done send conn msg))

(defn- op-info [conn msg send]
  (let [m (info-map (msg-ns msg) (sym-of msg))]
    (if m
      (send conn (reply msg (assoc m "status" ["done"])))
      (done send conn msg "no-info"))))

(defn- op-lookup [conn msg send]
  (let [m (info-map (msg-ns msg) (sym-of msg))]
    (if m
      (send conn (reply msg {"info" m "status" ["done"]}))
      (done send conn msg "no-info"))))

(defn- op-complete [conn msg send]
  (let [nm (msg-ns msg)
        ;; nREPL's completions op says prefix; cider-nrepl's complete (what Calva sends) says symbol
        p (or (get msg "prefix") (get msg "symbol"))
        cs (rs/completions nm (if (string? p) p ""))]
    (send conn (reply msg {"completions" (mapv (fn [[c kind]] {"candidate" c "type" (if (= kind :var) "var" "function")}) cs)
                           "status" ["done"]}))))

(def ops
  {"clone" op-clone "close" op-close "describe" op-describe "ls-sessions" op-ls-sessions "eval" op-eval
   "load-file" op-load-file "interrupt" op-interrupt "stdin" op-stdin "info" op-info "lookup" op-lookup
   "complete" op-complete "completions" op-complete})

(defn busy-op?
  "does this request evaluate (the host may kill the engine while it runs)?"
  [msg]
  (let [sid (get msg "session")]
    (and (contains? #{"eval" "load-file"} (get msg "op"))
         (or (nil? sid) (= "" sid) (contains? @sessions sid)))))

(defn handle
  "answers one request through send"
  [conn msg send]
  (let [op (get msg "op") sid (get msg "session") f (get ops op)]
    (cond
      (not (map? msg)) nil
      (and sid (not= "" sid) (not (contains? @sessions sid))) (done send conn msg "error" "unknown-session")
      (nil? f) (done send conn msg "error" "unknown-op")
      :else (f conn msg send))))

;; ── what a rebuild abandoned (the host's control messages) ─────────────────────────────────────────────────

(defn abandoned!
  "the host rebuilt the engine while request {conn id session} ran: why is \"interrupt\" (an interrupt request
   follows, op-interrupt answers both) or the crash's text (answered here: the request ends in an error)"
  [conn id session why send]
  (if (= why "interrupt")
    (reset! abandoned {:conn conn :id id :session (or session "")})
    (let [msg {"id" id "session" session}]
      (send conn (reply msg {"err" (str "the engine stopped (" why "); the session was rebuilt from its journal\n")}))
      (send conn (reply msg {"ex" "vs.repl/EngineCrash" "root-ex" "vs.repl/EngineCrash" "status" ["eval-error"]}))
      (done send conn msg))))
