;; subs_call_route_test.vs — `subs` in call position calls its kernel row (the vanilla speed unit, 2026-11-10; analyzer.vs
;; subs-call-name). In a user namespace the head of a 2- or 3-operand call that resolves to vs.core/char-subs names
;; vs.core/rt-text-subs2 / rt-text-subs3 — the rows core.vs's per-arity bodies prog--vs-core--char-subs--2 / --3 call —
;; unless a with-redefs of `subs` has marked the namespace. The same rows run, so every answer below is the one the
;; forwarder gave: MEASURED on the installed pair 756da5f9 before the route — this file as it stands, 51 passed, 0
;; failed, 2026-11-10 2:32 AM ET; its rows first probed 2:21-2:23 AM ET (the speed lane's scratch impl/ab/pb.vs, pd.vs,
;; pm.vs). The analyzer meets the forms in FILE ORDER: the with-redefs rows
;; mark the namespace (--vs-redef/subs) for every form after them, and the namespace's own def of subs takes the bare
;; name from there on, so those two close the file.
(ns subs-call-route-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(defn- outcome
  "[:ok value], or [:threw class message] — what thunk answered"
  [thunk]
  (try [:ok (thunk)] (catch :default e [:threw (:vs-type e) (ex-message e)])))

(defn- sioobe [m] [:threw "java.lang.StringIndexOutOfBoundsException" m])
(def npe-thrown [:threw "java.lang.NullPointerException" nil])

(deftest two-and-three-operands-slice-in-chars
  (testing "3 operands"
    (is (= "él" (subs "héllo" 1 3)))
    (is (= "b" (subs "abc" 1 2)))
    (is (= "😀" (subs "a😀b" 1 3))))   ;; UTF-16 units, as Clojure (B1)
  (testing "2 operands"
    (is (= "llo" (subs "héllo" 2)))
    (is (= "bc" (subs "abc" 1)))
    (is (= "😀b" (subs "a😀b" 1)))))

(deftest both-ends-of-a-string
  (is (= "abc" (subs "abc" 0)))
  (is (= "" (subs "abc" 3)))
  (is (= "abc" (subs "abc" 0 3)))
  (is (= "" (subs "abc" 3 3)))
  (is (= "" (subs "abc" 0 0)))
  (is (= "" (subs "héllo" 5)))
  (is (= "héllo" (subs "héllo" 0 5))))

(deftest the-exceptions-are-the-forwarders
  (testing "a nil end: the JDK's NullPointerException"
    (is (= npe-thrown (outcome (fn [] (subs "abc" 1 nil))))))
  (testing "a range outside the string: StringIndexOutOfBoundsException with the JDK's message"
    (is (= (sioobe "begin 2, end 1, length 3") (outcome (fn [] (subs "abc" 2 1)))))
    (is (thrown-with-msg? StringIndexOutOfBoundsException #"begin 2, end 1, length 3" (subs "abc" 2 1)))
    (is (= (sioobe "begin 2, end 1, length 5") (outcome (fn [] (subs "héllo" 2 1)))))
    (is (= (sioobe "begin 4, end 3, length 3") (outcome (fn [] (subs "abc" 4)))))
    (is (= (sioobe "begin -1, end 3, length 3") (outcome (fn [] (subs "abc" -1)))))
    (is (= (sioobe "begin 0, end 4, length 3") (outcome (fn [] (subs "abc" 0 4))))))
  (testing "a nil string: NullPointerException"
    (is (= npe-thrown (outcome (fn [] (subs nil 1)))))
    (is (= npe-thrown (outcome (fn [] (subs nil 1 2))))))
  (testing "a non-string: ClassCastException, with today's message"
    (is (= [:threw "java.lang.ClassCastException" "subs: not a string: 5"] (outcome (fn [] (subs 5 1)))))
    (is (= [:threw "java.lang.ClassCastException" "subs: not a string: 5"] (outcome (fn [] (subs 5 1 2)))))
    (is (= [:threw "java.lang.ClassCastException" "subs: not a string: :k"] (outcome (fn [] (subs :k 1)))))))

(deftest other-counts-keep-the-arity-error
  (is (= "clojure.lang.ArityException" (second (outcome (fn [] (subs "abc"))))))
  (is (= "clojure.lang.ArityException" (second (outcome (fn [] (subs "abc" 1 2 3)))))))

(deftest operands-evaluate-once-left-to-right
  (let [log (atom [])
        note (fn [k v] (swap! log conj k) v)]
    (is (= "b" (subs (note :s "abc") (note :b 1) (note :e 2))))
    (is (= "c" (subs (note :s2 "abc") (note :b2 2))))
    (is (= [:s :b :e :s2 :b2] @log))))

(defn- parse-line
  "vanilla_1brc's parse-line: both of its subs calls take the route"
  [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (subs line (inc i))]))

(deftest the-vanilla-shape
  (is (= ["Hamburg" "12.0"] (parse-line "Hamburg;12.0")))
  (is (= ["São Paulo" "-3.5"] (parse-line "São Paulo;-3.5"))))

(deftest a-call-a-macro-writes
  (is (= "bc" (-> "abc" (subs 1))))
  (is (= "él" (-> "héllo" (subs 1 3))))
  (is (= "b" (->> 2 (subs "abc" 1)))))

(deftest clojure-core-subs-by-its-full-name
  (is (= "bc" (clojure.core/subs "abc" 1)))
  (is (= "b" (clojure.core/subs "abc" 1 2))))

(deftest subs-as-a-value-keeps-both-arities
  (is (= ["bc"] (map subs ["abc"] [1])))
  (is (= "b" (apply subs ["abc" 1 2])))
  (is (= "bc" (apply subs "abc" [1])))
  (is (= ["b" "d"] (mapv subs ["abc" "de"] [1 0] [2 1]))))

(deftest a-local-named-subs-keeps-its-own
  (is (= [:local "abc" 1] (let [subs (fn [s b] [:local s b])] (subs "abc" 1))))
  (is (= [:local "abc" 1 2] (let [subs (fn [s b e] [:local s b e])] (subs "abc" 1 2))))
  (is (= [:param "abc" 1] ((fn [subs] (subs "abc" 1)) (fn [s b] [:param s b]))))
  (is (= [:letfn "abc" 1] (letfn [(subs [s b] [:letfn s b])] (subs "abc" 1)))))

;; THE MARK. From this form on the namespace carries --vs-redef/subs (analyzer.vs mark-redef-vars!), so no later `subs`
;; call is routed: a redef must keep reaching whatever the call reads. MEASURED on pair 756da5f9 before the route
;; (impl/ab/pb.vs R01-R05): the with-redefs answers "bc", not Clojure's :redefd — a call of a core fn is linked to it,
;; and the redef call (vs-analyze-list-tail) serves only a name the namespace defines. That divergence is older than the
;; route and outside it; these rows hold that the route changes nothing here.
(deftest a-with-redefs-of-subs-answers-as-before
  (is (= "bc" (with-redefs [subs (fn [& a] :redefd)] (subs "abc" 1))))
  (is (= "b" (with-redefs [subs (fn [& a] :redefd)] (subs "abc" 1 2))))
  (is (= "bc" (subs "abc" 1))))

;; THE NAMESPACE'S OWN subs, last: from this def on the bare name is this namespace's (text-core-name's nsc-defs-has?
;; test), never char-subs, so nothing routes it. Fixed arities, because a VARIADIC def read through its var — the path
;; the mark above sends this call down, ((var-get (var subs)) …) — throws ArityException at 2 arguments on pair 756da5f9
;; (impl/ab/pv.vs V02, W02), a defect older than the route and outside it.
(defn subs ([s b] [:own s b]) ([s b e] [:own s b e]))

(deftest a-namespace-def-named-subs-keeps-its-own
  (is (= [:own "abc" 1] (subs "abc" 1)))
  (is (= [:own "abc" 1 2] (subs "abc" 1 2)))
  (is (= "bc" (clojure.core/subs "abc" 1))))
