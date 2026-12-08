(ns mm-cache-test
  "THE METHOD CACHE (kernel program_runtime.vs $mfn_call / $mmc_fill): a multimethod call answers its dispatch fn and, for
   a dispatch value that is a keyword with a method of its own, its method from this thread's table while the
   multimethod's atom still holds the state the entry was filled under. Every write of the multimethod — defmethod,
   remove-method, remove-all-methods, prefer-method — is a swap of that atom, so the next call takes the door again.
   Each expectation is the answer the door gives (JVM Clojure's); the tests call twice or more before each write, so the
   call after the write is the one a stale entry would answer wrongly. `vs test` runs on one thread: the table is per
   thread and holds nothing another thread reads, so there is no cross-thread case to pin here."
  (:require [clojure.test :refer [deftest testing is]]))

;; ── the scoreboard row's shape: a fn of the map's :kind, two keywords ─────────────────────────────────
(defmulti mc-kind (fn [x] (:kind x)))
(defmethod mc-kind :a [x] 1)
(defmethod mc-kind :b [x] 2)

(defn mc-sum [n a b]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mc-kind (if (even? i) a b)))) acc)))

(deftest a-cached-call-answers-as-the-door
  (is (= 1 (mc-kind {:kind :a})))
  (is (= 1 (mc-kind {:kind :a})))
  (is (= 2 (mc-kind {:kind :b})))
  (is (= 2 (mc-kind {:kind :b})))
  (is (= 3000 (mc-sum 2000 {:kind :a} {:kind :b})))
  (is (= 2000 (mc-sum 2000 {:kind :a} {:kind :a})))
  (is (thrown? IllegalArgumentException (mc-kind {:kind :c})))
  (is (thrown? IllegalArgumentException (mc-kind {}))))

;; ── a keyword as the dispatch fn, more than one argument ────────────────────────────────────────
(defmulti mc-op :op)
(defmethod mc-op :add [node k] (+ (:x node) k))
(defmethod mc-op :mul [node k] (* (:x node) k))
(defmethod mc-op :default [node k] [:default k])

(defmulti mc-three (fn [a b c] b))
(defmethod mc-three :l [a b c] (- a c))
(defmethod mc-three :r [a b c] (- c a))

(deftest every-argument-reaches-the-dispatch-fn-and-the-method
  (dotimes [_ 3]
    (is (= 3 (mc-op {:op :add :x 1} 2)))
    (is (= 8 (mc-op {:op :mul :x 4} 2)))
    (is (= [:default 5] (mc-op {:x 1} 5)))
    (is (= 4 (mc-three 5 :l 1)))
    (is (= -4 (mc-three 5 :r 1)))))

;; ── THE KEYWORD DISPATCH ($mm_kwdoor): a keyword dispatch fn reads every receiver as `(:k x)` / `(:k x d)` does ─────────
(defrecord McRec [kind n])
(defmulti mc-kw :kind)
(defmethod mc-kw :a [x] [:a (:n x)])
(defmethod mc-kw :b [x] [:b (:n x)])
(defmethod mc-kw nil [x] [:nil x])
(defmethod mc-kw :default [x] [:dflt (:kind x)])

(defmulti mc-kw2 :kind)
(defmethod mc-kw2 :a [x d] [:a d])
(defmethod mc-kw2 :none [x d] [:none d])
(defmethod mc-kw2 nil [x d] [:nil d])

(deftest a-keyword-dispatch-fn-reads-as-the-keyword-does
  (dotimes [_ 3]
    (testing "a plain map, hit and miss"
      (is (= [:a 1] (mc-kw {:kind :a :n 1})))
      (is (= [:b 2] (mc-kw {:kind :b :n 2})))
      (is (= [:nil {:n 3}] (mc-kw {:n 3})))
      (is (= [:nil {}] (mc-kw {})))
      (is (= [:nil {:kind nil}] (mc-kw {:kind nil})))
      (is (= [:dflt :zz] (mc-kw {:kind :zz}))))
    (testing "a sorted map, a map past the array-map size, a record, nil, a value that is no map"
      (is (= [:a 4] (mc-kw (sorted-map :kind :a :n 4))))
      (is (= [:b 5] (mc-kw (assoc (zipmap (range 40) (range 40)) :kind :b :n 5))))
      (is (= [:a 6] (mc-kw (McRec. :a 6))))
      (is (= [:b 7] (mc-kw (->McRec :b 7))))
      (is (= [:nil nil] (mc-kw nil)))
      (is (= [:nil 5] (mc-kw 5)))
      (is (= [:nil "s"] (mc-kw "s")))
      (is (= [:nil [1 2]] (mc-kw [1 2]))))
    (testing "two arguments: the second is the keyword's not-found"
      (is (= [:a 9] (mc-kw2 {:kind :a} 9)))
      (is (= [:none :none] (mc-kw2 {} :none)))
      (is (= [:nil nil] (mc-kw2 {} nil)))
      (is (= [:a :none] (mc-kw2 (McRec. :a 1) :none)))
      (is (= [:none :none] (mc-kw2 nil :none))))))

;; ── a defmethod after cached calls: a new value, then a replaced method ────────────────────────────────
(defmulti mc-add identity)
(defmethod mc-add :x [_] :x1)

(deftest a-defmethod-after-cached-calls-is-seen
  (is (= :x1 (mc-add :x)))
  (is (= :x1 (mc-add :x)))
  (is (thrown? IllegalArgumentException (mc-add :y)))
  (defmethod mc-add :y [_] :y1)
  (is (= :y1 (mc-add :y)))
  (is (= :y1 (mc-add :y)))
  (is (= :x1 (mc-add :x)))
  (defmethod mc-add :x [_] :x2)
  (is (= :x2 (mc-add :x)))
  (is (= :x2 (mc-add :x)))
  (is (= :y1 (mc-add :y))))

;; ── remove-method and remove-all-methods after cached calls ──────────────────────────────────────
(defmulti mc-rm identity)
(defmethod mc-rm :a [_] 1)
(defmethod mc-rm :b [_] 2)

(deftest a-removed-method-is-gone-at-the-next-call
  (is (= 1 (mc-rm :a)))
  (is (= 1 (mc-rm :a)))
  (is (= 2 (mc-rm :b)))
  (is (= 2 (mc-rm :b)))
  (remove-method mc-rm :a)
  (is (thrown? IllegalArgumentException (mc-rm :a)))
  (is (= 2 (mc-rm :b)))
  (is (= 2 (mc-rm :b)))
  (remove-all-methods mc-rm)
  (is (thrown? IllegalArgumentException (mc-rm :b)))
  (defmethod mc-rm :b [_] 3)
  (is (= 3 (mc-rm :b)))
  (is (= 3 (mc-rm :b))))

;; ── a :default that an own method later replaces, and back ───────────────────────────────────────
(defmulti mc-d identity)
(defmethod mc-d :default [x] [:dflt x])

(deftest a-default-answer-is-never-an-entry
  (is (= [:dflt :q] (mc-d :q)))
  (is (= [:dflt :q] (mc-d :q)))
  (defmethod mc-d :q [_] :own)
  (is (= :own (mc-d :q)))
  (is (= :own (mc-d :q)))
  (remove-method mc-d :q)
  (is (= [:dflt :q] (mc-d :q)))
  (is (= [:dflt :q] (mc-d :q))))

;; ── the hierarchy: an inherited answer is the door's at every call; an own method wins over it ───────────────────
(derive ::mc-sq ::mc-shape)
(defmulti mc-h identity)
(defmethod mc-h ::mc-shape [_] :shape)

(deftest a-hierarchy-answer-is-never-an-entry
  (is (= :shape (mc-h ::mc-sq)))
  (is (= :shape (mc-h ::mc-sq)))
  (is (= :shape (mc-h ::mc-shape)))
  (is (= :shape (mc-h ::mc-shape)))
  (defmethod mc-h ::mc-sq [_] :sq)
  (is (= :sq (mc-h ::mc-sq)))
  (is (= :sq (mc-h ::mc-sq)))
  (remove-method mc-h ::mc-sq)
  (is (= :shape (mc-h ::mc-sq)))
  (is (thrown? IllegalArgumentException (mc-h ::mc-tri)))
  (derive ::mc-tri ::mc-shape)
  (is (= :shape (mc-h ::mc-tri)))
  (underive ::mc-tri ::mc-shape)
  (is (thrown? IllegalArgumentException (mc-h ::mc-tri)))
  (is (= :shape (mc-h ::mc-shape))))

;; ── prefer-method after cached calls ────────────────────────────────────────────────
(derive ::mc-pq ::mc-pa)
(derive ::mc-pq ::mc-pb)
(defmulti mc-p identity)
(defmethod mc-p ::mc-pa [_] :a)
(defmethod mc-p ::mc-pb [_] :b)

(deftest a-preference-is-seen-at-the-next-call
  (is (= :a (mc-p ::mc-pa)))
  (is (= :a (mc-p ::mc-pa)))
  (is (= :b (mc-p ::mc-pb)))
  (is (thrown-with-msg? IllegalArgumentException #"neither is preferred" (mc-p ::mc-pq)))
  (prefer-method mc-p ::mc-pa ::mc-pb)
  (is (= :a (mc-p ::mc-pq)))
  (is (= :a (mc-p ::mc-pq)))
  (is (= :a (mc-p ::mc-pa)))
  (is (= :b (mc-p ::mc-pb)))
  (is (= :b (mc-p ::mc-pb))))

;; ── dispatch values that are no keyword: the door, every call ────────────────────────────────────
(defmulti mc-any identity)
(defmethod mc-any 1 [_] :one)
(defmethod mc-any "s" [_] :str)
(defmethod mc-any [1 2] [_] :vec)
(defmethod mc-any nil [_] :nil)
(defmethod mc-any true [_] :true)
(defmethod mc-any :k [_] :kw)
(defmethod mc-any :default [x] [:dflt x])

(deftest a-value-that-is-no-keyword-answers-as-before
  (dotimes [_ 3]
    (is (= :one (mc-any 1)))
    (is (= :str (mc-any "s")))
    (is (= :str (mc-any (str "s"))))
    (is (= :vec (mc-any [1 2])))
    (is (= :nil (mc-any nil)))
    (is (= :true (mc-any true)))
    (is (= :kw (mc-any :k)))
    (is (= :kw (mc-any (keyword "k"))))
    (is (= [:dflt false] (mc-any false)))
    (is (= [:dflt 2] (mc-any 2)))))

;; ── a dispatch fn that writes the multimethod: the method read follows the write ────────────────────────
(def mc-hook (atom nil))
(defmulti mc-self (fn [x] (let [h @mc-hook] (when h (h))) x))
(defmethod mc-self :k [_] :first)

(deftest a-dispatch-fn-that-writes-the-multimethod
  (is (= :first (mc-self :k)))
  (is (= :first (mc-self :k)))
  (reset! mc-hook (fn [] (reset! mc-hook nil) (defmethod mc-self :k [_] :second)))
  (is (= :second (mc-self :k)))
  (is (= :second (mc-self :k)))
  (reset! mc-hook (fn [] (reset! mc-hook nil) (remove-method mc-self :k)))
  (is (thrown? IllegalArgumentException (mc-self :k))))

;; ── more dispatch values than the table has entries (512), over two multimethods sharing it ───────────────────
(defmulti mc-many identity)
(defmethod mc-many :default [x] :d)
(defmulti mc-many2 identity)
(defmethod mc-many2 :default [x] :d2)

(deftest more-values-than-entries
  (let [ks (mapv (fn [i] (keyword (str "mck" i))) (range 700))
        own (filterv (fn [k] (even? (count (name k)))) ks)]
    (doseq [k own] (defmethod mc-many k [x] [1 x]))
    (doseq [k ks] (defmethod mc-many2 k [x] [2 x]))
    (dotimes [_ 2]
      (is (= (count own) (count (filter (fn [k] (= [1 k] (mc-many k))) ks))))
      (is (= (- 700 (count own)) (count (filter (fn [k] (= :d (mc-many k))) ks))))
      (is (= 700 (count (filter (fn [k] (= [2 k] (mc-many2 k))) ks)))))
    (remove-all-methods mc-many2)
    (is (thrown? IllegalArgumentException (mc-many2 (first ks))))
    (is (thrown? IllegalArgumentException (mc-many2 (peek ks))))))
