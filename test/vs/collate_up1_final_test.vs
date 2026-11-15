(ns collate-up1-final-test
  (:require [clojure.test :refer [deftest is testing]]))

;; The UP1 final collation: the reclamation work, then the bodies (B3 C1 C5), state (C6 D1), eval-libs (C2 C3) and
;; literals-print (D5 printer) lanes over main, which carries the compiler + WAT collation. Each deftest pins one
;; interaction the merges carried or the collation fixed (test/up1-conformance/COLLATE-FINAL-REPORT.md §2). Operands go
;; through `id` so no compile-time fold sees a constant.

(defn- id [x] x)

(defn- msg
  "the message of what f throws, or :no-throw"
  [f]
  (try (f) :no-throw (catch Throwable e (ex-message e))))

;; B2 × B3: main's B2 raised `(first 42)` with the message `rt-jstype` spells ("number") and pinned that first and seq
;; agree; the bodies work's B3 spelled it by the value's class, Clojure's. seq and cons now name the class too.
(deftest seq-first-cons-name-the-class
  (testing "the message JVM Clojure 1.12.0 gives"
    (is (= "Don't know how to create ISeq from: java.lang.Long" (msg #(first (id 42)))))
    (is (= "Don't know how to create ISeq from: java.lang.Long" (msg #(seq (id 42)))))
    (is (= "Don't know how to create ISeq from: java.lang.Double" (msg #(seq (id 1.5)))))
    (is (= "Don't know how to create ISeq from: java.lang.Boolean" (msg #(first (id true)))))
    (is (= "Don't know how to create ISeq from: java.lang.Boolean" (msg #(seq (id false)))))
    (is (= "Don't know how to create ISeq from: clojure.lang.Keyword" (msg #(seq (id :a)))))
    (is (= "Don't know how to create ISeq from: java.lang.Long" (msg #(cons 1 (id 42))))))
  (testing "first and seq agree"
    (is (= (msg #(seq (id 42))) (msg #(first (id 42)))))
    (is (= (msg #(seq (id true))) (msg #(first (id true)))))))

;; B3 × C6: both lanes wrote promise / deliver / the timed deref; C6's promise is kept (an fn object: calling it
;; delivers) with B3's edges — deliver of another fn calls it, a timed deref of a non-promise is deref's
(deftest one-promise-both-lanes-edges
  (let [p (promise)]
    (is (ifn? p))
    (is (not (coll? p)))
    (is (= false (realized? p)))
    (p :v)
    (is (= :v @p))
    (is (= true (realized? p)))
    (is (nil? (deliver p :w)))
    (is (= :v (deref p 10 :timeout))))
  (is (= :timeout (deref (promise) 10 :timeout)))
  (is (= 42 (deliver (fn [x] (* 2 x)) (id 21))))
  (testing "a timed deref of an atom, and of a future whose body threw"
    (is (= 1 (deref (atom 1) 10 :timeout)))
    (is (= :ee (try (deref (future (throw (ex-info "x" {}))) 100 :timeout)
                    (catch java.util.concurrent.ExecutionException e :ee))))))

;; B3 × C6: a future runs outside the transaction (C6) and its body's throw waits for its deref (B3)
(deftest a-future-fails-at-its-deref-outside-the-transaction
  (let [f (try (future (throw (ex-info "boom" {:a 1}))) (catch Throwable _ :made-threw))]
    (is (not= :made-threw f))
    (is (= :ee (try @f (catch java.util.concurrent.ExecutionException e :ee))))
    (is (= {:a 1} (try @f (catch java.util.concurrent.ExecutionException e (ex-data (ex-cause e)))))))
  (is (= :ran (dosync @(future :ran)))))

;; reclamation × C6 × B3: set-validator! of a var is the var's (C6), of an atom the reclamation work's marked hand-out;
;; the atom's options are Clojure's setup-reference (B3: a falsy :meta passes)
(def cv-var 1)
(deftest validators-and-atom-options
  (is (nil? (set-validator! #'cv-var number?)))
  (is (= number? (get-validator #'cv-var)))
  (let [kept (atom nil)
        a (atom [1 2 3])]
    ;; the validator keeps the first value it is handed — the atom's, at set-validator! (the work's P3) — then churn
    (set-validator! a (fn [v] (compare-and-set! kept nil v) true))
    (dotimes [i 200] (swap! a conj i))
    (is (= [1 2 3] @kept))
    (is (= 203 (count @a))))
  (is (= 1 @(atom 1 :meta false)))
  (is (= {:a 1} (meta (atom 1 :meta {:a 1}))))
  (is (= :ise (try (atom -1 :validator pos?) (catch IllegalStateException e :ise)))))

;; C5 × D5: a UUID made by the core (no java.util.UUID shim loaded) prints as #uuid, its str the canonical text
(deftest a-core-uuid-prints-as-a-uuid
  (let [u (parse-uuid (id "b6883c0a-0342-4007-9966-bc2dfa6b109e"))]
    (is (= "#uuid \"b6883c0a-0342-4007-9966-bc2dfa6b109e\"" (pr-str u)))
    (is (= "[#uuid \"b6883c0a-0342-4007-9966-bc2dfa6b109e\"]" (pr-str [u])))
    (is (= "b6883c0a-0342-4007-9966-bc2dfa6b109e" (str u)))))

;; C5 × D5: both lanes wrote remove-method; C5's is kept — it answers the multimethod
(defmulti cv-mm identity)
(defmethod cv-mm 1 [_] :one)
(defmethod cv-mm 2 [_] :two)
(deftest remove-method-answers-the-multimethod
  (is (= cv-mm (remove-method cv-mm 1)))
  (is (= [2] (vec (keys (methods cv-mm)))))
  (is (= :two (cv-mm 2))))

;; reclamation × A2: in a user namespace `inc` `+` `max` `pos?` … are the tower's rows, fn values named vs.core/num-*;
;; the swap protocol knows them by the clojure.core name they serve (a known fn's write retires the old version; a
;; known predicate validator is handed it unmarked). MEASURED before (bake 2): known? of inc false, and a statement
;; (swap! a update k inc) kept a path copy a write
(deftest a2-routed-fns-are-the-protocols-known-fns
  (is (vs.core/prog-h-state-known? inc))
  (is (vs.core/prog-h-state-known? +))
  (is (vs.core/prog-h-state-known? max))
  (is (vs.core/prog-h-state-known? assoc))
  (is (vs.core/prog-h-state-pure? pos?))
  (is (vs.core/prog-h-state-pure? even?))
  (is (vs.core/prog-h-state-pure? map?))
  (is (not (vs.core/prog-h-state-known? (fn [x] x))))
  (is (not (vs.core/prog-h-state-pure? (fn [x] true))))
  (let [a (atom (zipmap (range 300) (range 300)))
        p0 (js/kr.memory_pages)]
    ;; the write as a statement (a value-position swap! keeps every version, by design)
    (dotimes [r 20] (loop [i 0] (when (< i 300) (swap! a update i inc) (recur (inc i)))))
    (is (< (- (js/kr.memory_pages) p0) 320))
    (is (= 20 (- (get @a 7) 7)))))
