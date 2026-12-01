(ns vs-nrepl-engine
  "The nREPL engine — vs.nrepl.server over stdin/stdout, run by the vs-nrepl host (vs/repl/vs-nrepl), which owns
   the TCP listener and the connections (vs/repl/REPL-DECISIONS.md E3).

   Wire, both directions: a bencode integer (the connection) then one bencode message, repeated. The host writes
   ONE request at a time and the next only after this engine's idle mark, so a rebuild abandons nothing but the
   running request. Connection -1 carries control, never a client's bytes:

     engine -> host   {mark ready replayed <n>}    up; n journal entries replayed
                      {mark busy conn id session}  an eval / load-file started (the host may kill it now)
                      {mark idle}                  the request is answered; send the next
     host -> engine   {op abandoned conn id session why}   the rebuild abandoned that request (why: \"interrupt\"
                                                           — an interrupt request follows — or the crash's text)

   Environment: VS_REPL_JOURNAL (written after every request that changes it), VS_REPL_REPLAY (a rebuild),
   VS_NREPL_NONCE (the session-id prefix), PWD / VS_REPL_ROOT / VS_REPL_PATH (the classpath, vs.repl.session).

   THE WATCH (vs-nrepl --watch DIR, the old valuescript-nrepl --watch): VS_NREPL_WATCH names the roots (absolute,
   `:`-separated) and VS_SRC_CACHE the source registry's cache. The engine then binds src / src-defs / src-raw / src!
   and the buffer's src-save! / src-revert! / src-dirty / src-eval (vs.src-eval) over a registry — VS_SRC_EVAL_ON_SAVE:
   a src-save! evaluates the saved file into the instance — and while no request is waiting it ticks a vs.watcher
   every VS_NREPL_WATCH_MS (default 50 ms; while a change is pending, only until its debounce runs out —
   vs.watcher/next-wait-ms): a watched file
   that changed is re-parsed into the registry (a new version — vs src history shows it) and, a .vs/.clj/.cljc/.cljs
   one, evaluated into the instance as a loaded file (journaled, so a rebuild replays it); the others the watcher
   watches (.edn, JavaScript, TypeScript) are announced only, as watcher.js's were. Marks to the host:
   {mark watching roots …} once, {mark watch path … error \"\"|<text>} per reload."
  (:require [clojure.string :as str]
            [vs.term.io :as io]
            [vs.nrepl.bencode :as b]
            [vs.nrepl.server :as srv]
            [vs.repl.session :as rs]
            [vs.src-api :as api]
            [vs.src-eval :as sev]
            [vs.watcher :as w]))

(defn send! [conn m] (io/write! (str "i" conn "e" (b/encode m))))
(defn- mark! [m] (send! -1 m))

(def journal-path (io/getenv "VS_REPL_JOURNAL"))

(defn- save-journal! []
  (when (and journal-path (not= "" journal-path))
    (spit journal-path (rs/journal-encode @rs/journal))))

(defn- replay! []
  (let [p (io/getenv "VS_REPL_REPLAY")]
    (if (and p (not= "" p))
      (let [t (vs.core/rt-try-any (fn [] (slurp p)))]
        (if (string? t)
          (let [entries (rs/journal-decode t)]
            (reset! rs/journal [])
            (srv/replay! entries)
            (save-journal!)
            (count entries))
          0))
      0)))

(defn- control! [m]
  (when (= "abandoned" (get m "op"))
    (srv/abandoned! (get m "conn") (get m "id") (get m "session") (str (get m "why")) send!)))

(defn- request! [conn msg]
  (when (srv/busy-op? msg)
    (mark! {"mark" "busy" "conn" conn "id" (get msg "id") "session" (or (get msg "session") "")}))
  (let [n (count @rs/journal)
        r (vs.core/rt-try-any (fn [] (srv/handle conn msg send!)))]
    (when (or (vs.core/rt-thrown? r) (vs.core/rt-trip? r))
      ;; a fault in the server itself (not the user's code, which eval-input catches): answer, keep serving
      (send! conn {"id" (get msg "id") "status" ["error" "done"]
                   "err" (str "vs-nrepl: " (pr-str (vs.core/rt-thrown-value r)) "\n")}))
    (when (not= n (count @rs/journal)) (save-journal!))))

(def watcher (atom nil))

(defn- read-input
  "the next stdin chunk; while a watch runs, the watcher ticks whenever no request arrives within its interval"
  []
  (let [wt @watcher]
    (if (nil? wt)
      (io/read-chunk 65536)
      (loop []
        (if (io/ready? (w/next-wait-ms wt (System/currentTimeMillis)))
          (io/read-chunk 65536)
          (do (w/poll! wt) (recur)))))))

(defn- watch-reload!
  "a watched file changed: evaluated into the instance as a loaded file (journaled), then announced"
  [abs src]
  (let [r (vs.core/rt-try-any (fn [] (nth (rs/eval-input (rs/new-session) "watch" src (fn [t] nil) nil true) 1)))
        bad (if (or (vs.core/rt-thrown? r) (vs.core/rt-trip? r))
              (pr-str (vs.core/rt-thrown-value r))
              (some (fn [x] (when (:error x) (:error x))) r))]
    (save-journal!)
    (mark! {"mark" "watch" "path" abs "error" (or bad "")})))

(defn- evaluable?
  "watcher.js's isClj: the watched files a reload evaluates — .edn and the script files are only announced"
  [abs]
  (let [e (api/extname abs)] (some (fn [x] (= x e)) [".vs" ".clj" ".cljc" ".cljs"])))

(def default-watch-ms
  "the watch's tick when VS_NREPL_WATCH_MS is unset: 50 ms (was 250). Each tick stats every watched path (~0.5 KB of
   slab a path, vs.watcher's MEMORY note); a slab that runs out is the host's rebuild, which replays the journal"
  50)

(defn watch-interval-ms
  "VS_NREPL_WATCH_MS (a positive integer, ms; `vs-nrepl --env VS_NREPL_WATCH_MS=<n>`), else default-watch-ms"
  []
  (let [v (io/getenv "VS_NREPL_WATCH_MS")
        n (when (and v (re-matches #"[0-9]+" v)) (parse-long v))]
    (if (and n (pos? n)) n default-watch-ms)))

(defn- start-watch!
  "VS_NREPL_WATCH's roots watched, the src API bound over the registry the watch keeps live"
  []
  (let [v (io/getenv "VS_NREPL_WATCH")
        roots (if (and v (not= "" v)) (vec (remove (fn [x] (= x "")) (str/split v #":"))) [])]
    (when (seq roots)
      (let [cache (io/getenv "VS_SRC_CACHE")
            reg (api/make-registry {:cache (if (and cache (not= "" cache)) cache nil)
                                    :cwd (or (io/getenv "PWD") "/")})]
        ;; src-save! writes a buffer to its file; VS_SRC_EVAL_ON_SAVE: it is then evaluated into the instance, as a
        ;; watched file's reload is (the watcher never re-reads this process's own writes)
        (sev/install-src-api! reg (let [v (io/getenv "VS_SRC_EVAL_ON_SAVE")]
                                    (if (and v (not= "" v) (not= "0" v) (not= "false" v))
                                      (fn [abs src] (watch-reload! abs src))
                                      nil)))
        (reset! watcher (w/start-watcher roots {:registry reg :interval-ms (watch-interval-ms)
                                                :on-change (fn [abs r]
                                                             (if (evaluable? abs)
                                                               (watch-reload! abs (:source r))
                                                               (mark! {"mark" "watch" "path" abs "error" ""})))
                                                :on-error (fn [abs e] (mark! {"mark" "watch" "path" abs
                                                                              "error" (str (ex-message e))}))}))
        (mark! {"mark" "watching" "roots" (str/join ":" roots)})))))

(defn serve []
  (loop [buf ""]
    (let [chunk (read-input)]
      (when chunk
        (let [[vs rest] (b/decode (str buf chunk))
              n (count vs)
              pairs (quot n 2)]
          (loop [i 0]
            (when (< i pairs)
              (let [conn (nth vs (* 2 i)) msg (nth vs (inc (* 2 i)))]
                (if (= conn -1) (control! msg) (request! conn msg))
                (mark! {"mark" "idle"})
                (recur (inc i)))))
          ;; an odd count: the last value is a connection whose message has not arrived yet
          (recur (if (odd? n) (str "i" (nth vs (dec n)) "e" rest) rest)))))))

(rs/install! (rs/project-classpath))
(let [nc (io/getenv "VS_NREPL_NONCE")] (when (and nc (not= "" nc)) (reset! srv/nonce nc)))
(mark! {"mark" "ready" "replayed" (replay!)})
(start-watch!)
(serve)
