(ns vs.test.vs-e-new
  "new-expr <vsroot> <absolute scratch-dir> — THE HONEST -e BENCHMARK (John 3:0x AM ET 2026-12-01, pt108u: replaying a cached answer
   by the expression's text is cheating). After one warm-up `bin/vs -e`, five expressions never seen before (their numbers
   drawn from the clock, so no entry keyed by text can serve them) are run as a user types them: `(+ 1 2 N)` twice, a defn
   and a call, a string op, a float op, a throw (its RUN-TRIP form number and exit 1 as the slow path reads them). Each is timed (wall ms, through vs.host proc-run) and its output checked twice:
   against the value computed here, and against the SLOW PATH's output for the same text (VS_RUN_CACHE=0: no entry is
   read or kept). One TSV line an expression: label, wall ms, exit, load1, verdict; then min / median / max.
   Exit 0 when every output is right; 1 on any wrong or differing output. Timing is a receipt: VS_E_NEW_BUDGET_MS, when
   set, fails a median above it (the target is 50 ms; unset reports only). Run under a host that serves vs.host's
   :proc family (vs-aot --host --inherit-env --dir /::/). No bash, no python."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.host :as h]))

(defn- load1 []
  (let [r (wasi/path-read "/proc/loadavg")]
    (if (string? r) (first (str/split r #" ")) "unreadable")))

(defn- out-of [path]
  (let [r (wasi/path-read path)] (if (string? r) (str/trim r) "")))

(defn- vs-e
  "`<vsroot>/bin/vs -e <form>`, its stdout and stderr to <scratch>/<label>.log; {:ms :exit :out}"
  [vsroot scratch label form env]
  (let [log (str scratch "/" label ".log")
        t0 (System/currentTimeMillis)
        r (h/proc-run [(str vsroot "/bin/vs") "-e" form]
                      (cond-> {:out :file :out-file log :err :file :err-file (str log ".err")}
                        env (assoc :env env)))
        dt (- (System/currentTimeMillis) t0)]
    {:ms dt :exit (:exit r) :out (out-of log) :err (out-of (str log ".err"))}))

(defn run [[vsroot scratch]]
  (if (or (nil? vsroot) (nil? scratch) (not (str/starts-with? scratch "/")))   ; relative: bin/vs writes it from the cwd, the guest reads it from / (MEASURED: every output read back empty)
    (do (println "usage: new-expr <vsroot> <absolute scratch-dir>") 2)
    (let [n (mod (System/currentTimeMillis) 1000000007)
          a (+ 1000 (mod n 90001))
          b (+ 1000 (mod (quot n 7) 90001))
          c (+ 1000 (mod (quot n 13) 90001))
          cases [["add-a" (str "(+ 1 2 " a ")") (str (+ 3 a))]
                 ["add-b" (str "(+ 1 2 " b ")") (str (+ 3 b))]
                 ["defn-call" (str "(do (defn sq" c " [x] (* x x)) (sq" c " " (mod c 1000) "))") (str (* (mod c 1000) (mod c 1000)))]
                 ["str-op" (str "(str \"ab\" " a " \"-\" " b ")") (str "ab" a "-" b)]
                 ["float-op" (str "(+ 0.5 " c ")") (str c ".5")]
                 ;; a trip: its form number as the slow path reads it (stderr), exit 1 — the printer window must not move it
                 ["throw" (str "(throw \"boom" a "\")") "" 1 (str "RUN-TRIP form 0 throw boom" a)]]
          _ (vs-e vsroot scratch "warm-up" "(+ 1 2 3)" nil)
          rows (mapv (fn [[label form want want-exit want-err]]
                       (let [l (load1)
                             fast (vs-e vsroot scratch label form nil)
                             slow (vs-e vsroot scratch (str label ".slow") form {"VS_RUN_CACHE" "0"})
                             ok (and (= (or want-exit 0) (:exit fast) (:exit slow)) (= want (:out fast)) (= (:out slow) (:out fast))
                                     (or (nil? want-err) (and (= want-err (:err fast)) (= want-err (:err slow)))))]
                         (println (str/join "\t" [label (:ms fast) (:exit fast) l (if ok "ok" (str "WRONG want=" want " fast=" (:out fast) " " (:err fast) " slow=" (:out slow) " " (:err slow)))]))
                         (assoc fast :ok ok)))
                     cases)
          s (vec (sort (map :ms rows)))
          med (nth s (quot (count s) 2))
          budget (let [v (System/getenv "VS_E_NEW_BUDGET_MS")] (when (and v (not= v "")) (parse-long v)))]
      (println (str/join "\t" ["new-expr" "min/median/max" (first s) med (peek s)]))
      (cond (not (every? :ok rows)) 1
            (and budget (> med budget)) (do (println (str "new-expr: median " med " ms over the budget " budget " ms")) 1)
            :else 0))))

(System/exit (run (vec *command-line-args*)))
