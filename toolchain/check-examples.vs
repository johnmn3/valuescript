(ns vs.tool.check-examples
  "check-examples — R6's proof that every example project's README runs as written: each ```console step of
   <vsroot>/<example>/README.md (read by vs.toolchain.readme-cmds) is run here, word for word, and its exit code
   and stdout are checked against the README. A step whose comment is `# refused <text>` is a REFUSAL RUN (type-system
   unit 4, the caps example's over-ceiling compile; written 2026-12-18, NOT BUILT, NOT TESTED): it holds when the
   command exits non-zero (not the cap's 124) and <text> is in its stdout or its stderr.

       vs-aot --host --inherit-env --dir /::/ check-examples.wasm <vsroot> <example>…     (example: docs/examples/hello)

   Each README starts at <vsroot> — the root of a fresh clone, as a reader starts — with the host's environment and
   nothing added (no VS_ENGINE: a reader's `vs` is the native front when it is built, and only the native front has
   `vs dist`; with VS_ENGINE=wasmtime forced, docs/examples/app-static's `vs dist static` answered `unknown verb 'dist'`, exit 2 —
   MEASURED 2026-12-01 02:54 AM ET on main 14ce15ef8e); `cd` and `export` steps move the directory and the environment
   for the steps after them. Every
   command runs under `timeout 180` (John's ~3 min rule): a step that runs longer FAILS, naming the cap. A README with
   no step FAILS. One line a step, then `EXAMPLE <example>: <passed>/<steps> -> PASS|FAIL`, and last
   `CHECK-EXAMPLES: <passed>/<examples> -> PASS|FAIL`; exit 0 only when every step of every example holds · 2 usage.
   Runs under a host that serves vs.host's :proc family (the native host, vs-aot --host)."
  (:require [clojure.string :as str]
            [vs.host :as host]
            [vs.toolchain.readme-cmds :as rc]
            [java.lang.System :as System]))

(def cap-seconds 180)

(defn- now-ms [] (System/currentTimeMillis))

(defn- clip [s n] (let [s (str s)] (if (> (count s) n) (str "…" (subs s (- (count s) n))) s)))

(defn- join-path [dir p]
  (cond (str/starts-with? p "/") p
        (= p ".") dir
        :else (loop [d dir p p]
                (cond (str/starts-with? p "../") (recur (subs d 0 (or (str/last-index-of d "/") 0)) (subs p 3))
                      (= p "..") (subs d 0 (or (str/last-index-of d "/") 0))
                      (str/starts-with? p "./") (recur d (subs p 2))
                      :else (str d "/" p)))))

(defn- run-step
  "one command step: true when it held"
  [st {:keys [line cmd out]} {:keys [argv env exit refused]}]
  (let [t0 (now-ms)
        r (host/proc-run (into ["timeout" (str cap-seconds)] argv)
                         {:cwd (:cwd st) :env (merge (:env st) env {"PWD" (:cwd st)})
                          :in :null :out :capture :err :capture})
        secs (quot (- (now-ms) t0) 1000)
        code (:exit r)
        timed-out (and (= 124 code) (not= 124 exit))
        said (and refused (or (str/includes? (str (:out r)) refused) (str/includes? (str (:err r)) refused)))
        ok (if refused
             (boolean (and (number? code) (not= 0 code) (not= 124 code) said))
             (and (not timed-out) (= exit code) (rc/out-matches? out (:out r))))]
    (println (str "  " (if ok "PASS" "FAIL") "  README:" line "  $ " cmd "  (" secs " s, exit " code ")"))
    (when-not ok
      (cond timed-out (println (str "        over the " cap-seconds " s cap (timeout 124)"))
            refused (println (str "        expected a refusal: a non-zero exit, and on stdout or stderr: " refused))
            (not= exit code) (println (str "        expected exit " exit))
            :else (do (println "        expected stdout:") (doseq [l out] (println (str "          " l)))))
      (println (str "        stdout: " (clip (:out r) 600)))
      (println (str "        stderr: " (clip (:err r) 600))))
    ok))

(defn- check-example
  "every step of <root>/<ex>/README.md in order: true when all held"
  [root ex]
  (let [text (try (slurp (str root "/" ex "/README.md")) (catch Exception e nil))
        steps (if (string? text) (rc/blocks text) [])]
    (println (str "EXAMPLE " ex " — " (count steps) " step(s) from " ex "/README.md"))
    (loop [ss steps st {:cwd root :env {}} n 0]
      (if (empty? ss)
        (let [pass (and (pos? (count steps)) (= n (count steps)))]
          (println (str "EXAMPLE " ex ": " n "/" (count steps) " -> " (if pass "PASS" "FAIL")))
          pass)
        (let [s (first ss)
              look (fn [k] (if (= k "PWD") (:cwd st) (or (get (:env st) k) (System/getenv k))))
              p (rc/step (:cmd s) look)]
          (cond
            (nil? p) (recur (rest ss) st (inc n))
            (contains? p :cd) (let [d (join-path (:cwd st) (or (:cd p) ""))]
                                (println (str "  PASS  README:" (:line s) "  $ " (:cmd s) "  (cwd " d ")"))
                                (recur (rest ss) (assoc st :cwd d) (inc n)))
            (contains? p :export) (let [[k v] (:export p)]
                                    (if k
                                      (do (println (str "  PASS  README:" (:line s) "  $ " (:cmd s)))
                                          (recur (rest ss) (assoc-in st [:env k] v) (inc n)))
                                      (do (println (str "  FAIL  README:" (:line s) "  $ " (:cmd s) "  (not NAME=value)"))
                                          (recur (rest ss) st n))))
            :else (recur (rest ss) st (if (run-step st s p) (inc n) n))))))))

(defn run [args]
  (if (< (count args) 2)
    (do (println "usage: check-examples <vsroot> <example>…") 2)
    (let [root (first args)
          exs (rest args)
          oks (doall (map (fn [ex] (check-example root ex)) exs))
          n (count (filter true? oks))
          pass (= n (count exs))]
      (println (str "CHECK-EXAMPLES: " n "/" (count exs) " -> " (if pass "PASS" "FAIL")))
      (if pass 0 1))))

(System/exit (run (vec *command-line-args*)))
