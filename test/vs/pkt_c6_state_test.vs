(ns pkt-c6-state-test
  "UP1 C6 — refs, agents, the STM and the IO vars (core.vs STREAMS, THE STM, AGENTS, PROMISES; analyzer.vs
   core-dyn-kind 9-12; macros.vs dosync / sync / io! / with-in-str). One thread: a transaction never retries, an
   agent's action runs when it is sent, a future's thunk when the future is made. Every expectation is Clojure 1.12's."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest with-out-str-captures-out
  (is (= "1 2\n" (with-out-str (println 1 2))))
  (is (= "a b" (with-out-str (print "a" "b"))))
  (is (= "\"a\"\n" (with-out-str (prn "a"))))
  (is (= ":k" (with-out-str (pr :k))))
  (is (= "" (with-out-str)))
  (is (= "x\ny\n" (with-out-str (println "x") (println "y"))))
  (testing "a capture inside a capture keeps its own text"
    (let [inner (atom nil)
          outer (with-out-str (reset! inner (with-out-str (println "in"))) (println "out"))]
      (is (= ["in\n" "out\n"] [@inner outer]))))
  (testing "a throw pops the binding"
    (is (= :caught (try (with-out-str (print "x") (throw (ex-info "boom" {}))) (catch :default e :caught))))
    (is (= "after" (with-out-str (print "after")))))
  (testing "*out* is the dynamic var with-out-str binds"
    (is (= "true" (with-out-str (print (boolean *out*)))))
    (is (= [true true] [(boolean *out*) (boolean *err*)])))
  (testing "print renders a collection's strings and chars bare, as *print-readably* nil does; pr keeps them readable"
    (is (= "[s a 2M]" (with-out-str (print ["s" \a 2M]))))
    (is (= "{:a s}" (with-out-str (print {:a "s"}))))
    (is (= "a" (with-out-str (print \a))))
    (is (= "[1 [2 x]]" (with-out-str (print [1 [2 "x"]]))))
    (is (= "[\"s\" \\a]" (with-out-str (pr ["s" \a])))))
  (testing "newline writes \\n and answers nil; flush answers nil"
    (let [r (atom :unset)]
      (is (= "\n" (with-out-str (reset! r (newline)))))
      (is (nil? @r)))
    (is (nil? (flush)))))

(deftest time-prints-the-elapsed-time
  (let [r (atom nil)
        s (with-out-str (reset! r (time (+ 40 2))))]
    (is (= 42 @r) "time answers the expression's value")
    (is (= "\"Elapsed time: " (subs s 0 15)) "prn of the line: quoted")
    (is (= " msecs\"\n" (subs s (- (count s) 8))))
    (is (number? (read-string (subs s 15 (- (count s) 8)))) "the figure reads as a number")))

(deftest with-in-str-reads-lines-and-forms
  (is (= "one" (with-in-str "one\ntwo" (read-line))))
  (is (= ["one" "two" nil] (with-in-str "one\ntwo" [(read-line) (read-line) (read-line)])))
  (is (= ["a" "" "b" nil] (with-in-str "a\n\nb\n" [(read-line) (read-line) (read-line) (read-line)])))
  (is (= "x" (with-in-str "x\r\ny" (read-line))) "a \\r\\n line end is dropped whole")
  (is (= 42 (with-in-str "42" (read))))
  (is (= ['(+ 1 2) [3 4]] (with-in-str "(+ 1 2) [3 4]" [(read) (read)])))
  (is (nil? (with-in-str "nil" (read))))
  (is (= [1 " rest"] (with-in-str "1 rest\nnext" [(read) (read-line)])) "read leaves the rest of the line")
  (is (= :eof (with-in-str "  " (read *in* false :eof))))
  (is (= :threw (try (with-in-str "" (read)) (catch :default e :threw))))
  (testing "read+string answers the form and its text, trimmed"
    (is (= [[1 2] "[1 2]"] (with-in-str "  [1 2] tail" (read+string))))
    (is (= [1 2] (with-in-str "1 2" [(first (read+string)) (first (read+string))])))
    (is (= :done (first (with-in-str "" (read+string *in* false :done))))))
  (testing "line-seq of *in*"
    (is (= ["a" "b" "c"] (with-in-str "a\nb\nc" (vec (line-seq *in*)))))
    (is (nil? (with-in-str "" (line-seq *in*))))
    (is (= 3 (with-in-str "a\nb\nc\n" (count (line-seq *in*))))))
  (testing "*in* is bound, and is no map"
    (is (= false (with-in-str "" (map? *in*))))
    (is (= false (map? *in*)))))

(deftest refs-change-in-transactions
  (let [r (ref 0)]
    (is (= 1 (dosync (ref-set r 1))))
    (is (= 1 @r))
    (is (= 3 (dosync (alter r + 2))))
    (is (= 4 (dosync (commute r inc))))
    (is (= 4 (dosync (ensure r))))
    (is (= [5 5] (dosync (alter r inc) [@r (deref r)])) "a transaction reads its own writes")
    (is (= 6 (dosync (dosync (alter r inc)) @r)) "a nested dosync joins the one in force")
    (is (= 6 @r)))
  (testing "outside a transaction the writes refuse"
    (let [r (ref 0)]
      (is (= :ise (try (ref-set r 1) (catch IllegalStateException e :ise))))
      (is (= :ise (try (alter r inc) (catch IllegalStateException e :ise))))
      (is (= :ise (try (commute r inc) (catch IllegalStateException e :ise))))
      (is (= :ise (try (ensure r) (catch IllegalStateException e :ise))))
      (is (= "No transaction running" (try (ref-set r 1) (catch IllegalStateException e (ex-message e)))))
      (is (= 0 @r))))
  (testing "a throw rolls the transaction back"
    (let [r (ref 1)]
      (is (= :caught (try (dosync (ref-set r 2) (throw (ex-info "x" {}))) (catch :default e :caught))))
      (is (= 1 @r))))
  (testing "sync takes flags it does not read"
    (let [r (ref 0)]
      (sync nil (ref-set r 1) (ref-set r 3))
      (is (= 3 @r))))
  (testing "a validator gates the ref's value"
    (let [r (ref 1 :validator pos?)]
      (is (= :ise (try (dosync (ref-set r -1)) (catch IllegalStateException e :ise))))
      (is (= 1 @r)))
    (is (= :ise (try (ref -1 :validator pos?) (catch IllegalStateException e :ise)))))
  (testing "watches are called once after the commit, with the value before the transaction"
    (let [r (ref 0)
          log (atom [])]
      (add-watch r :w (fn [k rf o n] (swap! log conj [k o n])))
      (dosync (alter r inc) (alter r inc))
      (is (= [[:w 0 2]] @log))
      (try (dosync (alter r inc) (throw (ex-info "x" {}))) (catch :default e nil))
      (is (= [[:w 0 2]] @log) "a rolled-back transaction calls no watch")))
  (testing "history: one thread keeps none"
    (let [r (ref 0)]
      (is (= 0 (ref-history-count r)))
      (is (= [0 10] [(ref-min-history r) (ref-max-history r)]))
      (is (= r (ref-min-history r 2)))
      (is (= 2 (ref-min-history r)))))
  (testing "ref? and atom?, the corpus's predicates"
    (is (= [true false] [(ref? (ref 1)) (ref? (atom 1))]))
    (is (= [true false false] [(atom? (atom 1)) (atom? (ref 1)) (atom? 1)])))
  (testing "*loaded-libs* is a ref holding clojure.core"
    (is (contains? @*loaded-libs* 'clojure.core))))

(deftest io!-refuses-in-a-transaction
  (is (= 1 (io! 1)))
  (is (nil? (io! "only a message")))
  (is (= "boom" (try (dosync (io! "boom" 1)) (catch IllegalStateException e (ex-message e)))))
  (is (= "I/O in transaction" (try (dosync (io! 1)) (catch IllegalStateException e (ex-message e)))))
  (let [ran (atom false)]
    (try (dosync (io! (reset! ran true))) (catch IllegalStateException e nil))
    (is (= false @ran) "the body does not run"))
  (testing "a future's thunk runs outside the transaction"
    (let [r (ref 0)]
      (is (= :ran (dosync @(future (io! :ran)))))
      (is (= :ise (dosync @(future (try (ref-set r 1) (catch IllegalStateException e :ise)))))))))

(deftest agents-run-their-actions
  (let [a (agent 0)]
    (is (= 0 @a))
    (is (= a (send a inc)))
    (is (= 1 @a))
    (send-off a + 10)
    (is (= 11 @a))
    (is (nil? (await a)))
    (is (= true (await-for 100 a)))
    (is (nil? (agent-error a))))
  (testing "*agent* is the agent inside its action"
    (let [a (agent nil)
          seen (atom nil)]
      (send a (fn [_] (reset! seen *agent*) :x))
      (is (= a @seen))
      (is (= :x @a))
      (is (nil? *agent*))))
  (testing "a failed action keeps its error; restart-agent clears it"
    (let [a (agent 1)]
      (send a (fn [_] (throw (ex-info "bad" {}))))
      (is (= "bad" (ex-message (agent-error a))))
      (is (= 1 @a))
      (is (= :refused (try (send a inc) (catch :default e :refused))))
      (is (= 5 (restart-agent a 5)))
      (is (nil? (agent-error a)))
      (is (= 5 @a))))
  (testing "a handler makes the mode :continue"
    (let [errs (atom [])
          a (agent 0 :error-handler (fn [ag e] (swap! errs conj (ex-message e))))]
      (is (= :continue (error-mode a)))
      (send a (fn [_] (throw (ex-info "e1" {}))))
      (is (= ["e1"] @errs))
      (is (nil? (agent-error a)))
      (send a inc)
      (is (= 1 @a))))
  (testing "a validator's rejection is the agent's error"
    (let [a (agent 1 :validator pos?)]
      (send a (fn [_] -1))
      (is (some? (agent-error a)))
      (is (= 1 @a))))
  (testing "watches see each action's change"
    (let [a (agent 0)
          log (atom [])]
      (add-watch a :w (fn [k r o n] (swap! log conj [o n])))
      (send a inc)
      (send a inc)
      (is (= [[0 1] [1 2]] @log))))
  (testing "a transaction's sends run after its commit, and not at all when it rolls back"
    (let [a (agent 0)
          r (ref 0)
          during (atom nil)]
      (dosync (send a inc) (ref-set r 1) (reset! during @a))
      (is (= [0 1] [@during @a]))
      (try (dosync (send a inc) (throw (ex-info "x" {}))) (catch :default e nil))
      (is (= 1 @a)))))

(deftest promises-are-delivered-once
  (let [p (promise)]
    (is (= false (realized? p)))
    (is (= p (deliver p 1)))
    (is (= true (realized? p)))
    (is (= 1 @p))
    (is (nil? (deliver p 2)))
    (is (= 1 @p))
    (is (= 1 (deref p 10 :timeout))))
  (is (= :timeout (deref (promise) 10 :timeout)))
  (testing "calling a promise delivers it"
    (let [p (promise)]
      (p :v)
      (is (= :v @p)))))

(deftest swap-vals-and-reset-vals-answer-old-and-new
  (let [a (atom 1)]
    (is (= [1 2] (swap-vals! a inc)))
    (is (= [2 12] (swap-vals! a + 10)))
    (is (= [12 0] (reset-vals! a 0)))
    (is (= 0 @a))))
