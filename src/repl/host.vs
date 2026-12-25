(ns vs-repl-host
  "host.vs — the VS REPL's host, in VS (it replaces vs/repl/vs-repl and engine.py): the engine (vs/repl/repl.vs, a
   linked program) in a child process, kept alive across C-c. It runs on the native host with the vs.host bridge and
   the terminal both on (vs-load --host --term): the terminal's raw mode, its byte pump and its in-band events are
   the host's, and arrive here as events of family tty; the child is the host's proc family, its stdin, stdout and
   stderr pipes (handles of the net family). What the REPL's one host duty MEANS (vs/repl/REPL-DECISIONS.md ruling 2)
   is this program's:

     * the engine's stdout is relayed to the terminal, its marks (ESC _ vsrepl:<what> ESC \\ — ready:<n>, busy,
       idle) read and stripped;
     * C-c while the engine is BUSY (a 0x03 among the terminal's bytes — a key, or SIGINT delivered in-band) kills the
       engine and rebuilds the session: a fresh engine replays the journal of completed inputs, output suppressed, and
       the host reports the inputs and the time;
     * C-c while the engine is idle goes to the line editor (it clears the line);
     * an engine that dies on its own (a trap: nothing inside wasm catches it) is rebuilt the same way, the loader's
       trap line named in the notice;
     * the engine exiting 0 (C-d, :quit) ends the host.

       vs-aot --host --term --inherit-env --dir /::/ host.wasm <vs-aot> <vs-src> [--env NAME=VALUE]... --engine <repl.wasm>

   <vs-aot> runs the engine (its native build); <vs-src> is VS's library sources (the engine's classpath tail). Off a
   terminal (the host announced no tty family) the engine runs with this process's stdin, stdout and stderr: plain
   lines, no marks, no rebuilds. The engine is announced VS_TERM=raw-relay, COLUMNS and LINES (the size the host
   last reported), VS_REPL_HOST=1, VS_REPL_JOURNAL, VS_REPL_HISTORY (default ~/.vs_repl_history), PWD and
   VS_REPL_PATH (VS_REPL_PATH's roots, then <vs-src>); VS_REPL_ROOT, VS_REPL_HISTORY and HOME pass through.

   Differences from vs-repl, named: the engine is the native build (vs-aot), so a trap is the loader's line
   (`vs-load: trap: …`), named in the notice in wasmtime's words; a .vs engine is refused (compiling is the front's);
   SIGTERM or SIGHUP end the host from its pump, which kills the engine and restores the terminal but leaves the
   journal's scratch directory."
  (:require [vs.host :as host]
            [vs.base.bin :as bin]
            [clojure.string :as str]))

;; The engine's streams are text with escape sequences: a frame's bytes arrive as a binary (vs.base.bin/from-b64) and
;; are read as their one string view (rt-bin-str), the buffers joined as strings (the core's `bytes`, byte for byte).
(def ESC (byte 27))

(defn- b64-text "the bytes base64 text names, as a string (one string view of the binary)" [t]
  (vs.core/rt-bin-str (bin/from-b64 t)))

;; ── the command line ─────────────────────────────────────────────────────────────────────────────────────────
(defn- die [msg]
  (binding [*out* *err*] (println (str "vs-repl: " msg))
    (println "usage: vs-repl [--wasmtime PATH] [--env NAME=VALUE]... [--engine repl.wasm]"))
  (System/exit 2))

(defn parse-args [argv]
  (let [[aot src & more] argv]
    (when (or (nil? aot) (nil? src)) (die "the host needs <vs-aot> <vs-src>"))
    (loop [a (vec more) o {:aot aot :src src :env [] :engine (System/getenv "VS_REPL_ENGINE")}]
      (if (= 0 (count a))
        o
        (let [x (first a)]
          (cond
            ;; --engine-image <vs-load> <img> <so>: the engine from its snapshot (vs.c, THE REPL SNAPSHOT) — vs-load maps the
            ;; image of an engine already past its load, so a start pays no namespace init
            (= x "--engine-image")
            (do (when (< (count a) 4) (die "--engine-image needs <vs-load> <image> <module.so>"))
                (recur (subvec a 4) (assoc o :image [(nth a 1) (nth a 2) (nth a 3)])))
            (contains? #{"--wasmtime" "--env" "--engine"} x)
            (do (when (< (count a) 2) (die (str x " needs a value")))
                (let [v (nth a 1)]
                  (cond (= x "--env") (do (when (nil? (str/index-of v "=")) (die "--env takes NAME=VALUE"))
                                          (recur (subvec a 2) (update o :env conj v)))
                        (= x "--engine") (recur (subvec a 2) (assoc o :engine v))
                        :else (recur (subvec a 2) o))))   ; --wasmtime: accepted, the engine runs natively
            :else (die (str "unknown argument " x))))))))

;; ── the engine's environment and command line (engine.py's guest_env, command) ───────────────────────────────
(defn- env-of [k] (let [v (System/getenv k)] (when (and v (not= v "")) v)))

(defn guest-env
  "the engine's environment as [[name value] …] in order: PWD, VS_REPL_PATH, the pass-throughs, the journal's, --env"
  [o journal]
  (let [kvs [["PWD" (or (env-of "PWD") "/")]
             ["VS_REPL_PATH" (str/join ":" (remove nil? [(env-of "VS_REPL_PATH") (:src o)]))]]
        kvs (reduce (fn [acc k] (if-let [v (env-of k)] (conj acc [k v]) acc)) kvs ["VS_REPL_ROOT" "VS_REPL_HISTORY" "HOME"])
        kvs (if journal (conj kvs ["VS_REPL_HOST" "1"] ["VS_REPL_JOURNAL" journal]) kvs)]
    (reduce (fn [acc kv] (let [i (str/index-of kv "=")]
                           (conj acc [(vs.core/rt-ssub kv 0 i) (vs.core/rt-ssub kv (inc i) (.-length kv))])))
            kvs (:env o))))

(defn- set-env [kvs k v]
  (let [i (first (keep-indexed (fn [j [kk _]] (when (= kk k) j)) kvs))]
    (if i (assoc kvs i [k v]) (conj kvs [k v]))))

(defn command [o kvs]
  (let [envs (mapcat (fn [[k v]] ["--env" (str k "=" v)]) kvs)]
    (if-let [[load img so] (:image o)]
      (into [load "--dir" "/::/"] (concat envs ["--image" img so "repl"]))
      (into [(:aot o) "--dir" "/::/"] (concat envs [(:engine o)])))))

;; ── the engine's marks on its stdout (engine.py's Marks) ─────────────────────────────────────────────────────
(def OPEN (str ESC "_vsrepl:"))
(def CLOSE (str ESC "\\"))

(defn- ends-with-byte? [s c] (and (pos? (.-length s)) (= c (.charCodeAt s (dec (.-length s))))))
(defn- ssub [s a z] (vs.core/rt-ssub s a z))
;; byte indexes, as ssub cuts (the host's .indexOf / .lastIndexOf count bytes; under B1 str/index-of counts UTF-16 units
;; in this namespace, which cut a buffer holding non-ASCII output at the wrong byte — U1b-BYTE-STRINGS-INVENTORY.md item 1)
(defn- bidx [s sub] (let [i (.indexOf s sub)] (when (>= i 0) i)))
(defn- bidx-from [s sub from] (let [i (bidx (ssub s from (.-length s)) sub)] (when i (+ from i))))
(defn- blast [s sub] (let [i (.lastIndexOf s sub)] (when (>= i 0) i)))

(defn marks-feed
  "buf (bytes held from before) and data -> [buf' parts]: parts [:data bytes] / [:mark text] in stream order; an
   ESC _ that is not ours passes through, a mark split across reads waits"
  [buf data]
  (loop [s (bytes buf data) out []]
    (let [n (.-length s)]
      (if (= n 0)
        ["" out]
        (let [i (bidx s (str ESC "_"))]
          (cond
            (nil? i) (if (ends-with-byte? s 27)
                       [(str ESC) (if (> n 1) (conj out [:data (ssub s 0 (dec n))]) out)]
                       ["" (conj out [:data s])])
            (pos? i) (recur (ssub s i n) (conj out [:data (ssub s 0 i)]))
            (< n (.-length OPEN)) (if (str/starts-with? OPEN s)
                                    [s out]
                                    (recur (ssub s 2 n) (conj out [:data (ssub s 0 2)])))
            (not (str/starts-with? s OPEN)) (recur (ssub s 2 n) (conj out [:data (ssub s 0 2)]))
            :else (let [j (bidx-from s CLOSE (.-length OPEN))]
                    (if (nil? j)
                      [s out]
                      (recur (ssub s (+ j 2) n) (conj out [:mark (ssub s (.-length OPEN) j)]))))))))))

;; ── the engine's stderr (engine.py's Stderr): lines pass through until the loader's report of a failed run ───
(def HEADERS ["vs-load: trap: " "vs-load: uncaught exception"])

(defn err-feed
  "state {:buf :report} and data -> [state' bytes-to-show]"
  [st data]
  (if (some? (:report st))
    [(update st :report (fn [r] (bytes r data))) ""]
    (let [s (bytes (:buf st) data)
          i (first (keep (fn [h] (bidx s h)) HEADERS))]
      (if (some? i)
        [(assoc st :buf "" :report (ssub s i (.-length s))) (ssub s 0 i)]
        (let [j (blast s "\n")]
          (if (nil? j)
            [(assoc st :buf s) ""]
            [(assoc st :buf (ssub s (inc j) (.-length s))) (ssub s 0 (inc j))]))))))

(def WORDS {"unreachable" "wasm `unreachable` instruction executed"
            "out of bounds table access" "undefined element: out of bounds table access"
            "undefined element" "undefined element: out of bounds table access"
            "call stack exhausted (or a native fault)" "call stack exhausted"})

(defn trap-line
  "the report's trap, in wasmtime's words (`wasm trap: …`), or the loader's line; nil with no report"
  [report]
  (when (and report (pos? (.-length report)))
    (let [line (str/trim (first (str/split report #"\n")))]
      (if (str/starts-with? line "vs-load: trap: ")
        (let [what (ssub line (.-length "vs-load: trap: ") (.-length line))]
          (str "wasm trap: " (get WORDS what what)))
        (str/replace line "vs-load: " "")))))

;; ── the session ──────────────────────────────────────────────────────────────────────────────────────────────
(def -o (atom nil))
(def -journal (atom nil))
(def -child (atom nil))        ; {:id :in :out :err}
(def -out-rid (atom nil))
(def -err-rid (atom nil))
(def -writes (atom #{}))
(def -marks (atom ""))
(def -err (atom {:buf "" :report nil}))
(def -busy (atom false))
(def -ready (atom false))
(def -rebuild-t0 (atom nil))
(def -early (atom 0))
(def -size (atom [24 80]))
(def -stdin-open (atom true))

(defn- out! [s] (when (pos? (.-length s)) (print s) (flush)))

(defn- read-req [h] (host/request! [:net :read h 65536 "b64"]))

(defn start! [replay?]
  (let [o (deref -o)
        [rows cols] (deref -size)
        kvs (-> (guest-env o (deref -journal))
                (set-env "VS_REPL_HISTORY" (or (env-of "VS_REPL_HISTORY") (str (or (env-of "HOME") "") "/.vs_repl_history")))
                (set-env "VS_TERM" "raw-relay") (set-env "COLUMNS" (str cols)) (set-env "LINES" (str rows)))
        kvs (if (and replay? (not (number? (wasi/path-filestat (deref -journal))))) (conj kvs ["VS_REPL_REPLAY" (deref -journal)]) kvs)
        v (host/value! [:proc :spawn (command o kvs) {"in" "pipe" "out" "pipe" "err" "pipe"}])
        c {:id (long (get v "id")) :in (long (get v "in")) :out (long (get v "out")) :err (long (get v "err"))}]
    (reset! -child c)
    (reset! -marks "")
    (reset! -err {:buf "" :report nil})
    (reset! -busy false)
    (reset! -ready false)
    (reset! -out-rid (read-req (:out c)))
    (reset! -err-rid (read-req (:err c)))))

(defn- drain-err!
  "the rest of the engine's stderr, to its end (the engine is gone): shown, its report kept"
  []
  (loop []
    (when-let [rid (deref -err-rid)]
      (let [m (host/await! rid)
            v (get m "v")]
        (if (or (contains? m "error") (get v "eof"))
          (reset! -err-rid nil)
          (let [[st show] (err-feed (deref -err) (b64-text (get v "data")))]
            (reset! -err st)
            (out! show)
            (reset! -err-rid (read-req (:err (deref -child))))
            (recur)))))))

(defn- kill! []
  (when-let [c (deref -child)]
    (try (host/value! [:proc :kill (:id c) 9]) (catch Exception e nil))
    (try (host/proc-wait (:id c)) (catch Exception e nil))
    (host/op! [:net :close (:in c)])
    (drain-err!)
    (host/op! [:net :close (:out c)])
    (host/op! [:net :close (:err c)])
    (reset! -out-rid nil)
    (reset! -child nil)))

(defn rebuild! [why]
  (kill!)
  (let [t (trap-line (:report (deref -err)))
        why (if t (str why ": " t) why)]
    (out! (str ESC "[0m" ESC "[?2004l\n" ESC "[2m;; " why " — rebuilding the session" ESC "[0m\n"))
    (reset! -rebuild-t0 (System/currentTimeMillis))
    (start! true)))

(defn- write-engine! [data]
  (when (and (pos? (.-length data)) (deref -child) (deref -stdin-open))
    (swap! -writes conj (host/request! [:net :write (:in (deref -child)) (bin/to-b64 data) "b64"]))))

(defn- on-mark! [x]
  (cond
    (= x "busy") (reset! -busy true)
    (= x "idle") (reset! -busy false)
    (str/starts-with? x "ready:")
    (do (reset! -ready true)
        (reset! -early 0)
        (when-let [t0 (deref -rebuild-t0)]
          (let [n (ssub x 6 (.-length x))]
            (out! (str ESC "[2m;; session rebuilt (" n " input" (if (= n "1") "" "s") " replayed, "
                       (- (System/currentTimeMillis) t0) " ms)" ESC "[0m\n"))
            (reset! -rebuild-t0 nil))))
    :else nil))

(defn- last-byte-index [s c]
  (loop [i (dec (.-length s))] (cond (< i 0) nil (= c (.charCodeAt s i)) i :else (recur (dec i)))))

(def SIZE-REPORT (re-pattern (str ESC "\\[8;([0-9]+);([0-9]+)t")))

(defn- note-size! [data]
  ;; the host reports a size in-band as ESC [ 8 ; rows ; cols t: the next engine starts at the latest
  (when-let [m (last (re-seq SIZE-REPORT data))]
    (reset! -size [(parse-long (nth m 1)) (parse-long (nth m 2))])))

(defn- on-tty! [e]
  (if (get e "eof")
    (do (reset! -stdin-open false)
        (when-let [c (deref -child)] (host/op! [:net :close (:in c)])))
    (let [data (b64-text (get e "data"))
          k (last-byte-index data 3)]
      (note-size! data)
      (if (and (deref -busy) (some? k))
        (do (rebuild! "interrupted")
            (write-engine! (ssub data (inc k) (.-length data))))
        (write-engine! data)))))

(defn- on-out!
  "an answer to the engine's stdout read: its bytes relayed and its marks read, or its end: nil, or the exit code"
  [m]
  (let [v (get m "v")]
    (if (or (contains? m "error") (get v "eof"))
      ;; the engine is gone (its stdout ended): its exit decides
      (let [c (deref -child)
            _ (reset! -out-rid nil)
            _ (drain-err!)
            rc (try (:exit (host/proc-wait (:id c))) (catch Exception e 1))]
        (host/op! [:net :close (:in c)])
        (host/op! [:net :close (:out c)])
        (host/op! [:net :close (:err c)])
        (reset! -child nil)
        (cond
          (= rc 0) 0
          (and (not (deref -ready)) (>= (swap! -early inc) 2))
          (do (out! (str "\n;; the engine could not start (exit " rc ")\n")) rc)
          :else (do (rebuild! (str "the engine stopped (exit " rc ")")) nil)))
      (let [[buf parts] (marks-feed (deref -marks) (b64-text (get v "data")))]
        (reset! -marks buf)
        (doseq [[k x] parts] (if (= k :data) (out! x) (on-mark! x)))
        (reset! -out-rid (read-req (:out (deref -child))))
        nil))))

(defn- on-err! [m]
  (let [v (get m "v")]
    (if (or (contains? m "error") (get v "eof"))
      (reset! -err-rid nil)
      (let [[st show] (err-feed (deref -err) (b64-text (get v "data")))]
        (reset! -err st)
        (out! show)
        (reset! -err-rid (read-req (:err (deref -child))))))
    nil))

(defn- pending?
  "is anything filed that step! serves (a terminal event, an answer it waits on)? — a wait inside a step (a kill, a
   spawn) files what arrives meanwhile"
  []
  (let [as (deref host/-answers)]
    (or (pos? (count (get (deref host/-events) :tty)))
        (some (fn [r] (and (some? r) (contains? as r))) (concat [(deref -out-rid) (deref -err-rid)] (deref -writes))))))

(defn- step!
  "everything filed so far, served: nil to go on, or the exit code"
  []
  (let [_ (reduce (fn [_ e] (on-tty! e) nil) nil (host/take-events! :tty))
        rc (when-let [rid (deref -out-rid)] (when-let [m (host/answer rid)] (on-out! m)))]
    (when-let [rid (deref -err-rid)] (when-let [m (host/answer rid)] (on-err! m)))
    (doseq [w (deref -writes)] (when (host/answer w) (swap! -writes disj w)))
    rc))

(defn- scratch-dir []
  (let [base (or (env-of "TMPDIR") "/tmp")]
    (loop [k 0]
      (let [d (str base "/vs-repl-" (System/currentTimeMillis) "-" k)]
        (if (= 0 (wasi/path-create-directory d)) d (if (< k 100) (recur (inc k)) (die (str "no scratch directory under " base))))))))

(defn run-tty [o]
  (reset! -o o)
  (let [cols (env-of "COLUMNS") rows (env-of "LINES")]
    (reset! -size [(if rows (parse-long rows) 24) (if cols (parse-long cols) 80)]))
  (let [dir (scratch-dir)]
    (reset! -journal (str dir "/journal"))
    (start! false)
    (let [rc (loop []
               (let [m (vs.core/rt-unit-begin)
                     rc (try (step!) (catch Exception e (vs.core/rt-unit-end m) (throw e)))]
                 (vs.core/rt-unit-end m)
                 (cond (some? rc) rc
                       (pending?) (recur)
                       :else (do (host/pump! nil) (recur)))))]
      (wasi/path-unlink-file (str dir "/journal"))
      (wasi/path-remove-directory dir)
      rc)))

(defn run-plain [o]
  ;; a pipe: no editor, no marks, no rebuilds — the engine reads complete forms from lines, on this process's stdio
  (:exit (host/proc-run (command o (guest-env o nil)) {})))

(defn main [argv]
  (let [o (parse-args argv)]
    (when (nil? (:engine o)) (die "no engine (--engine repl.wasm)"))
    (when (str/ends-with? (:engine o) ".vs")
      (die (str (:engine o) " is a .vs source; the native host runs a linked engine: `vs compile` it first")))
    (System/exit (if (host/serves? :tty) (run-tty o) (run-plain o)))))

;; THE REPL SNAPSHOT's point (toolchain/eval-snap.vs, its point named): every namespace loaded; main runs in every start
(defn host-snap-point [] (System/getenv "VS_EVAL_ANY_SNAP_POINT"))
(host-snap-point)
;; what the load read of the bridge, dropped: the image is dumped with no bridge (vs.c repl_snap_kick), and vs.host keeps
;; the announced families (VS_HOST_OPS) in an atom once read. MEASURED before (box, a pty, 2026-12-02): the image kept
;; the dump's "proc,net,fetch,timer,sql" — no tty — so the host ran its plain loop on a terminal: the prompt, then no
;; key read and no C-c, until killed (the snapshot started from a pipe worked)
(reset! host/-served nil)

(main *command-line-args*)
