(ns nrepl-ops-test
  "vs.nrepl.server's op handlers with a fake transport: `send` records [conn reply] pairs; no process, no socket.
   Run with VS_TEST_DIR=vs/repl/test vs/bin/vs test -v. The wire end to end (a real TCP client, the host's interrupt
   and rebuild) is vs/repl/test/nrepl_client_test.py."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.nrepl.server :as srv]
            [vs.repl.session :as rs]))

(rs/install! [])
(def sent (atom []))
(defn send! [conn m] (swap! sent conj [conn m]))

(defn req
  "handles one request on connection conn -> the replies it caused (maps)"
  ([m] (req 1 m))
  ([conn m]
   (reset! sent [])
   (srv/handle conn m send!)
   (mapv (fn [p] (nth p 1)) @sent)))

(defn statuses [rs] (vec (mapcat (fn [r] (get r "status")) rs)))
(defn values [rs] (vec (keep (fn [r] (get r "value")) rs)))
(defn new-session [] (get (first (req {"op" "clone" "id" "c"})) "new-session"))

(deftest clone-makes-a-session-and-ls-lists-it
  (let [r (req {"op" "clone" "id" "1"})
        sid (get (first r) "new-session")]
    (is (= ["done"] (statuses r)))
    (is (string? sid))
    (is (= "1" (get (first r) "id")))
    (is (some (fn [s] (= s sid)) (get (first (req {"op" "ls-sessions" "id" "2"})) "sessions")))))

(deftest describe-names-every-op
  (let [r (first (req {"op" "describe" "id" "d"}))]
    (is (= (set srv/op-names) (set (keys (get r "ops")))))
    (is (= 1 (get-in r ["versions" "nrepl" "major"])))
    (is (= "user" (get-in r ["aux" "current-ns"])))
    (is (= ["done"] (get r "status")))))

(deftest eval-replies-one-value-per-form-then-done
  (let [sid (new-session)
        r (req {"op" "eval" "id" "e1" "session" sid "code" "(def a 20) (+ a 22)"})]
    (is (= ["#'user/a" "42"] (values r)))
    (is (= ["done"] (statuses r)))
    (is (every? (fn [x] (= "e1" (get x "id"))) r))
    (is (every? (fn [x] (= sid (get x "session"))) r))
    (is (= "user" (get (first r) "ns")))))

(deftest eval-keeps-session-state
  (let [sid (new-session)]
    (req {"op" "eval" "id" "s1" "session" sid "code" "(def counter (atom 0))"})
    (req {"op" "eval" "id" "s2" "session" sid "code" "(swap! counter inc)"})
    (is (= ["2"] (values (req {"op" "eval" "id" "s3" "session" sid "code" "(swap! counter inc)"}))))
    (is (= ["[2 1]"] (values (req {"op" "eval" "id" "s4" "session" sid "code" "[*1 (dec *1)]"}))))))

(deftest output-streams-before-the-value
  (let [sid (new-session)
        r (req {"op" "eval" "id" "o" "session" sid "code" "(do (println \"a\") (print \"b\") 7)"})]
    (is (= [{"out" "a\n"} {"out" "b"} {"value" "7"}]
           (mapv (fn [x] (select-keys x ["out" "value"])) (filter (fn [x] (or (get x "out") (get x "value"))) r))))))

(deftest an-error-replies-err-ex-and-eval-error-then-continues
  (let [sid (new-session)
        r (req {"op" "eval" "id" "x" "session" sid "code" "(throw (ex-info \"boom\" {})) (+ 1 1)"})]
    (is (str/starts-with? (get (first r) "err") "Execution error: boom"))
    (is (= "vs.repl/ExecutionError" (get (nth r 1) "ex")))
    (is (= ["eval-error" "done"] (statuses r)))
    (is (= ["2"] (values r)) "the next form still runs")))

(deftest a-read-error-is-an-eval-error
  (let [sid (new-session)
        r (req {"op" "eval" "id" "r" "session" sid "code" "(+ 1"})]
    (is (= "Syntax error reading source: EOF while reading, expected )\n" (get (first r) "err")))
    (is (= "vs.repl/ReadError" (get (nth r 1) "ex")))))

(deftest sessions-are-binding-sets-over-one-runtime
  (let [s1 (new-session) s2 (new-session)]
    (req {"op" "eval" "id" "b1" "session" s1 "code" "(def shared 5) (+ 100 1)"})
    (req {"op" "eval" "id" "b2" "session" s2 "code" "(+ 200 2)"})
    (is (= ["101"] (values (req {"op" "eval" "id" "b3" "session" s1 "code" "*1"}))) "*1 is the session's")
    (is (= ["202"] (values (req {"op" "eval" "id" "b4" "session" s2 "code" "*1"}))))
    (is (= ["5"] (values (req {"op" "eval" "id" "b5" "session" s2 "code" "shared"}))) "vars are the runtime's")))

(deftest eval-in-the-requested-ns
  (let [sid (new-session)]
    (req {"op" "eval" "id" "n1" "session" sid "code" "(ns my.app)"})
    (let [r (req {"op" "eval" "id" "n2" "session" sid "code" "(def v 1)" "ns" "my.app"})]
      (is (= ["#'my.app/v"] (values r)))
      (is (= "my.app" (get (first r) "ns"))))))

(deftest load-file-evaluates-the-file-text
  (let [sid (new-session)
        r (req {"op" "load-file" "id" "l" "session" sid "file" "(ns lf.demo) (defn twice \"Doubles.\" [x] (* 2 x)) (twice 4)"
                "file-path" "/tmp/lf/demo.vs" "file-name" "demo.vs"})]
    (is (= ["nil" "#'lf.demo/twice" "8"] (values r)))
    (is (= ["done"] (statuses r)))))

(deftest complete-answers-candidates
  (let [sid (new-session)]
    (req {"op" "eval" "id" "c1" "session" sid "code" "(def my-thing 1)"})
    (let [r (first (req {"op" "complete" "id" "c2" "session" sid "prefix" "my-th"}))]
      (is (= [{"candidate" "my-thing" "type" "var"}] (get r "completions"))))
    (let [cs (map (fn [c] (get c "candidate")) (get (first (req {"op" "completions" "id" "c3" "session" sid "prefix" "redu"})) "completions"))]
      (is (some (fn [c] (= c "reduce")) cs)))))

(deftest info-and-lookup
  (let [sid (new-session)]
    (req {"op" "eval" "id" "i1" "session" sid "code" "(defn sq \"Square.\" [n] (* n n))"})
    (let [r (first (req {"op" "info" "id" "i2" "session" sid "sym" "sq" "ns" "user"}))]
      (is (= "Square." (get r "doc")))
      (is (= "[n]" (get r "arglists-str")))
      (is (= "user" (get r "ns")))
      (is (= "sq" (get r "name"))))
    (let [r (first (req {"op" "lookup" "id" "i3" "session" sid "sym" "map"}))]
      (is (= "clojure.core" (get-in r ["info" "ns"])))
      (is (str/starts-with? (get-in r ["info" "arglists-str"]) "[f]\n[f coll]")))
    (is (= ["no-info" "done"] (statuses (req {"op" "info" "id" "i4" "session" sid "sym" "not-a-thing"}))))))

(deftest interrupt-with-nothing-running-is-session-idle
  (let [sid (new-session)]
    (is (= ["session-idle" "done"] (statuses (req {"op" "interrupt" "id" "q" "session" sid "interrupt-id" "zz"}))))))

(deftest interrupt-after-a-rebuild-answers-the-abandoned-eval
  ;; the host killed the engine during eval "slow" on connection 3 and rebuilt it; the engine is told, then the
  ;; interrupt request (connection 4) arrives
  (let [sid (new-session)]
    (reset! sent [])
    (srv/abandoned! 3 "slow" sid "interrupt" send!)
    (is (= [] @sent) "an interrupt waits for its request")
    (let [_ (reset! sent [])
          _ (srv/handle 4 {"op" "interrupt" "id" "int" "session" sid "interrupt-id" "slow"} send!)
          by-conn (group-by first @sent)]
      (is (= [["interrupted"] ["done"]] (mapv (fn [p] (get (nth p 1) "status")) (get by-conn 3))))
      (is (= ["slow" "slow"] (mapv (fn [p] (get (nth p 1) "id")) (get by-conn 3))))
      (is (= [["done"]] (mapv (fn [p] (get (nth p 1) "status")) (get by-conn 4)))))))

(deftest a-crash-answers-the-abandoned-eval-with-the-trap
  (let [sid (new-session)]
    (reset! sent [])
    (srv/abandoned! 5 "deep" sid "wasm trap: call stack exhausted" send!)
    (let [rs (mapv (fn [p] (nth p 1)) @sent)]
      (is (every? (fn [p] (= 5 (nth p 0))) @sent))
      (is (str/includes? (get (first rs) "err") "wasm trap: call stack exhausted"))
      (is (= ["eval-error" "done"] (statuses rs))))))

(deftest close-ends-a-session
  (let [sid (new-session)]
    (is (= ["session-closed" "done"] (statuses (req {"op" "close" "id" "z" "session" sid}))))
    (is (= ["error" "unknown-session" "done"] (statuses (req {"op" "eval" "id" "z2" "session" sid "code" "1"}))))))

(deftest unknown-op
  (is (= ["error" "unknown-op" "done"] (statuses (req {"op" "frobnicate" "id" "u"})))))

(deftest stdin-is-accepted
  (is (= ["done"] (statuses (req {"op" "stdin" "id" "si" "stdin" "x\n"})))))

(deftest the-journal-rebuilds-sessions-and-state
  ;; what a rebuilt engine does: replay the journal into a fresh state
  (let [sid (new-session)]
    (req {"op" "eval" "id" "j1" "session" sid "code" "(def jv 9) (+ jv 1)"})
    (let [entries @rs/journal]
      (reset! srv/sessions {"" (rs/new-session)})
      (reset! rs/journal [])
      (srv/replay! entries)
      (is (contains? @srv/sessions sid))
      (is (= ["10"] (values (req {"op" "eval" "id" "j2" "session" sid "code" "*1"})))))))
