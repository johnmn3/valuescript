(ns q6-knc-nth-guard-swallow-test
  (:require [clojure.test :refer [deftest is testing]]))

;; "The -kncNthGuard swallow class": nth never swallows a throw it did not raise, measured on valuescript.wasm.
;;
;; THE CLASS. A read guard that catches whatever the kernel accessor throws
;; and answers a miss value makes a defect read as a designed miss. The
;; -kncNthGuard shape was
;;   try { … } catch (e) { if (e instanceof RangeError) throw e; } return undefined;
;; and its symptom was a trapped kernel read coming back as the misleading
;; "nth: unsupported collection type 0x". No guard of this kind remains on
;; the read paths: -kncNthGuard, -vecNthGuard, -kncNthBox, -kncGetBox,
;; -kncCountGuard and -kncHomedGuard are all gone. The two checks below keep
;; it that way: one over the compiled module's structure, one over the
;; behaviour of the reads themselves.
;;
;; THE CHECKS, in two halves.
;;  (1) Structural: a census of the debug copy decodes
;;      valuescript.wasm and proves no catch construct is reachable from any nth entry
;;      (vs-nth, -c2-nth2/3, vs--c1-nth-total, program/nth2, program/prog:nth/3,
;;      program/k7vnth2/3), with a positive control that must fire. GREEN on the
;;      committed cut (sha256 e72f4c29b896…). A guard of this class, back on
;;      the nth path, turns it RED.
;;  (2) This file: the kernel vector read (-c2-nth3 →
;;      vector-nth-arm → f1 $k7_vnth) and its sibling arms answer ONLY their
;;      designed misses — a negative index or one >= count, as a returned
;;      notFound — and read hits.
;;
;; WHY (1) IS NOT AN `is` HERE (MEASURED on the committed valuescript.wasm): every
;; unexpected failure on the nth path is loud and uncatchable. (nth [10 20 30] 5)
;; traps in vs--c1-nth-oob (under vs--c1-nth-total); a keyword, nil or string
;; index WITH :nf supplied traps in the index unbox; 1.5 traps in
;; program/prog:nth/3's integer coercion; and
;; the runtime of a program's `try` (program/prog:try-runtime) re-throws any payload
;; that is not the program's own throw. A trap walls the whole file, so those
;; cases are not tested here. No program code runs
;; inside nth's read either: map / filter realize at construction on this leg
;; and lazy-seq / iterate are not linked, so there is no catchable failure for
;; a program to plant under nth.

(defn- caught
  "Run thunk f: [:returned v] when it returns, [:threw msg] when it throws."
  [f]
  (try [:returned (f)]
       (catch :default e [:threw (ex-message e)])))

(defn- swallowing
  "The Q6 class in miniature: thunk f behind a catch-all that answers miss."
  [f miss]
  (try (f)
       (catch :default _e miss)))

(deftest q6-control-a-catch-all-reads-a-failure-as-a-miss
  (testing "the red signature, produced on purpose by a program-level catch-all"
    (is (= [:threw "q6-ctl"] (caught (fn [] (throw (ex-info "q6-ctl" {}))))))
    (is (= [:returned :nf]
           (caught (fn [] (swallowing (fn [] (throw (ex-info "q6-ctl" {}))) :nf)))))))

(deftest q6-knc-vector-read-answers-only-its-designed-misses
  (testing "hits read the element"
    (is (= [:returned 30] (caught (fn [] (nth [10 20 30] 2 :nf)))))
    (is (= [:returned 20] (caught (fn [] (nth [10 20 30] 1)))))
    (is (= [:returned 99] (caught (fn [] (nth (vec (range 100)) 99 :nf)))))
    (is (= [:returned 3] (caught (fn [] (nth (conj [1 2] 3) 2 :nf))))))
  (testing "a negative index or one >= count is the designed miss: notFound, returned"
    (is (= [:returned :nf] (caught (fn [] (nth [10 20 30] 3 :nf)))))
    (is (= [:returned :nf] (caught (fn [] (nth [10 20 30] -1 :nf)))))
    (is (= [:returned :nf] (caught (fn [] (nth (vec (range 100)) 100 :nf)))))
    (is (= [:returned nil] (caught (fn [] (nth [10 20 30] 5 nil)))))))

(deftest q6-sibling-arms-answer-only-their-designed-misses
  (testing "list, seq, cons, a realized map, a map entry, nil, string"
    (is (= [:returned 2] (caught (fn [] (nth (list 1 2) 1 :nf)))))
    (is (= [:returned :nf] (caught (fn [] (nth (list 1 2) 5 :nf)))))
    (is (= [:returned 3] (caught (fn [] (nth (seq [1 2 3]) 2 :nf)))))
    (is (= [:returned :nf] (caught (fn [] (nth (seq [1 2 3]) 7 :nf)))))
    (is (= [:returned 2] (caught (fn [] (nth (cons 0 [1 2]) 2 :nf)))))
    (is (= [:returned :nf] (caught (fn [] (nth (cons 0 [1 2]) 9 :nf)))))
    (is (= [:returned 3] (caught (fn [] (nth (map inc [1 2]) 1 :nf)))))
    (is (= [:returned :nf] (caught (fn [] (nth (map inc [1 2]) 5 :nf)))))
    (is (= [:returned :a] (caught (fn [] (nth (first {:a 1}) 0 :nf)))))
    (is (= [:returned :nf] (caught (fn [] (nth nil 0 :nf)))))
    (is (= [:returned nil] (caught (fn [] (nth nil 0)))))
    (is (= [:returned \b] (caught (fn [] (nth "abc" 1 :nf)))))      ;; a string's element is a char (UP1 A1)
    (is (= [:returned :nf] (caught (fn [] (nth "abc" 9 :nf)))))))
