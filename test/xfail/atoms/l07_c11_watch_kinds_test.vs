;; gaps: ATOM-02 · constraints: L07/C11
(ns l07-c11-watch-kinds-test
  "L07 C11 -- every watch value fires once per committed write as (f key atom old new) with four real args and the
   atom identical to the ref: a plain fn, a variadic fn, a multi-arity fn with a 4-arity (its 4-arity branch), a
   multi-arity fn without a 1-arity, a partial, a comp, a multimethod, a bound-fn*; and the program leg's `apply`
   serves a multimethod, a bound-fn and a juxt past three args.

   VSv1 core.js:4110-4115@1b37d45e `_notifyWatches` calls f(k, atm, old, new) for every entry; runtime.js:2158-2159,
   2172-2173, 2184-2185; Clojure Atom.notifyWatches invokes each watch as an IFn at four args.
   Plan: the L07 plan C11 (gap ATOM-02)."
  (:require [clojure.test :refer [deftest testing is]]))

;; the multimethod watch's log: a defmethod body can only close over a var
(def watch-mfn-log (atom []))

(defmulti watch-mfn
  "a multimethod: an mfn fn-object"
  (fn [k atm old new] :default))

(defmethod watch-mfn :default [k atm old new]
  (swap! watch-mfn-log conj [:m k atm old new]))

(defn- normalize
  "each logged [tag k r o n] as [tag k <r is the atom> o n]; `get`, so a short entry (a watch handed one packed
   vector) reads as nils and the deftest FAILs instead of the file tripping"
  [a seen]
  (mapv (fn [v] [(get v 0) (get v 1) (identical? a (get v 2)) (get v 3) (get v 4)]) seen))

;; one committed write; a watch that throws (a fn handed the wrong number of args) is reported by the deftest's own
;; assertion instead of tripping the file
(defn- fire! [a]
  (try (swap! a inc) (catch :default e [:threw (:name (type e))])))

(deftest watch-plain-closure-invoked
  (let [a (atom 0)
        seen (atom [])]
    (add-watch a :k (fn [k r o n] (swap! seen conj [:c k r o n])))
    (fire! a)
    (is (= [[:c :k true 0 1]] (normalize a @seen)))))

(deftest watch-variadic-invoked
  (let [a (atom 0)
        seen (atom [])]
    (add-watch a :k (fn [& args] (swap! seen conj (into [:v] args))))
    (fire! a)
    (is (= [[:v :k true 0 1]] (normalize a @seen)))))

(deftest watch-multi-arity-with-4-arity-invoked
  (let [a (atom 0)
        seen (atom [])]
    (add-watch a :k (fn ([k r o n] (swap! seen conj [:four k r o n]))
                      ([x] (swap! seen conj [:one x nil nil nil]))))
    (fire! a)
    (is (= [[:four :k true 0 1]] (normalize a @seen)))))

(deftest watch-multi-arity-without-1-arity-invoked
  (let [a (atom 0)
        seen (atom [])]
    (add-watch a :k (fn ([k r o n] (swap! seen conj [:four k r o n]))
                      ([k r o n p] (swap! seen conj [:five k r o n]))))
    (fire! a)
    (is (= [[:four :k true 0 1]] (normalize a @seen)))))

(deftest watch-partial-invoked
  (let [a (atom 0)
        seen (atom [])]
    (add-watch a :k (partial (fn [tag k r o n] (swap! seen conj [tag k r o n])) :p))
    (fire! a)
    (is (= [[:p :k true 0 1]] (normalize a @seen)))))

(deftest watch-comp-invoked
  (let [a (atom 0)
        seen (atom [])]
    (add-watch a :k (comp (fn [v] (swap! seen conj v)) (fn [k r o n] [:comp k r o n])))
    (fire! a)
    (is (= [[:comp :k true 0 1]] (normalize a @seen)))))

(deftest watch-multimethod-invoked
  (reset! watch-mfn-log [])
  (let [a (atom 0)]
    (add-watch a :k watch-mfn)
    (fire! a)
    (is (= [[:m :k true 0 1]] (normalize a @watch-mfn-log)))))

(deftest watch-bfn-fn-object-invoked
  (let [a (atom 0)
        seen (atom [])
        bw (bound-fn* (fn [k r o n] (swap! seen conj [:b k r o n])))]
    (add-watch a :k bw)
    (fire! a)
    (is (= [[:b :k true 0 1]] (normalize a @seen)))))

(defmulti apply-mw (fn [k r o n] :default))
(defmethod apply-mw :default [k r o n] [:m k o n])

(deftest apply-of-a-multimethod-a-bound-fn-and-a-juxt-past-three-args
  (let [bw (bound-fn* (fn [k r o n] [:b k o n]))
        jx (juxt (fn [k r o n] k) (fn [k r o n] n))]
    (is (= [[:m 1 3 4] [:b 1 3 4] [1 4]]
           [(try (apply apply-mw [1 2 3 4]) (catch :default e [:threw (:name (type e))]))
            (try (apply bw [1 2 3 4]) (catch :default e [:threw (:name (type e))]))
            (try (apply jx [1 2 3 4]) (catch :default e [:threw (:name (type e))]))]))))
