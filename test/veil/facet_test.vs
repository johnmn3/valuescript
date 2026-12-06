(ns veil.facet-test
  "Phase 3 gate tests for veil.facet — Facets + Extensions." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.facet :as f]))

;; ═══════════════════════════════════════════════════════════════════
;; Facet Basics (T-3-01 to T-3-06)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-3-01-define-facet
  (let [fac (f/define-facet (fn [vals] (apply str vals)))]
    (is (= :facet (:type fac)))
    (is (pos? (:id fac)))
    (is (= "" (:default fac)) "default is combine([])")))

(deftest t-3-02-static-input
  (let [fac (f/define-facet (fn [vals] (apply str vals)))
        state (f/create-configured-state "hello" [(f/facet-of fac "world")])]
    (is (= "world" (f/facet-value state fac)))))

(deftest t-3-03-multiple-static-inputs
  (let [fac (f/define-facet (fn [vals] (clojure.string/join "," vals)))
        state (f/create-configured-state "x"
                [(f/facet-of fac "a")
                 (f/facet-of fac "b")
                 (f/facet-of fac "c")])]
    (is (= "a,b,c" (f/facet-value state fac)))))

(deftest t-3-04-dynamic-input
  (let [fac (f/define-facet (fn [vals] (first vals)))
        state (f/create-configured-state "hello"
                [(f/facet-compute fac [:doc]
                   (fn [s] (t/text-length (:doc s))))])]
    (is (= 5 (f/facet-value state fac)))))

(deftest t-3-05-no-inputs-returns-default
  (let [fac (f/define-facet (fn [vals] (if (empty? vals) 42 (first vals))))]
    ;; State with no providers for this facet
    (let [state (f/create-configured-state "x" [])]
      (is (= 42 (f/facet-value state fac))))))

(deftest t-3-06-combine-reduces
  (let [fac (f/define-facet (fn [vals] (reduce + 0 vals)))
        state (f/create-configured-state "x"
                [(f/facet-of fac 10)
                 (f/facet-of fac 20)
                 (f/facet-of fac 30)])]
    (is (= 60 (f/facet-value state fac)))))

;; ═══════════════════════════════════════════════════════════════════
;; Extension Resolution (T-3-07 to T-3-12)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-3-07-nested-arrays
  (let [fac (f/define-facet (fn [vals] (count vals)))
        state (f/create-configured-state "x"
                [[(f/facet-of fac 1) (f/facet-of fac 2)]
                 (f/facet-of fac 3)])]
    (is (= 3 (f/facet-value state fac)) "nested arrays should flatten")))

(deftest t-3-08-empty-extensions
  (let [state (f/create-configured-state "hello" [])]
    (is (= "hello" (t/text->string (:doc state))))))

(deftest t-3-09-field-in-config
  (let [counter (f/define-field
                  (fn [state] 0)
                  (fn [val tr] (inc val)))
        state (f/create-configured-state "x" [counter])]
    (is (= 0 (f/field-value state counter)))))

(deftest t-3-10-facet-from-different-extensions
  (let [fac (f/define-facet (fn [vals] (reduce + 0 vals)))
        ext1 (f/facet-of fac 5)
        ext2 (f/facet-of fac 15)
        state (f/create-configured-state "x" [ext1 ext2])]
    (is (= 20 (f/facet-value state fac)))))

;; ═══════════════════════════════════════════════════════════════════
;; StateField (T-3-13 to T-3-17)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-3-13-field-create
  (let [counter (f/define-field
                  (fn [state] 42)
                  (fn [val tr] val))
        state (f/create-configured-state "x" [counter])]
    (is (= 42 (f/field-value state counter)))))

(deftest t-3-14-field-update
  (let [counter (f/define-field
                  (fn [state] 0)
                  (fn [val tr] (inc val)))
        s1 (f/create-configured-state "hello" [counter])
        tr (st/update-state s1 {:from 5 :insert "!"})
        s2 (f/update-configured-state s1 tr)]
    (is (= 0 (f/field-value s1 counter)) "original unchanged")
    (is (= 1 (f/field-value s2 counter)) "updated after transaction")))

(deftest t-3-15-field-persists
  (let [counter (f/define-field
                  (fn [state] 0)
                  (fn [val tr] (inc val)))
        s1 (f/create-configured-state "abc" [counter])
        tr1 (st/update-state s1 {:from 3 :insert "d"})
        s2 (f/update-configured-state s1 tr1)
        tr2 (st/update-state s2 {:from 4 :insert "e"})
        s3 (f/update-configured-state s2 tr2)]
    (is (= 0 (f/field-value s1 counter)))
    (is (= 1 (f/field-value s2 counter)))
    (is (= 2 (f/field-value s3 counter)))))

(deftest t-3-16-field-provides-facet
  (let [counter (f/define-field
                  (fn [state] 0)
                  (fn [val tr] (inc val))
                  {:provide (fn [field]
                              [])})
        state (f/create-configured-state "x" [counter])]
    ;; Just verify field + provide doesn't crash
    (is (= 0 (f/field-value state counter)))))

(deftest t-3-17-multiple-fields
  (let [f1 (f/define-field (fn [s] "a") (fn [v tr] (str v "+")))
        f2 (f/define-field (fn [s] 0) (fn [v tr] (inc v)))
        s1 (f/create-configured-state "x" [f1 f2])
        tr (st/update-state s1 {:from 1 :insert "y"})
        s2 (f/update-configured-state s1 tr)]
    (is (= "a" (f/field-value s1 f1)))
    (is (= 0 (f/field-value s1 f2)))
    (is (= "a+" (f/field-value s2 f1)))
    (is (= 1 (f/field-value s2 f2)))))

;; ═══════════════════════════════════════════════════════════════════
;; Compartment (T-3-18 to T-3-20)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-3-18-compartment-wraps
  (let [comp (f/compartment)
        fac  (f/define-facet (fn [vals] (first vals)))
        state (f/create-configured-state "x"
                [(f/compartment-of comp (f/facet-of fac "hello"))])]
    (is (= "hello" (f/facet-value state fac)))))

(deftest t-3-19-compartment-in-nested
  (let [comp (f/compartment)
        fac  (f/define-facet (fn [vals] (count vals)))
        state (f/create-configured-state "x"
                [(f/facet-of fac 1)
                 (f/compartment-of comp (f/facet-of fac 2))])]
    (is (= 2 (f/facet-value state fac)))))

;; ═══════════════════════════════════════════════════════════════════
;; Lazy/computed (T-3-21 to T-3-25)
;; ═══════════════════════════════════════════════════════════════════

(deftest t-3-21-computed-on-access
  ;; Dynamic facets compute their value when accessed
  (let [call-count (atom 0)
        fac (f/define-facet (fn [vals] (first vals)))
        state (f/create-configured-state "hello"
                [(f/facet-compute fac [:doc]
                   (fn [s]
                     (swap! call-count inc)
                     (t/text-length (:doc s))))])]
    ;; First access computes
    (is (= 5 (f/facet-value state fac)))
    ;; Second access also computes (no caching in v1 — that's Phase 3.5)
    (is (= 5 (f/facet-value state fac)))))

(deftest t-3-22-facet-with-no-config
  ;; State without config should return facet default
  (let [fac (f/define-facet (fn [vals] (if (empty? vals) :none (first vals))))
        state (st/create-state "hello")]
    (is (= :none (f/facet-value state fac)))))

(deftest t-3-23-multiple-facets
  (let [f1 (f/define-facet (fn [vals] (apply str vals)))
        f2 (f/define-facet (fn [vals] (reduce + 0 vals)))
        state (f/create-configured-state "x"
                [(f/facet-of f1 "hello")
                 (f/facet-of f2 10)
                 (f/facet-of f2 20)])]
    (is (= "hello" (f/facet-value state f1)))
    (is (= 30 (f/facet-value state f2)))))

(deftest t-3-24-dynamic-reflects-state
  (let [fac (f/define-facet (fn [vals] (first vals)))
        state (f/create-configured-state "abc"
                [(f/facet-compute fac [:doc]
                   (fn [s] (t/text-length (:doc s))))])]
    (is (= 3 (f/facet-value state fac)))
    ;; After edit, a new state with same config should reflect new doc
    (let [tr (st/update-state state {:from 3 :insert "d"})
          s2 (f/update-configured-state state tr)]
      (is (= 4 (f/facet-value s2 fac))))))

(deftest t-3-25-extension-is-value
  ;; Extensions are just data — vectors, maps, composable
  (let [fac (f/define-facet (fn [vals] (count vals)))
        my-ext [(f/facet-of fac 1) (f/facet-of fac 2)]
        state (f/create-configured-state "x" [my-ext (f/facet-of fac 3)])]
    (is (= 3 (f/facet-value state fac)))))
