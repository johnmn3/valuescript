(ns l07-c12-non-callable-watch-test
  "L07 C12 -- a watch value that is not callable throws at notify, after the write has landed: a keyword throws
   clojure.lang.ArityException (four args to a keyword), a number throws java.lang.ClassCastException; add-watch
   accepts any value; the atom holds the new value when the throw propagates.

   Clojure: add-watch stores any value; notifyWatches invokes it as an IFn (a Keyword at four args ->
   ArityException, a Long -> ClassCastException); `swap` sets the state before notifyWatches, so the write stands.
   VSv1 disagrees with itself (core.js:4113 logs the TypeError on the slab path, runtime.js:2158 throws on the heap
   path), so Clojure decides (master plan 2 rule 5)::1172
   (\"throw on a non-callable instead of skipping\").
   Plan: the L07 plan C12 (gap ATOM-02)."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest a-keyword-watch-throws-arity-after-the-write
  (let [a (atom 0)]
    (add-watch a :k :kw)
    (is (= [:threw "clojure.lang.ArityException" 1]
           (try (do (swap! a inc) [:no-throw @a])
                (catch :default e [:threw (:name (type e)) @a]))))))

(deftest a-number-watch-throws-class-cast-after-the-write
  (let [a (atom 0)]
    (add-watch a :k 42)
    (is (= [:threw "java.lang.ClassCastException" 1]
           (try (do (swap! a inc) [:no-throw @a])
                (catch :default e [:threw (:name (type e)) @a]))))))

(deftest a-throwing-watch-propagates-after-the-write
  (let [a (atom 0)]
    (add-watch a :k (fn [k r o n] (throw (ex-info "boom" {}))))
    (is (= [:threw "boom" 1]
           (try (do (swap! a inc) [:no-throw @a])
                (catch :default e [:threw (ex-message e) @a]))))))

;; A CALLABLE that the apply path does not serve at a count is the ArityException, never the ClassCastException: only a value
;; that is no IFn (a watch value 42, above) is the cast. The tail of the kernel's $calln answered (leg_notfn f) for every
;; callable it fell through on once L07 C11 split the tail; a closure past eight args and a core fn's closure at four or
;; more args reached it (the audit's B1). The default-suite twins are core_fn_arity_test.vs (already-a-program-throw) and
;; pkt_b1_arity_test.vs (a-count-past-twenty-reads-more-than-twenty).
(deftest a-callable-past-its-arity-is-an-arity-exception-not-a-class-cast
  (is (= "clojure.lang.ArityException"
         (try (apply (fn [x] x) (range 9)) (catch :default e (:name (type e))))))
  (is (= "clojure.lang.ArityException"
         (try (apply inc [1 2 3 4]) (catch :default e (:name (type e))))))
  (is (= "clojure.lang.ArityException"
         (try (apply (fn [x] x) (range 22)) (catch :default e (:name (type e)))))))
