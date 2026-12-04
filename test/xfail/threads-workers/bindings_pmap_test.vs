;; gaps: T6 · constraints: C7
;;
;; pmap conveys the binding in force where it is called (L05 round 3 MF3; Clojure's pmap runs each element through
;; `future`, which conveys: binding-conveyor-fn). The engine's spawns (core.vs prog-h-par-dispatch, prog-h-lzpmap,
;; prog--thread-pmap--2) push the frame captured at the spawn around the body (prog-h-convey). On one thread the body
;; runs in place, so a read cannot tell a conveyed frame from the caller's own; a set! can: it reaches the conveyed copy,
;; never the caller's binding (Clojure: the body is another thread's, whose set! of a conveyed binding throws). The three
;; set! assertions are the discriminating ones (pmap one chunk, pmap 3000 = three chunks, pmap-sync).
;;
;; RED BY DESIGN on the committed builder (no conveyance in its engine): the set! in the body rebinds the caller's frame,
;; `FAIL bindings_pmap_test.vs (3 passed, 3 failed)` (the two reads and the root pass; the three set! lines fail). It goes green on a builder carrying L05's
;; core.vs (prog-h-convey) and then moves to vs/test/vs/threading/ beside bindings_test.vs. The mesh half is
;; vs/wasm-threads/tests/progs/pmap_bindings.vs (rows l05-mf3-pmap-*).
(ns bindings-pmap-test
  "L05 C7: pmap's binding conveyance on one thread."
  (:require [clojure.test :refer [deftest testing is]]))

(def ^:dynamic *x* 1)

(deftest pmap-conveys-the-binding
  (testing "pmap's body reads the binding in force where pmap is called"
    (is (= [2 2 2] (binding [*x* 2] (vec (pmap (fn [_] *x*) (range 3))))))
    (is (= 6000 (binding [*x* 2] (reduce + (pmap (fn [_] *x*) (range 3000)))))))
  (testing "a set! in pmap's body does not reach the caller's binding"
    (is (= 2 (binding [*x* 2]
               (try (dorun (pmap (fn [_] (set! *x* 5)) (range 3))) (catch Exception _ nil))
               *x*)))
    (is (= 2 (binding [*x* 2]
               (try (dorun (pmap (fn [_] (set! *x* 5)) (range 3000))) (catch Exception _ nil))
               *x*))))
  (testing "pmap-sync (the eager engine, thread-pmap-chunks): its chunks' set! reaches their own frames"
    (is (= 2 (binding [*x* 2]
               (try (pmap-sync (fn [_] (set! *x* 5)) (range 3000)) (catch Exception _ nil))
               *x*))))
  (testing "the root is untouched"
    (is (= 1 *x*))))
