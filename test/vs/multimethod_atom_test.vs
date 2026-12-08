(ns multimethod-atom-test
  "G1 Y3 (Act 1 D1-2 item 4, with items 7 and 8) — THE MULTIMETHOD IS AN EPHEMERAL ATOM: its methods, prefers, :default and
   :hierarchy reference live in ONE atom in the runtime atom domain, and defmethod / remove-method / remove-all-methods /
   prefer-method are swaps of it (no side row, no plain store, no silent catch); the global hierarchy is its own atom, and
   derive / underive (the 2-arity forms) are swaps of it. Dispatch reads deref the atoms, or answer
   from this thread's entry while the atom's word is the one the entry was filled under (THE METHOD CACHE,
   mm_cache_test.vs): a swap moves the word, so nothing is invalidated by hand.
   (a)-(e) pin today's behaviour (the regression baseline); (f) runs the writes from futures — on `vs test` the futures share
   one thread, so it cannot race here; its racing leg is the replay-safe mesh program
   vs/wasm-threads/tests/progs/g1_y3_multi_contention.vs (`vs run --workers 2 <it>`). vs-test-timeout: 300"
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

;; ── (a) defmethod / methods / get-method / remove-method ────────────────────────────────────────────────────────────
(defmulti y3-area :shape)
(defmethod y3-area :sq [{:keys [s]}] (* s s))
(defmethod y3-area :rect [{:keys [w h]}] (* w h))

(deftest a-defmethod-methods-get-method-remove-method
  (testing "defmethod adds a method; methods reads the table; get-method answers the method"
    (is (= 9 (y3-area {:shape :sq :s 3})))
    (is (= 6 (y3-area {:shape :rect :w 2 :h 3})))
    (is (= #{:sq :rect} (set (keys (methods y3-area)))))
    (is (= 16 ((get-method y3-area :sq) {:s 4})))
    (is (nil? (get-method y3-area :circle))))
  (testing "a later defmethod of the same dispatch value replaces the method"
    (defmethod y3-area :sq [{:keys [s]}] (+ s s))
    (is (= 6 (y3-area {:shape :sq :s 3}))))
  (testing "remove-method drops one method and answers the multimethod"
    (is (identical? y3-area (remove-method y3-area :rect)))
    (is (= #{:sq} (set (keys (methods y3-area)))))
    (is (thrown? IllegalArgumentException (y3-area {:shape :rect :w 2 :h 3})))))

;; ── (b) :default, remove-all-methods ───────────────────────────────────────────────────────────────────────────────────
(defmulti y3-d identity)
(defmethod y3-d :a [_] :a)
(defmethod y3-d :default [x] [:dflt x])

(deftest b-default-and-remove-all-methods
  (is (= :a (y3-d :a)))
  (is (= [:dflt :z] (y3-d :z)))
  (is (= 2 (count (methods y3-d))))
  (remove-all-methods y3-d)
  (is (= 0 (count (methods y3-d))))
  (is (thrown? IllegalArgumentException (y3-d :a))))

;; ── (c) derive / isa? / parents / ancestors / descendants / underive on the global hierarchy ─────────────────────────────
(derive ::y3-sq ::y3-rect)
(derive ::y3-rect ::y3-shape)
(defmulti y3-kind identity)
(defmethod y3-kind ::y3-shape [_] :shape)

(deftest c-derive-isa-dispatch
  (testing "derive is seen by isa?, parents, ancestors, descendants and dispatch"
    (is (isa? ::y3-sq ::y3-shape))
    (is (not (isa? ::y3-shape ::y3-sq)))
    (is (= #{::y3-rect} (parents ::y3-sq)))
    (is (= #{::y3-rect ::y3-shape} (ancestors ::y3-sq)))
    (is (= #{::y3-sq ::y3-rect} (descendants ::y3-shape)))
    (is (= :shape (y3-kind ::y3-sq))))
  (testing "a derive after a call is seen by the next call"
    (is (thrown? IllegalArgumentException (y3-kind ::y3-tri)))
    (derive ::y3-tri ::y3-shape)
    (is (= :shape (y3-kind ::y3-tri))))
  (testing "underive takes the edge away"
    (underive ::y3-tri ::y3-shape)
    (is (not (isa? ::y3-tri ::y3-shape)))
    (is (thrown? IllegalArgumentException (y3-kind ::y3-tri))))
  (testing "a cyclic derive throws and leaves the hierarchy as it was"
    (is (thrown? Exception (derive ::y3-shape ::y3-sq)))
    (is (isa? ::y3-sq ::y3-shape))
    (is (not (isa? ::y3-shape ::y3-sq)))))

;; ── (d) prefer-method / prefers ────────────────────────────────────────────────────────────────────────────────────────
(derive ::y3-pq ::y3-pa)
(derive ::y3-pq ::y3-pb)
(defmulti y3-p identity)
(defmethod y3-p ::y3-pa [_] :a)
(defmethod y3-p ::y3-pb [_] :b)

(deftest d-prefer-method
  (is (thrown-with-msg? IllegalArgumentException #"neither is preferred" (y3-p ::y3-pq)))
  (is (identical? y3-p (prefer-method y3-p ::y3-pa ::y3-pb)))
  (is (= :a (y3-p ::y3-pq)))
  (is (= {::y3-pa #{::y3-pb}} (prefers y3-p)))
  (testing "a conflicting preference throws and leaves the table as it was"
    (is (thrown? IllegalStateException (prefer-method y3-p ::y3-pb ::y3-pa)))
    (is (= {::y3-pa #{::y3-pb}} (prefers y3-p)))))

;; ── (e) a :hierarchy reference, read at each call ──────────────────────────────────────────────────────────────────────
(def y3-h (atom (derive (make-hierarchy) :y3c :y3p)))
(defmulti y3-hm identity :hierarchy y3-h)
(defmethod y3-hm :y3p [_] :parent)

(deftest e-hierarchy-reference
  (is (= :parent (y3-hm :y3c)))
  (swap! y3-h derive :y3e :y3p)
  (is (= :parent (y3-hm :y3e))))

;; ── (f) writes from futures: every defmethod and every derive stands ───────────────────────────────────────────────────
(defmulti y3-many identity)
(defn add-methods [w k] (dotimes [i k] (defmethod y3-many [w i] [_] [w i])) k)
(defn add-derivs [w k] (dotimes [i k] (derive (keyword "multimethod-atom-test" (str "c" w "-" i)) ::y3-root)) k)

(deftest f-writes-from-futures-lose-nothing
  (testing "4 futures × 100 defmethods of distinct dispatch values: 400 methods"
    (let [fs (mapv (fn [w] (thread-future (fn [] (add-methods w 100)))) (range 4))]
      (is (= [100 100 100 100] (mapv thread-join fs)))
      (is (= 400 (count (methods y3-many))))
      (is (= [3 99] (y3-many [3 99])))))
  (testing "4 futures × 100 derives of distinct child tags: 400 descendants"
    (let [fs (mapv (fn [w] (thread-future (fn [] (add-derivs w 100)))) (range 4))]
      (is (= [100 100 100 100] (mapv thread-join fs)))
      (is (= 400 (count (descendants ::y3-root))))
      (is (isa? :multimethod-atom-test/c3-99 ::y3-root)))))
