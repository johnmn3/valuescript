;; gaps: APF-5 · constraints: C9
;;
;; C9: (into [] (dedupe) [nil nil 1]) answers [nil 1] — the dedupe transducer's first item always passes, nil included
;; (Clojure: prev starts as ::none, a sentinel no item equals; VSv1 1b37d45e:src/vs/runtime.js:4070-4074 `let prev = {}`).
;; core.vs prog-h-hof-xfb4 kind 16 keeps a seen-any flag in the stage record field b+3, which prog-h-hof-xfprep seeds with the NUMBER 0;
;; (if seen? …) read 0 as truthy (R10: (if 0 :zero-truthy :zero-falsy) is :zero-truthy), so the first item was compared
;; against prev = nil and a leading nil dropped. The flag is read as (< 0 flag) and set to 1.
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): (into [] (dedupe) [nil nil 1])
;; answers [1] (R10c re-measured). Green on a builder carrying L06's core.vs; then moves to vs/test/vs/auto-parallel/.
(ns l06-c9-dedupe-leading-nil-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest l06-c9-dedupe-transducer-keeps-a-leading-nil
  (is (= [nil 1] (into [] (dedupe) [nil nil 1])))
  (is (= [nil 1 nil] (into [] (dedupe) [nil 1 1 nil nil])))
  ;; 0 is the flag's seed value; it must pass as an item
  (is (= [0 1] (into [] (dedupe) [0 0 1])))
  (is (= (vec (dedupe [nil nil 1])) (into [] (dedupe) [nil nil 1]))))
