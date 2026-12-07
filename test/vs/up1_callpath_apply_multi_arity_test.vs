(ns up1-callpath-apply-multi-arity-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 call-path batch, c3294: `apply` of a multi-arity fn (one arity variadic) over a delayed
;; coll trapped — core.vs prog-h-hof-lzapply served only a 'vfn ' lazily, so the multi-arity
;; fn value (an 'afn ') took prog-h-hof-apply-eager, which realizes the whole coll:
;; (apply (fn ([a] :f1) ([a b & r] …)) (range)) never ended. prog-h-hof-lzapply-afn now reads
;; the fn's arity table and serves the variadic arity lazily; an exact fixed count still wins
;; and anything undecidable takes the eager path, as before.

(defn- maf ([a] :f1) ([a b & r] [a b (vec (take 2 r))]))

(deftest apply-multi-arity-over-infinite-seq
  (testing "the c3294 shape: a variadic arity through a lower fixed one, over (range)"
    (is (= [0 1 [2 3]]
           (apply (fn ([a] :f1) ([a b & r] [a b (vec (take 2 r))])) (range)))))
  (testing "the same through a defn's fn value"
    (is (= [0 1 [2 3]] (apply maf (range)))))
  (testing "a variadic arity with no fixed params, over (range)"
    ;; beside a 0-param arity: a fixed arity with more params than the variadic one requires is Clojure's compile error
    ;; ("Can't have fixed arity function with more params than variadic function"), which the analyzer refuses as Clojure does
    (is (= [0 1 2] (apply (fn ([] :f0) ([& xs] (vec (take 3 xs)))) (range))))))

;; `lazy-seq` takes a body, as Clojure's does: `(lazy-seq (fn [] (list 5)))` is a seq whose content is a fn, and
;; Clojure (and VS) throw "Don't know how to create ISeq from" it — the cases below wrote that until 2026-12-04.
(deftest apply-multi-arity-over-finite-lazy-seq
  (testing "an exact fixed count wins over the variadic arity"
    (is (= :f1 (apply maf (lazy-seq (list 5))))))
  (testing "the variadic arity at its exact fixed count, rest empty"
    (is (= [7 8 []] (apply maf (lazy-seq (list 7 8))))))
  (testing "a multi-arity fn with no variadic arity dispatches exactly"
    (is (= :f2 (apply (fn ([a] :f1) ([a b] :f2)) (lazy-seq (list 1 2))))))
  (testing "no serving arity is the arity error"
    (is (= :threw
           (try (apply (fn ([a b] :f2) ([a b c & r] :var)) (lazy-seq (list 1)))
                :returned
                (catch :default e :threw))))))

(deftest apply-lazy-paths-unchanged
  (testing "a single rest-param fn over (range) stays lazy"
    (is (= [0 1 2] (apply (fn [& xs] (vec (take 3 xs))) (range)))))
  (testing "a plain fixed fn over a vector still applies eagerly"
    (is (= 3 (apply (fn [a b] (+ a b)) [1 2]))))
  (testing "a core fn value over a lazy seq still folds"
    (is (= 6 (apply + (lazy-seq (list 1 2 3)))))))
