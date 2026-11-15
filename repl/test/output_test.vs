(ns output-test
  "REPL output control (vs/repl/OUTPUT-CONTROL.md) through the session and the nREPL ops, no process: the
   *print-length* / *print-level* / *output-limit* settings, their session scope, an infinite seq evaluated, the
   per-evaluation output budget and its marker. Run with VS_TEST_DIR=vs/repl/test vs/bin/vs test -v output_test.
   Over a real wire and a pty: nrepl_client_test.py, pty_repl_test.py."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.repl.session :as rs]
            [vs.nrepl.server :as srv]))

(rs/install! [])
(def outbuf (atom ""))

(defn run-in
  "evaluates text in session map s -> [s' printed-or-error-of-each-form output]"
  [s text]
  (reset! outbuf "")
  (let [[s2 rs] (rs/eval-input s "t" text (fn [x] (swap! outbuf str x)))]
    [s2 (mapv (fn [r] (or (:error r) (:printed r))) rs) @outbuf]))

(def sess (atom (rs/new-session)))
(defn run1 [text] (let [[s2 ps _] (run-in @sess text)] (reset! sess s2) (last ps)))
(defn out-of [text] (let [[s2 _ o] (run-in @sess text)] (reset! sess s2) o))
(defn fresh! [] (reset! sess (rs/new-session)))

(def marker-64k "… [output truncated at 65536 bytes]")
(defn occurrences [s sub]
  (loop [s s n 0] (let [j (.indexOf s sub)] (if (>= j 0) (recur (subs s (inc j)) (inc n)) n))))

(deftest the-settings-and-their-defaults
  (fresh!)
  (is (= "nil" (run1 "*print-length*")))
  (is (= "nil" (run1 "*print-level*")))
  (is (= "65536" (run1 "*output-limit*")))
  (is (= "3" (run1 "(set! *print-length* 3)")))
  (is (= "3" (run1 "*print-length*")))
  (is (str/starts-with? (run1 "(set! *print-length* -1)") "Execution error: *print-length* must be nil or a non-negative integer"))
  (is (str/starts-with? (run1 "(set! *print-level* :x)") "Execution error: *print-level* must be nil or a non-negative integer"))
  (is (= "3" (run1 "*print-length*")) "a refused value leaves the setting as it was"))

(deftest print-length-and-level-in-the-repl
  (fresh!)
  (run1 "(set! *print-length* 3)")
  (is (= "(0 1 2 ...)" (run1 "(range 10)")))
  (is (= "[[0 1 2 ...] {:a 1, :b 2, :c 3, ...}]" (run1 "[(vec (range 5)) (sorted-map :a 1 :b 2 :c 3 :d 4)]")))
  (run1 "(set! *print-level* 1)")
  (is (= "[1 #]" (run1 "[1 [2 [3]]]")))
  (run1 "(set! *print-length* nil)")
  (run1 "(set! *print-level* nil)")
  (is (= "[1 [2 [3 [4 [5]]]]]" (run1 "[1 [2 [3 [4 [5]]]]]")) "nil is unbounded, Clojure's semantics")
  (is (= "(0 1 2 3 4 5 6 7 8 9)" (run1 "(range 10)"))))

(deftest the-settings-are-the-sessions
  (let [a (rs/new-session) b (rs/new-session)
        [a2 _ _] (run-in a "(set! *print-length* 2)")
        [_ pa _] (run-in a2 "(range 5)")
        [_ pb _] (run-in b "(range 5)")]
    (is (= ["(0 1 ...)"] pa))
    (is (= ["(0 1 2 3 4)"] pb) "one session's setting does not reach another")))

(deftest an-infinite-seq-returns-with-the-marker
  (fresh!)
  (let [p (run1 "(range)")]
    (is (str/starts-with? p "(0 1 2 3 4 5 6 7 8 9 10 "))
    (is (str/ends-with? p marker-64k))
    (is (= 1 (occurrences p "output truncated")))
    (is (<= (count p) (+ 65536 (count marker-64k)))))
  (is (= "2" (run1 "(+ 1 1)")) "the session goes on")
  (testing "*print-length* bounds it first"
    (run1 "(set! *print-length* 4)")
    (is (= "(0 1 2 3 ...)" (run1 "(range)")))
    (is (= "{:a (0 1 2 3 ...), :b (:x :x :x :x ...)}" (run1 "{:a (range) :b (repeat :x)}")))
    (run1 "(set! *print-length* nil)"))
  (testing "a smaller limit"
    (run1 "(set! *output-limit* 20)")
    (is (= (str "(0 1 2 3 4 5 6 7 8 9" "… [output truncated at 20 bytes]") (run1 "(iterate inc 0)")))))

(deftest the-output-budget
  (fresh!)
  (run1 "(set! *output-limit* 100)")
  (let [[s2 ps o] (run-in @sess "(dotimes [i 1000] (println i)) :finished")]
    (reset! sess s2)
    (is (str/starts-with? (nth ps 0) "Execution error: output limit reached: the evaluation was stopped after 100 bytes of output")
        "the evaluation is stopped at the limit (OUTPUT-CONTROL.md §5.2)")
    (is (= ":finished" (nth ps 1)) "a later form that does not print runs as before")
    (is (= 1 (occurrences o "output truncated")) "the marker once")
    (is (str/ends-with? o "… [output truncated at 100 bytes]\n"))
    (is (str/starts-with? o "0\n1\n2\n3\n"))
    (is (<= (count o) (+ 100 1 (count "… [output truncated at 100 bytes]") 1))))
  (testing "the budget is the evaluation's: the next one prints again"
    (is (= "a\n" (out-of "(println \"a\")"))))
  (testing "print functions are bounded inside the walk"
    (let [o (out-of "(prn (range))")]
      (is (= 1 (occurrences o "output truncated")))
      (is (str/starts-with? o "(0 1 2 3")))
    (let [o (out-of "(print \"x\") (println (repeat 1))")]
      (is (= 1 (occurrences o "output truncated")) "one marker for the whole evaluation")))
  (testing "a cut at a line end keeps the marker on its own line"
    (run1 "(set! *output-limit* 4)")
    (is (= (str "ab\nc" "\n… [output truncated at 4 bytes]\n") (out-of "(print \"ab\\ncdef\")")))
    (is (= (str "abc\n" "… [output truncated at 4 bytes]\n") (out-of "(print \"abc\\nd\")"))))
  (testing "nil: no limit"
    (run1 "(set! *output-limit* nil)")
    (is (= 3890 (count (out-of "(dotimes [i 1000] (println i))"))))))

(def stopped "Execution error: output limit reached: the evaluation was stopped after ")

(deftest the-limit-stops-the-evaluation
  ;; the call (2026-10-04): at *output-limit* the evaluation is aborted, not left running with its output hidden
  (fresh!)
  (run1 "(set! *output-limit* 100)")
  (testing "the loop stops at the limit — its side effects show how far it ran"
    (run1 "(def n (atom 0))")
    (let [p (run1 "(dotimes [i 1000000000] (swap! n inc) (println i))")]
      (is (= (str stopped "100 bytes of output (raise *output-limit*, or set it to nil, to print more)") p))
      (is (not (str/includes? p "{:vs.repl/output-limit")) "no data line under the message"))
    (is (= "true" (run1 "(< 30 @n 50)")) "it ran ~37 iterations (100 bytes of 0..36), not a billion")
    (is (= "100" (run1 "(:vs.repl/output-limit (ex-data *e))")) "*e is the abort"))
  (testing "a float bound stops the same way"
    (is (str/starts-with? (run1 "(dotimes [i 1e9] (println i))") stopped)))
  (testing "a program's catch cannot swallow it"
    (is (str/starts-with? (run1 "(try (dotimes [i 1000000] (println i)) (catch :default e :caught))") stopped))
    (is (str/starts-with? (run1 "(try (dotimes [i 1000000] (println i)) (catch Exception e :caught))") stopped))
    (is (str/starts-with? (run1 "(try (try (dotimes [i 1000000] (println i)) (catch :default e :in)) (catch :default e :out))")
                          stopped))
    (is (= ":ok" (run1 "(try (throw (ex-info \"x\" {})) (catch :default e :ok))")) "any other throw is caught as before"))
  (testing "finally blocks run whole; what they print after the cut is dropped"
    (run1 "(def fin (atom 0))")
    (let [[s2 ps o] (run-in @sess "(try (dotimes [i 1000000] (println i)) (finally (reset! fin 1) (println \"cleanup\") (reset! fin 2)))")]
      (reset! sess s2)
      (is (str/starts-with? (first ps) stopped))
      (is (= 1 (occurrences o "output truncated")))
      (is (not (str/includes? o "cleanup")))
      (is (= "2" (run1 "@fin")))))
  (testing "the budget is the input's: a later form of the same input that prints is stopped too, the marker once"
    (let [[s2 ps o] (run-in @sess "(dotimes [i 1000] (println i)) (println :b) (+ 1 2)")]
      (reset! sess s2)
      (is (= 3 (count ps)))
      (is (str/starts-with? (nth ps 0) stopped))
      (is (str/starts-with? (nth ps 1) stopped))
      (is (= "3" (nth ps 2)))
      (is (= 1 (occurrences o "output truncated")))))
  (testing "a lazy value whose elements print is stopped while it is printed; the session goes on"
    (is (str/starts-with? (run1 "(iterate (fn [x] (println \"realizing\" x) (inc x)) 0)") stopped))
    (is (= "3" (run1 "(+ 1 2)"))))
  (testing "a value whose printing throws is that error (before: the throw escaped the REPL, RUN-TRIP, engine gone)"
    (is (str/starts-with? (run1 "(iterate (fn [x] (throw (ex-info \"in a step\" {}))) 0)") "Execution error: in a step"))
    (is (= "3" (run1 "(+ 1 2)"))))
  (testing "doc's output is held to the limit too"
    (run1 "(set! *output-limit* 5)")
    (is (str/starts-with? (run1 "(doc map)") (str stopped "5 bytes"))))
  (testing "nil: no limit, nothing stopped"
    (run1 "(set! *output-limit* nil)")
    (is (= "nil" (run1 "(dotimes [i 1000] (println i))")))))

(deftest string-printers-honor-the-settings
  (fresh!)
  (run1 "(set! *print-length* 2)")
  (is (= "\"(0 1 ...)\"" (run1 "(pr-str (range))")))
  (is (= "\"[:a :b ...] x\"" (run1 "(print-str [:a :b :c] \"x\")")))
  (is (= "\"(0 1 ...)\\n\"" (run1 "(prn-str (range 5))")))
  (run1 "(set! *print-length* nil)")
  (is (= "\"(0 1 2)\"" (run1 "(pr-str (range 3))"))))

(deftest string-printers-are-capped-at-the-output-limit
  ;; a VS extension (Clojure's pr-str has no byte cap): the string answers stop at *output-limit* bytes, then the
  ;; marker — so `(pr-str (range))` with *print-length* nil answers instead of running forever
  (fresh!)
  (is (= "65571" (run1 "(count (pr-str (range)))")) "64 KB of text, then the marker: 35 chars (37 bytes), counted in chars")
  (is (= "true" (run1 "(= (subs (pr-str (range)) 65536) \"… [output truncated at 65536 bytes]\")")))
  (run1 "(set! *output-limit* 40)")
  (is (= "true" (run1 "(= (pr-str (range)) \"(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 1… [output truncated at 40 bytes]\")"))
      "the same marker text as the output stream's")
  (is (= "true" (run1 "(= (prn-str (repeat :ab)) \"(:ab :ab :ab :ab :ab :ab :ab :ab :ab :ab… [output truncated at 40 bytes]\\n\")")))
  (is (= "true" (run1 "(= (pr-str 7 (range)) \"7 (0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15… [output truncated at 40 bytes]\")"))
      "several values share the one budget")
  (is (= "\"[1 2]\"" (run1 "(pr-str [1 2])")) "under the limit: no marker")
  (testing "a cut never splits a UTF-8 sequence"
    (run1 "(set! *output-limit* 5)")
    (is (= "true" (run1 "(= (print-str \"λλλ\") \"λλ… [output truncated at 5 bytes]\")")) "λ is 2 bytes: 5 hold two")
    (is (= "true" (run1 "(= (print-str \"λλ\") \"λλ\")")) "4 bytes fit"))
  (testing "*print-length* still bounds first; nil: Clojure's uncapped string"
    (run1 "(set! *output-limit* 40)")
    (run1 "(set! *print-length* 3)")
    (is (= "\"(0 1 2 ...)\"" (run1 "(pr-str (range))")))
    (run1 "(set! *print-length* nil)")
    (run1 "(set! *output-limit* nil)")
    (is (= "\"(0 1 2 3 4)\"" (run1 "(pr-str (range 5))")))
    (is (= "48891" (run1 "(count (pr-str (range 10000)))")) "no cap: all of it")))

(deftest binding-is-per-evaluation
  ;; WS-E's per-evaluation binding, for the print settings and the session's own vars (OUTPUT-CONTROL.md §7)
  (fresh!)
  (testing "inside the form, binding governs what is printed"
    (is (= "\"(0 1 ...)\"" (run1 "(binding [*print-length* 2] (pr-str (range)))")))
    (is (= "(0 1 ...)\n" (out-of "(binding [*print-length* 2] (println (range)))")))
    (is (= "\"[1 #]\"" (run1 "(binding [*print-level* 1] (pr-str [1 [2]]))")))
    (is (= "2" (run1 "(binding [*print-length* 2] *print-length*)")) "reading the var reads the binding"))
  (testing "the decision (2026-10-04), Clojure's semantics: the returned value prints after the binding has ended"
    (is (= "(0 1 2 3 4)" (run1 "(binding [*print-length* 2] (range 5))")))
    (is (str/ends-with? (run1 "(binding [*print-length* 2] (range))") marker-64k)
        "Clojure itself never returns here; the session's 64 KB budget stops the print"))
  (testing "after the form the session's settings are as they were"
    (is (= "nil" (run1 "*print-length*")))
    (is (= "nil" (run1 "*print-level*")))
    (is (= "65536" (run1 "*output-limit*"))))
  (testing "nested bindings — the innermost wins; set! inside a binding sets the binding"
    (is (= "\"(0 ...) (0 1 ...)\""
           (run1 "(binding [*print-length* 2] (str (binding [*print-length* 1] (pr-str (range))) \" \" (pr-str (range))))")))
    (is (= "\"(0 1 2 ...)\"" (run1 "(binding [*print-length* 1] (set! *print-length* 3) (pr-str (range)))")))
    (is (= "nil" (run1 "*print-length*")) "the set! went to the binding, not the session"))
  (testing "*output-limit* bound for one evaluation"
    (let [[s2 ps o] (run-in @sess "(binding [*output-limit* 10] (dotimes [i 100] (println i)))")]
      (reset! sess s2)
      (is (str/starts-with? (first ps) (str stopped "10 bytes")))
      (is (= 1 (occurrences o "output truncated at 10 bytes"))))
    (is (= "65536" (run1 "*output-limit*"))))
  (testing "a throw out of the body pops the binding"
    (is (= "nil" (run1 "(try (binding [*print-length* 1] (throw (ex-info \"x\" {}))) (catch :default e nil))")))
    (is (= "\"(0 1 2)\"" (run1 "(pr-str (range 3))"))))
  (testing "refused: an invalid setting, a name that is no var"
    (is (str/starts-with? (run1 "(binding [*print-length* -1] 1)")
                          "Execution error: *print-length* must be nil or a non-negative integer"))
    (is (str/starts-with? (run1 "(binding [no-such-var 1] 1)") "Execution error: Unable to resolve var: no-such-var")))
  (testing "a var the session defines"
    (run1 "(def ^:dynamic *depth* 0)")
    (run1 "(defn depth [] *depth*)")
    (is (= "[5 0]" (run1 "[(binding [*depth* 5] (depth)) (depth)]")))
    (run1 "(defn greet [] :hello)")
    (is (= ":bound" (run1 "(binding [greet (fn [] :bound)] (greet))")) "a defn'd var: its calls see the binding")
    (is (= ":hello" (run1 "(greet)")) "and the defn after"))
  (testing "a frame a hand-written push leaves open does not outlive its input"
    (run1 "(push-thread-bindings {\"*print-length*\" 1})")
    (is (= "(0 1 2)" (run1 "(range 3)")))))

(deftest error-data-is-bounded
  (fresh!)
  (let [e (run1 "(throw (ex-info \"big\" {:s (range)}))")]
    (is (str/starts-with? e "Execution error: big\n{:s (0 1 2 3"))
    (is (str/includes? e "output truncated at 65536 bytes")))
  (is (= "\"big\"" (run1 "(ex-message *e)"))))

;; ── nREPL ───────────────────────────────────────────────────────────────────────────────────────────────────

(def sent (atom []))
(defn send! [conn m] (swap! sent conj m))
(defn req [m] (reset! sent []) (srv/handle 1 m send!) @sent)
(defn values [rs] (vec (keep (fn [r] (get r "value")) rs)))
(defn outs [rs] (apply str (keep (fn [r] (get r "out")) rs)))
(defn new-session [] (get (first (req {"op" "clone" "id" "c"})) "new-session"))

(deftest nrepl-out-is-cut-once
  (let [sid (new-session)]
    (req {"op" "eval" "id" "s" "session" sid "code" "(set! *output-limit* 50)"})
    (let [rs (req {"op" "eval" "id" "o" "session" sid "code" "(dotimes [i 100] (println i)) 7"})
          o (outs rs)]
      (is (= ["7"] (values rs)) "the printing form is stopped; the next one answers")
      (is (some (fn [r] (and (= "vs.repl/OutputLimit" (get r "ex")) (= ["eval-error"] (get r "status")))) rs))
      (is (some (fn [r] (str/starts-with? (str (get r "err")) "Execution error: output limit reached")) rs))
      (is (= 1 (occurrences o "output truncated at 50 bytes")))
      (is (= ["done"] (get (last rs) "status"))))
    (let [rs (req {"op" "eval" "id" "r" "session" sid "code" "(range)"})]
      (is (str/ends-with? (first (values rs)) "… [output truncated at 50 bytes]"))
      (is (= ["done"] (get (last rs) "status"))))))

(deftest nrepl-binding-does-not-leak
  (let [a (new-session) b (new-session)]
    (is (= ["\"(0 ...)\""] (values (req {"op" "eval" "id" "1" "session" a "code" "(binding [*print-length* 1] (pr-str (range)))"}))))
    (is (= ["(0 1 2)"] (values (req {"op" "eval" "id" "2" "session" a "code" "(range 3)"}))) "not into its session")
    (req {"op" "eval" "id" "3" "session" a "code" "(push-thread-bindings {\"*print-length*\" 1})"})
    (is (= ["(0 1 2)"] (values (req {"op" "eval" "id" "4" "session" b "code" "(range 3)"}))) "not into another session")
    (is (= ["(0 1 2)"] (values (req {"op" "eval" "id" "5" "session" a "code" "(range 3)"}))) "not past its eval")))

(deftest nrepl-settings-are-per-session-and-cloned
  (let [a (new-session) b (new-session)]
    (req {"op" "eval" "id" "1" "session" a "code" "(set! *print-length* 2)"})
    (is (= ["(0 1 ...)"] (values (req {"op" "eval" "id" "2" "session" a "code" "(range 4)"}))))
    (is (= ["(0 1 2 3)"] (values (req {"op" "eval" "id" "3" "session" b "code" "(range 4)"}))))
    (let [c (get (first (req {"op" "clone" "id" "4" "session" a})) "new-session")]
      (is (= ["(0 1 ...)"] (values (req {"op" "eval" "id" "5" "session" c "code" "(range 4)"})))
          "clone copies the parent's settings, as nREPL clones bindings"))))

(deftest an-infinite-lazy-seq-prints-under-the-bounds
  ;; a `lazy-seq` at the prompt (OUTPUT-CONTROL.md §11): the walk realizes it only as far as the bounds let the text
  ;; grow — the 64 KB budget with the marker, or *print-length* first
  (fresh!)
  (run1 "(defn oc-nats [n] (lazy-seq (cons n (oc-nats (inc n)))))")
  (let [p (run1 "(oc-nats 0)")]
    (is (str/starts-with? p "(0 1 2 3 4 5 6 7 8 9 10 "))
    (is (str/ends-with? p marker-64k))
    (is (= 1 (occurrences p "output truncated"))))
  (is (= "2" (run1 "(+ 1 1)")) "the session goes on")
  (run1 "(set! *print-length* 3)")
  (is (= "(0 1 2 ...)" (run1 "(oc-nats 0)")))
  (is (= "\"(5 6 7 ...)\"" (run1 "(pr-str (oc-nats 5))")))
  (fresh!))
