(ns vs-repl
  "The VS REPL — the human front end over the stay-alive engine (vs/repl/REPL-DECISIONS.md).

     vs/repl/vs-repl                         # a terminal: the line editor, history, completion, C-c, C-d
     printf '(def x 1)\\n(inc x)\\n' | vs/repl/vs-repl     # a pipe: plain lines, no prompt, no escapes

   One process holds the session: each input goes through the compiler's reader and analyzer and the REPL's
   evaluator (vs.repl.session); defs, atoms and loaded namespaces persist between inputs. Raw mode (the host keeps
   the vs.term contract, VS_TERM=raw) runs vs.term.lineedit with history (VS_REPL_HISTORY, kept across restarts),
   multi-line input and completion from the session's vocabulary. A plain stdin reads complete forms from lines.

   Host protocol (VS_REPL_HOST=1, the vs-repl host — vs/repl/engine.py): marks on stdout, ESC _ vsrepl:<what> ESC \\,
   which the host strips: `ready:<n>` once the engine is up (n journaled inputs replayed), then `busy` / `idle`
   around every evaluation (C-c while busy kills this process and the host rebuilds the session). The journal of
   completed inputs is written to VS_REPL_JOURNAL after each one; a rebuild starts with VS_REPL_REPLAY naming it,
   replayed with its output suppressed. The host relays stdout to the terminal (VS_TERM=raw-relay)."
  (:require [clojure.string :as str]
            [vs.term.io :as io]
            [vs.term.lineedit :as le]
            [vs.repl.eval :as ev]
            [vs.repl.session :as rs]))

(def esc (vs.core/byte 27))
;; read at run time, never at load: the REPL's snapshot (vs.c, THE REPL SNAPSHOT) is taken after load, under the
;; environment it was built in
(defn- host? [] (= "1" (io/getenv "VS_REPL_HOST")))
(defn- mark! [what] (when (host?) (io/write! (bytes esc "_vsrepl:" what esc "\\"))))

;; ── the session ─────────────────────────────────────────────────────────────────────────────────────────────

(def session (atom (rs/new-session)))
(defn- journal-path [] (io/getenv "VS_REPL_JOURNAL"))

(defn- save-journal! []
  (let [p (journal-path)]
    (when (and p (not= "" p))
      (spit p (rs/journal-encode @rs/journal)))))

(defn run-input
  "evaluates one input; output goes to `out` as it happens -> the results"
  [text out]
  (mark! "busy")
  (let [[s2 results] (rs/eval-input @session "main" text out)]
    (reset! session s2)
    (save-journal!)
    (mark! "idle")
    results))

(defn- replay! []
  (let [p (io/getenv "VS_REPL_REPLAY")]
    (when (and p (not= "" p))
      (let [t (vs.core/rt-try-any (fn [] (slurp p)))]
        (when (string? t)
          (let [entries (rs/journal-decode t)]
            (doseq [e entries]
              (let [[s2 _] (rs/eval-input (assoc @session :ns (:ns e)) "main" (:text e) (fn [_] nil) nil
                                          (= "file" (:kind e)))]
                (reset! session s2)))
            (save-journal!)
            (count entries)))))))

;; ── completion and history ──────────────────────────────────────────────────────────────────────────────────

(defn complete
  "names starting with prefix (vs.repl.session/completions)"
  [prefix]
  (mapv (fn [c] (nth c 0)) (rs/completions (ev/current-ns) prefix)))

(defn- history-path [] (io/getenv "VS_REPL_HISTORY"))

(defn- load-history []
  (if (and (history-path) (not= "" (history-path)))
    (let [t (vs.core/rt-try-any (fn [] (slurp (history-path))))]
      (if (string? t) (rs/journal-decode t) []))
    []))

(defn- save-history! [h]
  (when (and (history-path) (not= "" (history-path)))
    (spit (history-path) (rs/journal-encode (map (fn [line] {:session "" :ns "" :text line}) h)))))

;; ── printing ────────────────────────────────────────────────────────────────────────────────────────────────

(defn- show [results out]
  (doseq [r results]
    (out (str (if (:error r) (:error r) (:printed r)) "\n"))))

;; ── the loops ───────────────────────────────────────────────────────────────────────────────────────────────

(defn- prompt [] (str (ev/current-ns) "=> "))

(defn raw-loop []
  (let [[rows cols] (io/size)
        host {:read (fn [] (io/read-chunk)) :write io/write!}
        hist (vec (map :text (load-history)))]
    (loop [ed (le/make-editor {:prompt (str esc "[1;32m" (prompt) esc "[0m") :prompt2 "  .. "
                               :complete complete :rows rows :cols cols :history hist})]
      (let [[ed kind line] (le/read-line! ed host)]
        (cond
          (= kind :eof) (do (save-history! (:history ed)) (io/write! "\n"))
          (= kind :interrupt) (recur ed)
          (and (= kind :line) (contains? #{":quit" ":exit" ":q"} (str/trim line)))
          (save-history! (:history ed))
          :else
          (do (save-history! (:history ed))
              (when-not (str/blank? line) (show (run-input line io/write!) io/write!))
              (recur (assoc ed :prompt (str esc "[1;32m" (prompt) esc "[0m")))))))))

(defn plain-loop [prompt?]
  (loop [acc nil]
    (when prompt? (io/write! (if (nil? acc) (prompt) "  .. ")))
    (let [line (io/next-line)]
      (if (nil? line)
        (when (and (some? acc) (not (str/blank? acc))) (show (run-input acc io/write!) io/write!))
        (let [input (if (nil? acc) line (str acc "\n" line))]
          (cond
            (contains? #{":quit" ":exit" ":q"} (str/trim input)) nil
            (le/balanced? input) (do (when-not (str/blank? input) (show (run-input input io/write!) io/write!))
                                     (recur nil))
            :else (recur input)))))))

(rs/install! [])

;; THE REPL SNAPSHOT's point (toolchain/eval-snap.vs, its point named): every namespace loaded; what follows — the
;; working directory's project, the user file, the journal, the loop — runs in every start, the snapshot's or not
(defn repl-snap-point [] (System/getenv "VS_EVAL_ANY_SNAP_POINT"))
(repl-snap-point)
;; THE IMAGE HOLDS NO WORKING DIRECTORY (John 2026-12-08: "When the upgrade is shown to be complete, _all_ fucking `vs
;; ...` calls should be going at full speed"): the project — rs/project-classpath, VS_REPL_ROOT else PWD, read as
;; deps.edn — is installed here, from this start's own environment, so the fast start an upgrade prepares serves every
;; directory (aot/vs.c repl_snap_dir v2). Nothing before the point requires a namespace off the classpath.
(reset! rs/classpath (rs/project-classpath))

;; ── user.clj: the first user.clj (then user.vs) on the classpath loads into the session before the first
;; input is answered, as stock clj loads user.clj when a REPL starts. Its own printing prints; an error in
;; it is reported and the session still starts ──────────────────────────────────────────────────────────

(defn- load-user-file! []
  (let [roots (rs/project-classpath)]
    (loop [names ["user.clj" "user.vs"]]
      (when (seq names)
        (let [text (some (fn [r] (let [t (vs.core/rt-try-any (fn [] (slurp (str r "/" (first names)))))]
                                   (when (string? t) t)))
                         roots)]
          (if (string? text)
            (let [[s2 results] (rs/eval-input @session "main" text io/write! nil true)]
              (reset! session s2)
              (doseq [r results] (when (:error r) (io/write! (str (:error r) "\n")))))
            (recur (rest names))))))))

(load-user-file!)
(mark! (str "ready:" (or (replay!) 0)))
(case (io/mode)
  :raw (raw-loop)
  :tty (plain-loop true)
  (plain-loop false))
