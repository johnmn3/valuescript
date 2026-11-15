(ns timers-core
  "L15 C24 program, run unchanged under every host's driver (test-hosts/<host>/timers_core_test.py): the core's task loop
   (core.vs THE TASK LOOP) over js/setTimeout and friends, its wait the host's — vs.host installs the `timer` op as the
   loop's sleep when the host announces it (VS_HOST_OPS), else WASI poll_oneoff. One line per case, `<case>:<answer>`;
   `report` lines carry the `Uncaught (timer)` report a throwing callback prints. As a Worker (GET /timers) the same cases
   answer in the response body, one per line; in the browser's DOM page (serve.py --file) they are written to the one
   preopened file its argument names. After `done`, a timer the program never drains itself prints `exit-hook:drained` —
   the exit hook's line (not under a Worker, whose program serves and never exits)."
  (:require [vs.host :as host]
            [vs.http.server :as server]))

(defn- cases []
  (let [out (atom [])
        say (fn [k v] (swap! out conj (str k ":" (pr-str v))))]
    (let [log (atom [])]
      (js/setTimeout (fn [] (swap! log conj :b)) 20)
      (js/setTimeout (fn [] (swap! log conj :a)) 10)
      (run-loop!)
      (say "due-order" @log))
    (let [log (atom [])]
      (js/setTimeout (fn [] (swap! log conj :x)) 10)
      (js/setTimeout (fn [] (swap! log conj :y)) 10)
      (run-loop!)
      (say "same-delay" @log))
    (let [log (atom [])
          id (js/setTimeout (fn [] (swap! log conj :never)) 10)]
      (js/setTimeout (fn [] (swap! log conj :later)) 20)
      (js/clearTimeout id)
      (run-loop!)
      (say "cleared" @log))
    (let [got (atom nil)]
      (js/setTimeout (fn [a b] (reset! got [a b])) 5 :p :q)
      (run-loop!)
      (say "args" @got))
    (let [log (atom [])]
      (js/setTimeout (fn [] (swap! log conj :outer) (js/setTimeout (fn [] (swap! log conj :inner)) 5)) 5)
      (run-loop!)
      (say "nested" @log))
    (let [log (atom [])]
      (js/setTimeout (fn [] (js/queueMicrotask (fn [] (swap! log conj :micro))) (swap! log conj :timer)) 0)
      (js/setTimeout (fn [] (swap! log conj :next)) 0)
      (run-loop!)
      (say "micro-from-timer" @log))
    (let [n (atom 0) id (atom nil)]
      (reset! id (js/setInterval (fn [] (swap! n inc) (when (= 3 @n) (js/clearInterval @id))) 10))
      (run-loop!)
      (say "interval" @n))
    (let [t0 (System/currentTimeMillis) at (atom nil)]
      (js/setTimeout (fn [] (reset! at (System/currentTimeMillis))) 50)
      (run-loop!)
      (say "waited" (>= (- @at t0) 50)))
    (let [log (atom [])]
      (js/setTimeout (fn [] (throw (ex-info "boom" {}))) 5)
      (js/setTimeout (fn [] (swap! log conj :after)) 15)
      (run-loop!)
      (say "after-throw" @log))
    (say "host" (or (host/host-name) "none"))
    ;; which wait the loop used: the host's `timer` op (vs.host published it as the var-table key the loop reads, since
    ;; the host announced the op), else WASI poll_oneoff
    (say "wait-by" (if (nil? (vs.core/rt-var-find " vs-task-sleep")) "poll_oneoff" "timer-op"))
    ;; the proof the waits went through the op: the HOST's count of the `timer wait`s it answered (vs.host/timer-waits);
    ;; a loop that waited by poll_oneoff leaves it at 0. With no host there is no count
    (say "timer-waits" (if (host/serves? :timer) (host/timer-waits) :none))
    @out))

(defn- answer [] (clojure.string/join "\n" (cases)))

(let [out (first *command-line-args*)]
  (cond
    (clojure.string/starts-with? (str (host/host-name)) "cloudflare")
      (server/serve (fn [req] {:status 200 :headers {"content-type" "text/plain"} :body (answer)}))
    ;; the browser page's file edge (vs/term/hosts/browser/serve.py --file): the one preopened file, named by the argument
    out (let [txt (str (answer) "\ndone\n")]
          (spit out txt)
          (js/setTimeout (fn [] (spit out (str txt "exit-hook:drained\n"))) 5))
    ;; THE EXIT HOOK (L15 C24's other half): a timer set after the last line, with no run-loop! after it — the program's
    ;; exit drains it (boot.vs $lk_atexit -> vs.core/prog--vs--at-exit--0); a builder without the hook ends at `done`
    :else (do (println (answer)) (println "done")
              (js/setTimeout (fn [] (println "exit-hook:drained")) 5))))
