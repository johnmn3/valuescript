(ns arity-error-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; F18 (sim-fixes-3). A call of a fn with an arity it does not have throws Clojure's arity error as a PROGRAM exception:
;; `(catch :default e …)` catches it, its message starts "Wrong number of args (<n>) passed to" and it carries no
;; ex-data — as a multi-arity fn value, or a variadic fn below its fixed params, already did (program-runtime.wat
;; $arity_throw). THE LINK (boot.wat) gave a program closure's missing arity the shared row entry `ROW/miss-<k>`, whose
;; body is `unreachable` (rc 134 — no `try` catches a trap); a program defn passed as a value, at an arity it lacks,
;; its named row's by-name re-dispatch, which ends in the dispatcher's `unreachable` tail; and a by-name call at a
;; missing arity the `DIRECT/throw-<n>` adapter, which throws the callee's NAME — a trip (`RUN-TRIP form <k> user/f`,
;; rc 1), which `try` re-throws by design. MEASURED on the committed builder (2026-10-04, 1:45–2:20 AM ET): every
;; wrong-arity call below trapped or tripped except the multi-arity and variadic shapes in `already-a-program-throw`.
;; Thunks are `(fn [] …)`, never `#(…)`, so the file does not lean on F17's reader fix.

(defn- call0 [f] (f))
(defn- call1 [f] (f 1))
(defn- call2 [f] (f 1 2))
(defn- call3 [f] (f 1 2 3))

(defn- one [x] x)
(defn- m01 ([] 0) ([x] x))
(defn- v2 [a b & r] [a b r])
(defn- f4 [a b c d] a)
(def ^:private g1 (fn [x] x))
(def ^:private held (let [k 1] (fn [x] (+ x k))))

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(defn- arity-msg
  "what thunk throws, cut after `… passed to` — the prefix the runtime's arity error and Clojure's ArityException
   share — else its message, else the value as it came (:returned when nothing was thrown)"
  [thunk]
  (let [e (caught thunk)
        m (if (string? e) e (ex-message e))
        i (when (string? m) (str/index-of m " passed to"))]
    (cond i (subs m 0 (+ i 10)) (some? m) m :else e)))

(defn- wrong [n] (str "Wrong number of args (" n ") passed to"))

(deftest closure-values
  (testing "a fn literal called directly with too few and too many args"
    (is (= (wrong 0) (arity-msg (fn [] ((fn [x] x))))))
    (is (= (wrong 2) (arity-msg (fn [] ((fn [x] x) 1 2)))))
    (is (= (wrong 1) (arity-msg (fn [] ((fn [] 1) 1)))))
    (is (= (wrong 3) (arity-msg (fn [] ((fn [a b] a) 1 2 3)))))
    (is (= (wrong 0) (arity-msg (fn [] (let [k 1] ((fn [x] (+ x k)))))))))
  (testing "through a param, apply, a collection, a var"
    (is (= (wrong 0) (arity-msg (fn [] (call0 (fn [x] x))))))
    (is (= (wrong 1) (arity-msg (fn [] (call1 (fn [] 1))))))
    (is (= (wrong 2) (arity-msg (fn [] (call2 (fn [x] x))))))
    (is (= (wrong 3) (arity-msg (fn [] (call3 (fn [x] x))))))
    (is (= (wrong 0) (arity-msg (fn [] (apply (fn [x] x) [])))))
    (is (= (wrong 0) (arity-msg (fn [] (apply (fn [x] x) nil)))))
    (is (= (wrong 2) (arity-msg (fn [] (apply (fn [x] x) [1 2])))))
    (is (= (wrong 0) (arity-msg (fn [] ((first [(fn [x] x)]))))))
    (is (= (wrong 2) (arity-msg (fn [] ((:f {:f (fn [x] x)}) 1 2)))))
    (is (= (wrong 0) (arity-msg (fn [] (held))))))
  (testing "a core HOF calling a fn value with the wrong count"
    (is (= (wrong 1) (arity-msg (fn [] (mapv (fn [] 1) [1 2])))))
    (is (= (wrong 2) (arity-msg (fn [] (reduce (fn [x] x) [1 2 3])))))))

(deftest defn-values
  (testing "a defn passed as a value, called at an arity it lacks"
    (is (= (wrong 0) (arity-msg (fn [] (call0 one)))))
    (is (= (wrong 2) (arity-msg (fn [] (call2 one)))))
    (is (= (wrong 3) (arity-msg (fn [] (call3 one)))))
    (is (= (wrong 2) (arity-msg (fn [] (call2 m01)))))
    (is (= (wrong 2) (arity-msg (fn [] (reduce one [1 2])))))))

(deftest defn-by-name
  (testing "a defn called by name with a count it lacks"
    (is (= (wrong 0) (arity-msg (fn [] (one)))))
    (is (= (wrong 2) (arity-msg (fn [] (one 1 2)))))
    (is (= (wrong 4) (arity-msg (fn [] (one 1 2 3 4)))))
    (is (= (wrong 2) (arity-msg (fn [] (m01 1 2)))))
    (is (= (wrong 1) (arity-msg (fn [] (v2 1)))))
    (is (= (wrong 0) (arity-msg (fn [] (v2)))))
    (is (= (wrong 1) (arity-msg (fn [] (f4 1)))))
    (is (= (wrong 5) (arity-msg (fn [] (f4 1 2 3 4 5))))))
  (testing "a def'd fn, a letfn fn, a named fn calling itself"
    (is (= (wrong 0) (arity-msg (fn [] (g1)))))
    (is (= (wrong 0) (arity-msg (fn [] (letfn [(f [x] x)] (f))))))
    (is (= (wrong 0) (arity-msg (fn [] ((fn self [x] (if x (self) 0)) 1)))))))

(deftest already-a-program-throw
  (is (= (wrong 2) (arity-msg (fn [] ((fn ([] 0) ([x] x)) 1 2)))))
  (is (= (wrong 1) (arity-msg (fn [] ((fn [a b & r] a) 1)))))
  (is (= (wrong 1) (arity-msg (fn [] (call1 v2))))))

(deftest the-error-is-a-program-exception
  (is (thrown? Exception ((fn [x] x))))
  (is (thrown? Exception (call2 one)))
  (is (thrown? Exception (one 1 2)))
  (is (nil? (ex-data (caught (fn [] ((fn [x] x)))))))
  (is (nil? (ex-data (caught (fn [] (one 1 2))))))
  (is (= :after (do (caught (fn [] (call0 (fn [x] x)))) :after))))

(deftest right-arities-still-work
  (is (= 1 ((fn [x] x) 1)))
  (is (= 1 (call1 one)))
  (is (= 1 (one 1)))
  (is (= [0 1] [(m01) (m01 1)]))
  (is (= [1 2 [3]] (let [[a b r] (v2 1 2 3)] [a b (vec r)])))
  (is (= 1 (f4 1 2 3 4)))
  (is (= 1 (g1 1)))
  (is (= 2 (held 1)))
  (is (= :returned (caught (fn [] (call0 (fn [] 1)))))))
