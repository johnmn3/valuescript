(ns rvs.worker
  "worker.vs — rules_vs's vs_library worker (IMPL-PLAN §3.5); the action itself is rvs.action.

   Speaks Bazel's persistent-worker JSON protocol (requires-worker-protocol=json): started once with
   --persistent_worker, it reads one WorkRequest JSON object per line on stdin
     {\"arguments\":[...], \"inputs\":[{\"path\",\"digest\"}...], \"requestId\":N}
   and answers each with one WorkResponse JSON line on stdout
     {\"exitCode\":0|1, \"output\":\"...\", \"requestId\":N}
   until stdin closes — one process, many actions, no restart per action. requestId 0 (or absent, proto3
   default) is singleplex; a nonzero id is multiplex and is echoed (answers go out in arrival order, which the
   multiplex protocol permits). Without --persistent_worker it runs ONE action from its arguments (a @flagfile
   is expanded), Bazel's non-worker fallback. Every response's output names this process's instance stamp and its
   request count, so reuse is visible from the responses as well as from the pid."
  {:vs/lang true}
  (:require [vs.cljs.json :as json]
            [rvs.action :as act]))

(def instance (str "vs-worker@" (System/nanoTime)))
(def served (atom 0))

(defn serve!
  "the persistent-worker loop: one WorkRequest line in, one WorkResponse line out (rvs.action/handle-line), until
   stdin closes; cancel requests are never sent (supports-worker-cancellation is not declared)"
  []
  (loop []
    (let [line (read-line)]
      (when line
        (when-let [r (act/handle-line (str instance " req#" (inc @served)) line)]
          (swap! served inc)
          (println (json/write-str r))
          (flush))
        (recur)))))

(let [args (vec *command-line-args*)]
  (if (some #(= % "--persistent_worker") args)
    (serve!)
    (let [{:keys [exit output]} (try (act/run-action args)
                                     (catch Exception e {:exit 1 :output (str "ERROR " (ex-message e))}))]
      (println output)
      (System/exit exit))))
