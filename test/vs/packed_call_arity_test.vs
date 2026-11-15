(ns packed-call-arity-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; Register #59. A call of four to eight args through a fn value is packed by the runtime
;; ($calln / $vfn_acc in program_runtime.vs) into ONE vector and entered through invoke.d1.
;; The d1 row entry could not tell that pack from a genuine one-argument call: a defn with a
;; one-param arity ran THAT arity on every packed call (`(let [g m4] (g 1 2 3 4))` answered
;; [[1 2 3 4]] for m4 = ([a b c d] …) ([a] …)), and a defn with no one-param arity had a
;; genuine one-arg call nil-padded into its 4-8-param def. The fix: the pack's makers stamp
;; its typekey 'pak ', and $lk_rowfill's k = 1 entries (named and closure rows) test the
;; stamp — a stamped a0 dispatches on its count over the fn's own 4-8 arities (no match is
;; the arity error at the pack's count), an unstamped a0 takes the plain one-arg path.
;; MEASURED on the shipped builder of fb4555cb (2026-10-23): this file runs 5 passed /
;; 6 failed — the failures are exactly the packed-dispatch cases below. GREEN is owed from
;; the first builder cut over the fixed kernel sources (the collective by-form build; the
;; bucket D report names the proof vehicle). Shapes that already work and must not move
;; (static calls, the rest-arm value path, closure rows) are pinned by the bucket's repro
;; programs (.work/repro59*.vs on the the evidence): on this builder the test
;; runner walls on several of those shapes in deftest context (a ClassCastException whose
;; message is the call count, thrown before any assertion runs) — a pre-existing
;; runner/session boundary the fix does not touch.

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(defn- arity-msg
  "the arity error's prefix thunk throws, else the value as it came"
  [thunk]
  (let [e (caught thunk)
        m (if (string? e) e (ex-message e))
        i (when (string? m) (str/index-of m " passed to"))]
    (cond i (subs m 0 (+ i 10)) (some? m) m :else e)))

(defn- wrong [n] (str "Wrong number of args (" n ") passed to"))

(defn- m4 ([a b c d] [a b c d]) ([a] [:one a]))
(defn- m18 ([a] [:one a])
  ([a b c d e] [:five a b c d e])
  ([a b c d e f g h] [:eight a b c d e f g h]))
(defn- one-only [a] [:one a])
(defn- five-only [a b c d e] [:five a b c d e])
(defn- fr [a & r] [:fr a r])
(defn- takes-vec [v] [:vec v])

(deftest packed-dispatch
  (testing "a packed call runs the arity its count names, through a value and through apply"
    (is (= [1 2 3 4] (let [g m4] (g 1 2 3 4))))
    (is (= [1 2 3 4] (apply m4 [1 2 3 4])))
    (is (= [:five 1 2 3 4 5] (let [g m18] (g 1 2 3 4 5))))
    (is (= [:eight 1 2 3 4 5 6 7 8] (let [g m18] (g 1 2 3 4 5 6 7 8))))
    (is (= [:one 7] (let [g m4] (g 7))))
    (is (= [:five 1 2 3 4 5] (let [g five-only] (g 1 2 3 4 5)))))
  (testing "a packed call at a count the fn does not have is the arity error, at that count"
    (is (= (wrong 4) (arity-msg (fn [] (let [g one-only] (g 1 2 3 4))))))
    (is (= (wrong 2) (arity-msg (fn [] (let [g m4] (g 1 2))))))
    (is (= (wrong 9) (arity-msg (fn [] (let [g m4] (g 1 2 3 4 5 6 7 8 9)))))))
  (testing "a genuine one-arg call never enters a 4-8-param def"
    (is (= (wrong 1) (arity-msg (fn [] (let [g five-only] (g 1))))))
    (is (= [:vec [1 2 3]] (let [g takes-vec] (g [1 2 3]))))))

