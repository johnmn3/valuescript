(ns core-fn-arity-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; F18b (sim-fixes-3), FIXES-sf3-f18.md §F18b. A CORE fn called at an arity it does not have, through a value (`(call0
;; inc)`, `((comp inc inc) 1 2)`, `apply`, a core HOF) or by name (`(subs "abc")`, `(inc 1 2)`), throws Clojure's arity
;; error as a PROGRAM exception, as a program fn's has since F18 (arity_error_test.vs). Before the fix (committed builder,
;; 2026-10-04) every value call below trapped — the chain tail's `unreachable` in invoke/d<k>, rc 134 — and every by-name
;; call tripped naming the fn, `RUN-TRIP form <k> <name>`, rc 1. THE LINK now reads each core name's declared arity set,
;; its `arity` row (core.vs `;;@arity`, Clojure's own arities; vs/docs/abi.md): a count outside the set is the arity
;; error. A count the set holds that VS does not implement is an
;; unimplemented call: it stays a trip, never this error, so `thrown?` never passes on it (rt-try0's rule);
;; `a-declared-arity-nothing-serves-stays-a-trip` held that through `vs.core/rt-try-any` / `rt-trip?` on
;; `(into)`, its last pin, until D71 served `(into)` / `(into to)` and the pin was restated below. Only arities
;; Clojure ALSO lacks are asserted as errors. Thunks are `(fn [] …)`, never `#(…)`, so the file does not lean on F17's
;; reader fix.

(defn- call0 [f] (f))
(defn- call1 [f] (f 1))
(defn- call2 [f] (f 1 2))

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(defn- trip?
  "did thunk end in a trip — a call the runtime does not implement, which no catch takes (vs/docs/abi.md)?"
  [thunk]
  (vs.core/rt-trip? (vs.core/rt-try-any thunk)))

(defn- arity-msg
  "what thunk throws, cut after `… passed to` — the prefix the runtime's arity error and Clojure's ArityException
   share — else its message, else the value as it came (:returned when nothing was thrown)"
  [thunk]
  (let [e (caught thunk)
        m (if (string? e) e (ex-message e))
        i (when (string? m) (str/index-of m " passed to"))]
    (cond i (subs m 0 (+ i 10)) (some? m) m :else e)))

(defn- wrong [n] (str "Wrong number of args (" n ") passed to"))

(deftest core-fn-values
  (testing "a core fn passed as a value, called at an arity it lacks"
    (is (= (wrong 0) (arity-msg (fn [] (call0 inc)))))
    (is (= (wrong 2) (arity-msg (fn [] (call2 inc)))))
    (is (= (wrong 2) (arity-msg (fn [] (call2 dec)))))
    (is (= (wrong 0) (arity-msg (fn [] (call0 identity)))))
    (is (= (wrong 0) (arity-msg (fn [] (call0 first)))))
    (is (= (wrong 2) (arity-msg (fn [] (call2 first)))))
    (is (= (wrong 0) (arity-msg (fn [] (call0 count)))))
    (is (= (wrong 1) (arity-msg (fn [] (call1 subs)))))
    (is (= (wrong 1) (arity-msg (fn [] (call1 get)))))
    (is (= (wrong 0) (arity-msg (fn [] (call0 get)))))
    (is (= (wrong 0) (arity-msg (fn [] (call0 map)))))
    (is (= (wrong 0) (arity-msg (fn [] (call0 str/upper-case)))))
    (is (= (wrong 2) (arity-msg (fn [] (call2 str/blank?)))))
    (is (= (wrong 1) (arity-msg (fn [] (call1 nth)))))
    (is (= (wrong 1) (arity-msg (fn [] (call1 get-in))))))
  (testing "apply, comp and the core HOFs calling a core fn with the wrong count"
    (is (= (wrong 0) (arity-msg (fn [] (apply inc [])))))
    (is (= (wrong 2) (arity-msg (fn [] (apply inc [1 2])))))
    (is (= (wrong 2) (arity-msg (fn [] ((comp inc inc) 1 2)))))
    (is (= (wrong 2) (arity-msg (fn [] (mapv inc [1] [2])))))
    (is (= (wrong 2) (arity-msg (fn [] (reduce inc [1 2])))))))

(deftest core-fn-by-name
  (testing "a core fn called by name with a count it lacks"
    (is (= (wrong 0) (arity-msg (fn [] (inc)))))
    (is (= (wrong 2) (arity-msg (fn [] (inc 1 2)))))
    (is (= (wrong 2) (arity-msg (fn [] (dec 1 2)))))
    (is (= (wrong 0) (arity-msg (fn [] (identity)))))
    (is (= (wrong 2) (arity-msg (fn [] (first [1] [2])))))
    (is (= (wrong 0) (arity-msg (fn [] (count)))))
    (is (= (wrong 1) (arity-msg (fn [] (subs "abc")))))
    (is (= (wrong 1) (arity-msg (fn [] (get {:a 1})))))
    (is (= (wrong 0) (arity-msg (fn [] (get)))))
    (is (= (wrong 1) (arity-msg (fn [] (nth [1 2])))))
    (is (= (wrong 1) (arity-msg (fn [] (get-in {:a 1})))))
    (is (= (wrong 0) (arity-msg (fn [] (str/upper-case)))))
    (is (= (wrong 3) (arity-msg (fn [] (str/includes? "abc" "b" 1)))))))

(deftest already-a-program-throw
  (testing "a core fn value past three args (program-runtime.wat $calln)"
    (is (= (wrong 4) (arity-msg (fn [] (apply inc [1 2 3 4])))))))

(deftest the-error-is-a-program-exception
  (is (thrown? Exception (call0 inc)))
  (is (thrown? Exception ((comp inc inc) 1 2)))
  (is (thrown? Exception (subs "abc")))
  (is (nil? (ex-data (caught (fn [] (call0 inc))))))
  (is (= :after (do (caught (fn [] (inc 1 2))) :after))))

(defn- class-and-message [e] [(:vs-type e) (ex-message e)])

;; UP1 A3 (the exception model): the arity error is a Throwable, Clojure's ArityException, carrying the message
(deftest the-message
  (is (= ["clojure.lang.ArityException" "Wrong number of args (0) passed to a fn"]
         (class-and-message (caught (fn [] (call0 inc))))))
  (is (= ["clojure.lang.ArityException" "Wrong number of args (1) passed to a fn"]
         (class-and-message (caught (fn [] (subs "abc")))))))

(deftest a-declared-arity-nothing-serves-stays-a-trip
  (testing "a Clojure arity VS does not implement, by name: a trip, never the arity error"
    ;; `(max 5)` stood here until the F24 follow-up served it (`max`'s spread row; direct_core_variadic_test.vs).
    ;; `(into)` stood here as the block's last trip pin until D71 served it (core.vs prog--into--0 /
    ;; prog--into--1: Clojure 1.7+ answers [] and to); with no unserved declared arity left to pin, the
    ;; trip assertion is retired with it — a future unserved arity restates it the same way.
    )
  (testing "an arity served since it stood above"
    ;; `(str/index-of s v from)` stood in the trips until CLJSJ served it (core.vs clojure.string/index-of/3, the CLJS
    ;; libraries' arity: docs/cljs-compat/design.md section 10)
    (is (= 3 (str/index-of "abcb" "b" 2)))
    (is (nil? (str/index-of "abcb" "z" 1)))
    ;; `(into)` stood in the trips until D71 served it (core.vs prog--into--0 / prog--into--1)
    (is (= [] (into)))
    (is (= [1] (into [1])))
    (is (= {:a 1} (into {:a 1})))
    ;; `(conj)` stood in the trips until UP1 B3 served it (core.vs prog--conj--0: Clojure's [])
    (is (= [] (conj)))
    ;; `(interpose sep)` stood in the trips until UP1 B3 served it (core.vs prog--interpose--1: Clojure's transducer)
    (is (= [1 "," 2] (into [] (interpose ",") [1 2])))
    ;; `(distinct)` stood in the trips until the auto-parallel round served it (core.vs prog--distinct--0: Clojure's
    ;; transducer; the L06 plan APF-5, C13 "`(dedupe)`, `(distinct)` and
    ;; `(keep-indexed f)` answer transducers"; C12 names this retarget: "core_fn_arity_test.vs:97 ... the one line
    ;; removed; :96's `(into)` keeps `a-declared-arity-nothing-serves-stays-a-trip` honest")
    (is (= [1 2 3] (into [] (distinct) [1 2 1 3]))))
  (testing "the arity error is a program exception, no trip"
    (is (not (trip? (fn [] (inc)))))
    (is (not (trip? (fn [] (subs "abc")))))
    (is (not (trip? (fn [] (call0 inc)))))))

(deftest right-arities-still-work
  (is (= 2 (call1 inc)))
  (is (= [2 3] (mapv inc [1 2])))
  (is (= 3 ((comp inc inc) 1)))
  (is (= 2 (apply inc [1])))
  (is (= "bc" (subs "abc" 1)))
  (is (= "b" (subs "abc" 1 2)))
  (is (= 1 (first [1 2])))
  (is (= 1 (get {:a 1} :a)))
  (is (= :none (get {:a 1} :b :none)))
  (is (= "" (call0 str)))
  (is (= 0 (call0 +)))
  (is (= [3] (mapv + [1] [2])))
  (is (= ["A" "B"] (mapv str/upper-case ["a" "b"])))
  (is (= true (str/includes? "abc" "b")))
  (is (= :returned (caught (fn [] (call1 inc))))))
