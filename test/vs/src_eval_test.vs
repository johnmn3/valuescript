;; src_eval_test.vs — `vs src! <file> --eval <expr>` and `vs src! <file> update-in <name> [path…] -- <fn>`: the two
;; vs-test-timeout: 120
;; subcommands that evaluate code, through vs.src-cmd/run with vs.src-eval's evaluator (the REPL's: vs.repl.session)
;; as the context's :eval — the program the launcher runs for them (vs/scripts/src-eval.vs), minus the process.
;;
;; Expected values: --eval's line is the retired CLI's own (dd4001732^, run as an oracle on 2026-10-06: `vs src!:
;; evaluated expression against src/test/app.vs`, exit 0). Its update-in crashed at that commit (`parseExtCIDAddr: page
;; not found`), and its writes never reached the file, so the files here are checked by reading them back. A map that
;; update-in prints back is the language's printed map (its key order is the map's), so it is checked as data.
(ns src-eval-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.src-api :as api]
            [vs.src-cmd :as cmd]
            [vs.src-eval :as sev]
            [java.io.File :as jf]))

(defn fixture [rel]
  (try (slurp (str "vs/test/src-editing/" rel))
       (catch Exception e (slurp (str "test/src-editing/" rel)))))

(def app-src (fixture "app.vs"))
(def helpers-src (fixture "helpers.vs"))

(def root "/.vs-src-test/eval")
(def proj (str root "/proj"))

(defn rm-rf! [p]
  (let [st (api/stat p)]
    (cond (nil? st) nil
          (= 3 (:type st)) (do (doseq [n (or (api/list-dir p) [])] (rm-rf! (str p "/" n))) (jf/-hrmdir p))
          :else (api/delete-file! p))))

(defn fresh! []
  (rm-rf! root)
  (api/mkdirs! (str proj "/src/test"))
  (api/write-file! (str proj "/src/test/app.vs") app-src)
  (api/write-file! (str proj "/src/test/helpers.vs") helpers-src))

(defn vs
  "[exit stdout-lines stderr-lines] of `vs <argv…>` in the scratch project, with the evaluator"
  [& argv]
  (let [out (atom []) err (atom [])
        rc (cmd/run (vec argv) {:cwd proj :cache (str root "/reg") :eval (sev/evaluator)
                                :out (fn [s] (swap! out conj s)) :err (fn [s] (swap! err conj s))})]
    [rc @out @err]))

(defn file
  "the file at rel once its buffer is saved (a write reaches the buffer, vs.src-api THE BUFFER)"
  [rel]
  (vs "src!" rel "save")
  (slurp (str proj "/" rel)))

(defn note [rel] (str "vs src!: " rel " has unsaved edits (vs src! " rel " save writes them)"))

(def config-0
  "(def config\n  {:host \"localhost\"\n   :port 8080\n   :debug true\n   :tags #{:web :api}})")

(defn swap-text [s old new]
  (let [i (str/index-of s old)] (str (subs s 0 i) new (subs s (+ i (count old))))))

;; ── 8 · vs src! <file> --eval <expr> ─────────────────────────────────────────────────────────────────────────────

(deftest eval-expr
  (fresh!)
  (testing "src! from an expression edits the buffer — saved, the file (the oracle's own command)"
    (is (= [0 [] ["vs src!: evaluated expression against src/test/app.vs" (note "src/test/app.vs")]]
           (vs "src!" "src/test/app.vs" "--eval" "(src! (quote assoc-in) [(quote test.app/config) 2 :port] 9090)")))
    (is (= (swap-text app-src config-0 "(def config {:host \"localhost\" :port 9090 :debug true :tags #{:web :api}})")
           (file "src/test/app.vs"))))
  (testing "the reads, and what the expression prints is the command's output"
    (is (= [0 ["[users]"] ["vs src!: evaluated expression against src/test/app.vs"]]
           (vs "src!" "src/test/app.vs" "--eval" "(println (src 'test.app/summarize 3))")))
    (is (= [0 ["[\"config\" \"create-user\" \"validate-user\" \"process-users\" \"summarize\" \"secret-key\" \"multi-arity\" \"with-conditions\" \"data\" \"deeply-nested\"]"]
            ["vs src!: evaluated expression against src/test/app.vs"]]
           (vs "src!" "src/test/app.vs" "--eval" "(prn (src-defs 'test.app))")))
    (is (= [0 ["(def ^:private secret-key \"sk_live_abc123\")" "x"] ["vs src!: evaluated expression against src/test/app.vs"]]
           (vs "src!" "src/test/app.vs" "--eval" "(println (src 'test.app 'secret-key))" "(print \"x\")"))))
  (testing "the verb forms, and a positional one"
    (is (= 0 (first (vs "src!" "src/test/app.vs" "--eval" "(src! 'dissoc '[test.app/config 2 :debug])"))))
    (is (= 0 (first (vs "src!" "src/test/app.vs" "--eval" "(src! 'update-in '[test.app/config 2 :port] inc)"))))
    (is (= [0 ["{:host \"localhost\" :port 9091 :tags #{:web :api}}"] []] (vs "src" "src/test/app.vs" "config" "2")))
    (is (= 0 (first (vs "src!" "src/test/app.vs" "--eval" "(src! 'test.app 'data [] \"(def data [7])\")"))))
    (is (= [0 ["(def data [7])"] []] (vs "src" "src/test/app.vs" "data"))))
  (testing "a failing expression"
    (let [[rc out err] (vs "src!" "src/test/app.vs" "--eval" "(src! 'dissoc '[test.app/nope])")]
      (is (= 2 rc))
      (is (str/starts-with? (first err) "vs src!: eval failed: "))
      (is (str/includes? (first err) "nope")))
    (testing "caught by class in the expression (the evaluator's vocabulary carries vs.core/prog-h-catch?)"
      (is (= [0 ["caught: src!: def \"nope\" not found"] ["vs src!: evaluated expression against src/test/app.vs"]]
             (vs "src!" "src/test/app.vs" "--eval"
                 "(println (try (src! 'dissoc '[test.app/nope]) (catch Exception e (str \"caught: \" (ex-message e)))))")))))
  (testing "usage"
    (is (= [1 [] ["vs src!: --eval needs an expression"]] (vs "src!" "src/test/app.vs" "--eval")))
    (api/write-file! (str proj "/plain.vs") "(def x 1)\n")
    (is (= [1 [] ["vs src!: file has no (ns ...) declaration"]] (vs "src!" "plain.vs" "--eval" "(+ 1 2)")))
    (testing "the evaluator absent (the core program): a named failure, not a crash"
      (let [err (atom [])
            rc (cmd/run ["src!" "src/test/app.vs" "--eval" "(+ 1 2)"]
                        {:cwd proj :cache (str root "/reg") :out (fn [s] nil) :err (fn [s] (swap! err conj s))})]
        (is (= 2 rc))
        (is (= ["vs src!: eval failed: --eval needs the evaluator (vs src! runs the src-eval program for it)"] @err)))))
  (rm-rf! root))

;; ── 9 · vs src! <file> update-in <name> [path…] -- <fn> ──────────────────────────────────────────────────────────

(deftest update-in-node
  (fresh!)
  (is (= [0 [] ["vs src! update-in: updated config at [2] in src/test/app.vs" (note "src/test/app.vs")]]
         (vs "src!" "src/test/app.vs" "update-in" "config" "2" "--" "(fn [m] (assoc m :timeout 5000))")))
  (let [[rc out] (vs "src" "src/test/app.vs" "config" "2")
        m (first out)]
    (is (= 0 rc))
    (testing "the map, read back as data: the old keys and the new one"
      (doseq [kv [":host \"localhost\"" ":port 8080" ":debug true" ":tags #{:web :api}" ":timeout 5000"]]
        (is (str/includes? m kv) kv))
      (is (= (+ 2 4 (count ":host \"localhost\"") (count ":port 8080") (count ":debug true") (count ":tags #{:web :api}")
                (count ":timeout 5000"))
             (count m))
          "the five entries, nothing else"))
    (testing "the rest of the file is untouched"
      (is (= (subs app-src (str/index-of app-src "\n\n;; === User"))
             (let [t (file "src/test/app.vs")] (subs t (str/index-of t "\n\n;; === User")))))
      (is (= (subs app-src 0 (str/index-of app-src "(def config"))
             (let [t (file "src/test/app.vs")] (subs t 0 (str/index-of t "(def config")))))))
  (testing "a vector, and the file-first spelling"
    (is (= 0 (first (vs "src!" "src/test/app.vs" "create-user" "3" "update-in" "--" "(fn [v] (conj v 'role))"))))
    (is (= [0 ["[name email role]"] []] (vs "src" "src/test/app.vs" "create-user" "3"))))
  (testing "errors"
    (testing "no `-- <fn>`: the argument parse refuses it first, as src_cmd.js's did (its update-in branch's own
              \"need '-- <fn-expr>'\" was unreachable from the command line)"
      (let [[rc out err] (vs "src!" "src/test/app.vs" "update-in" "config" "2")]
        (is (= [1 ["vs src!: src! needs `-- <source>` or `--remove`"]] [rc err]))
        (is (str/starts-with? (first out) "vs src / vs src!"))))
    (let [[rc out err] (vs "src!" "src/test/app.vs" "update-in" "config" "2" "--" "(fn [m] (no-such-fn m))")]
      (is (= 2 rc))
      (is (str/starts-with? (first err) "vs src! update-in: ")))
    (is (= 2 (first (vs "src!" "src/test/app.vs" "update-in" "nope" "--" "identity")))))
  (rm-rf! root))

;; ── the buffer evaluated: vs src! <file> eval, save under VS_SRC_EVAL_ON_SAVE, the REPL's src-eval / src-save! ────

(def calc-src "(ns test.calc)\n\n(defn sq [x] (* x x))\n\n(def nine (sq 3))\n")

(defn vs-eos
  "vs with VS_SRC_EVAL_ON_SAVE's context (a save evaluates the saved file)"
  [& argv]
  (let [out (atom []) err (atom [])
        rc (cmd/run (vec argv) {:cwd proj :cache (str root "/reg") :eval (sev/evaluator) :eval-on-save true
                                :out (fn [s] (swap! out conj s)) :err (fn [s] (swap! err conj s))})]
    [rc @out @err]))

(deftest buffer-eval
  (fresh!)
  (api/write-file! (str proj "/src/test/calc.vs") calc-src)
  (testing "eval: the buffer loaded, then the def or a node of it — its value"
    (is (= [0 ["#'test.calc/nine"] []] (vs "src!" "src/test/calc.vs" "eval" "nine")))
    (is (= [0 ["9"] []] (vs "src!" "src/test/calc.vs" "eval" "nine" "2")))
    (is (= [0 ["#'test.calc/nine"] []] (vs "src!" "eval" "src/test/calc.vs")) "no name: the buffer's last value"))
  (testing "the UNSAVED buffer is what evaluates"
    (vs "src!" "src/test/calc.vs" "sq" "--" "(defn sq [x] (* x x x))")
    (is (= calc-src (slurp (str proj "/src/test/calc.vs"))) "the file is untouched")
    (is (= [0 ["27"] []] (vs "src!" "src/test/calc.vs" "eval" "nine" "2"))))
  (testing "an error is the command's, exit 2"
    (vs "src!" "src/test/calc.vs" "nine" "--" "(def nine (sq :x))")
    (let [[rc out err] (vs "src!" "src/test/calc.vs" "eval" "nine")]
      (is (= 2 rc))
      (is (str/starts-with? (first err) "vs src! eval: ")))
    (testing "another def's failure is a note: the form at point needs only the forms it uses"
      (let [[rc out err] (vs "src!" "src/test/calc.vs" "eval" "sq")]
        (is (= [0 ["#'test.calc/sq"]] [rc out]))
        (is (str/starts-with? (first err) "vs src! eval: 1 other form of the buffer did not evaluate (the first: ")))))
  (testing "VS_SRC_EVAL_ON_SAVE: a save evaluates the saved file"
    (vs "src!" "src/test/calc.vs" "nine" "--" "(def nine (sq 2))")
    (is (= [0 ["#'test.calc/nine"] ["vs src! save: wrote src/test/calc.vs (v3)" "vs src! save: evaluated src/test/calc.vs"]]
           (vs-eos "src!" "src/test/calc.vs" "save"))
        "the saved file evaluated: its last value printed")
    (is (= "(ns test.calc)\n\n(defn sq [x]\n  (* x x x))\n\n(def nine (sq 2))\n" (slurp (str proj "/src/test/calc.vs")))))
  (testing "the REPL's src-eval (the def after its ns form, in the instance), src-dirty, src-save!"
    (vs "src!" "src/test/calc.vs" "nine" "--" "(def nine (sq 4))")
    (is (= [0 ["#'test.calc/nine 64 [test.calc]"] ["vs src!: evaluated expression against src/test/calc.vs"]]
           (vs "src!" "src/test/calc.vs" "--eval"
               "(println (src-eval 'test.calc) (src-eval 'test.calc/nine 2) (src-dirty))")))
    (is (= 0 (first (vs "src!" "src/test/calc.vs" "--eval" "(src-save! 'test.calc)"))))
    (is (= "(ns test.calc)\n\n(defn sq [x]\n  (* x x x))\n\n(def nine (sq 4))\n" (slurp (str proj "/src/test/calc.vs"))))
    (is (= [0 [] []] (vs "src" "status"))))
  (rm-rf! root))
