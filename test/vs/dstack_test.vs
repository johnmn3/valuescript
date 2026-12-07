;; dstack_test.vs — wave 8 P4 THE DATA STACK (kernel thread_word.vs; program_runtime.vs rt-ds-* rows; John ruled
;; 2026-12-06 7:13 PM ET: the arena is allowed). A temporary is bumped inside a mark / release, read in its own frame,
;; and dies at the release; one that ESCAPES is promoted first (rt-ds-escape) and outlives the release — NEGATIVE: its
;; value survives the next temporaries written over the same bytes. These rows are the frame lowering's; the tests call
;; them by hand, so every temporary here is read before its release and every kept one went through rt-ds-escape.
(ns dstack-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- stats [] (let [s (vs.core/rt-ds-stats)] [(bit-and s 1048575) (bit-shift-right s 20)]))

(deftest a-temporary-reads-its-value-and-dies-at-the-release
  (let [m (vs.core/rt-ds-mark)]
    (is (pos? m))
    (let [b (vs.core/rt-ds-box-i32 1000000)
          r (+ b 1)]
      (is (= 1 (vs.core/rt-ds-in b)))
      (vs.core/rt-ds-release m)
      (is (= 1000001 r)))
    (is (= m (vs.core/rt-ds-mark)) "the release put the pointer back")))

(deftest a-small-value-is-the-cached-box-never-a-temporary
  (let [m (vs.core/rt-ds-mark)
        b (vs.core/rt-ds-box-i32 100)]
    (is (= 0 (vs.core/rt-ds-in b)))
    (is (= 100 b))
    (vs.core/rt-ds-release m)))

;; NEGATIVE: a temporary that escapes into an atom is promoted, so the release and the next bumps over the same bytes
;; do not reach it
(deftest an-escaping-temporary-is-promoted-not-freed
  (let [a (atom nil)
        [u0 p0] (stats)
        m (vs.core/rt-ds-mark)
        b (vs.core/rt-ds-box-i32 7777777)
        k (vs.core/rt-ds-escape b)]
    (is (= 0 (vs.core/rt-ds-in k)))
    (reset! a k)
    (vs.core/rt-ds-release m)
    (let [m2 (vs.core/rt-ds-mark)
          over (vs.core/rt-ds-box-i32 1234567)]   ;; the same 32 bytes b had
      (is (= 1234567 over))
      (vs.core/rt-ds-release m2))
    (is (= 7777777 @a))
    (is (= (+ p0 1) (second (stats))) "one promotion")))

;; a value that is no temporary passes rt-ds-escape as itself
(deftest escape-of-a-counted-value-is-itself
  (let [v [1 2 3]]
    (is (identical? v (vs.core/rt-ds-escape v)))))
