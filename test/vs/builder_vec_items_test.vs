(ns builder-vec-items-test
  "The builder's `vec` reads the items of any seqable. In the pair, member code's bare `vec` is served by the ground row
   program/vecof (leg:utility.call-by-name-1: a ground row wins over a member of the same name), where a program binds
   core's prog--vec--1. vecof counted its argument as a kernel vector's, so a delayed seq read wrong. MEASURED before
   (2026-12-16 4:54 AM ET, probe pair e0f73ed7c85's dev image, at macro time): (vs.meter.schedule/frame-bytes x 0) of
   (map identity [:i32 :i64 :f64]) threw \"page … is not resident and no tier serves it\" where the vector answers 84
   (so did a lazy concat, a `for` and a list), and the schedule's own (vec (concat …)) was [] —
   vs.meter.schedule/instructions empty, so every σ table built from it.
   A macro body runs on the builder's image, so a macro that calls a builder member reads the pair's vecof; frame-bytes'
   `(vec local-types)` is such a call (func 22100 of that pair: i32.const 16887632, DIRECT/dispatch-1)."
  (:require [clojure.test :refer [deftest is]]))

(defmacro builder-frame-bytes
  "vs.meter.schedule/frame-bytes of the types [:i32 :i64 :f64] in the rep `shape` names, computed in the builder"
  [shape]
  (pr-str
    (try
      (vs.meter.schedule/frame-bytes
        (case shape
          :vector [:i32 :i64 :f64]
          :lazy-map (map identity [:i32 :i64 :f64])
          :lazy-concat (concat [:i32] [:i64 :f64])
          :for (for [t [:i32 :i64 :f64]] t)
          :list (list :i32 :i64 :f64))
        0)
      (catch :default e (str "threw " (ex-message e))))))

(deftest the-builder-frame-of-a-vector
  ;; σ v1's frame: an activation of 64 bytes, then :i32 4 + :i64 8 + :f64 8 (schedule.vs :s2 :frame)
  (is (= "84" (builder-frame-bytes :vector))))

(deftest vec-in-the-builder-reads-a-delayed-seq
  (is (= "84" (builder-frame-bytes :lazy-map)))
  (is (= "84" (builder-frame-bytes :lazy-concat)))
  (is (= "84" (builder-frame-bytes :for))))

(deftest vec-in-the-builder-reads-a-list
  (is (= "84" (builder-frame-bytes :list))))
