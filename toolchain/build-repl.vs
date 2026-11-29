(ns vs.tool.build-repl
  "build-repl — the VS REPL with engine B's build in it (Bazel build-out W2-C; John's ruling 2026-11-29: ALL build
   functionality remains drivable from the REPL). The same session layer as vs/repl/repl.vs (vs.repl.session: the
   compiler's reader and analyzer, the REPL's evaluator; defs, atoms and namespaces persist between inputs), with
   vs.toolchain.repl-build compiled in and its functions installed as REPL vars before the first input —
   host names (vs.repl.eval/host-names, user/<name>, known in every namespace) for open! build! plan action-log
   cache-status:

     vs compile toolchain/build-repl.vs -o build-repl.wasm
     printf '(open! \"/abs/mini\" {:cas \"/abs/cas\"})\\n(build!)\\n(action-log)\\n' | \\
       wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/ \\
         --env VS_REPL_PATH=<vs/src> build-repl.wasm

   A pipe reads complete forms from lines and prints one result per input (vs/repl/repl.vs's plain loop); a terminal
   gets the prompt. :quit, :exit, :q or the end of input end it. Nothing of the REPL's own (vs/repl, src/vs/repl) changes."
  (:require [clojure.string :as str]
            [vs.term.io :as io]
            [vs.term.lineedit :as le]
            [vs.repl.eval :as ev]
            [vs.repl.session :as rs]
            [vs.toolchain.repl-build :as rb]))

;; the build vocabulary, installed as the REPL installs a host's names (vs.repl.eval/host-names: every namespace's
;; context knows them, each resolves to the user namespace's var) BEFORE the session's contexts are made
(doseq [[nm f] rb/repl-fns]
  (swap! ev/globals assoc (str "user/" nm) f)
  (swap! ev/host-names conj nm))

;; session-run!'s evaluator: a FRESH REPL session a run (a run is one session, as a session-start exec is), each request
;; evaluated by vs.repl.session/eval-input; its rows one a result, "R <printed>" or "E <error>". The calling input's
;; context (vs.repl.eval/ctx, which eval-input resets) is restored when the run ends.
(defn- session-exec []
  (let [bs (atom (rs/new-session))]
    (fn [op payload]
      (let [saved @ev/ctx
            [s2 results] (rs/eval-input @bs "build-session" payload (fn [_] nil))]
        (reset! bs s2)
        (reset! ev/ctx saved)
        (mapv (fn [r] (if (:error r) (str "E " (:error r)) (str "R " (:printed r)))) results)))))

(swap! ev/globals assoc "user/session-run!"
       (fn [script opts] (rb/session-run! script (assoc opts :exec (or (:exec opts) (session-exec))))))

(def session (atom (rs/new-session)))

(defn run-input [text]
  (let [[s2 results] (rs/eval-input @session "main" text io/write!)]
    (reset! session s2)
    results))

(defn- show [results]
  (doseq [r results] (io/write! (str (if (:error r) (:error r) (:printed r)) "\n"))))

(defn- prompt [] (str (ev/current-ns) "=> "))

(defn plain-loop [prompt?]
  (loop [acc nil]
    (when prompt? (io/write! (if (nil? acc) (prompt) "  .. ")))
    (let [line (io/next-line)]
      (if (nil? line)
        (when (and (some? acc) (not (str/blank? acc))) (show (run-input acc)))
        (let [input (if (nil? acc) line (str acc "\n" line))]
          (cond
            (contains? #{":quit" ":exit" ":q"} (str/trim input)) nil
            (le/balanced? input) (do (when-not (str/blank? input) (show (run-input input))) (recur nil))
            :else (recur input)))))))

(rs/install! (rs/project-classpath))
(plain-loop (= :tty (io/mode)))
