;; gaps: EM4-F1 · constraints: EM4 held half F1
;; f1_special_name_test.vs — EM4 held half, F1 (2026-10-20 ET): a namespace may replace a macro-like special name.
;; Clojure: `deftype`, `extend-type`, `fn`, `let`, `loop`, `letfn`, `ns`, `defprotocol` are macros (the special forms are
;; `deftype*`, `fn*`, `let*` …), so a namespace that excludes one with (:refer-clojure :exclude [n]) may define it, and a
;; macro a namespace defines or refers by that name is what the bare name means there; `clojure.core/deftype` (what a
;; core macro's expansion writes) still means the core's form.
;; Red-first: the committed builder (post-Branch-A, 4fdc2474) refuses the first defmacro below — `X 2 0 … reserved
;; name: deftype is a special form; choose another name`, rc 75 — and with it eve's 16 types (eve.deftype,
;; eve.deftype-proto.macros and eve.alpha define a macro named deftype / extend-type).
;; JVM Clojure 1.12: every assertion passes (the same forms; Clojure warns at the :refer of em4.f1-refer, then replaces).
;; Leg: VALUESCRIPT_PATH=<a builder carrying analyzer.vs special-head-replaced?> VS_TEST_DIR=test/xfail/eve-migration/f1 vs test
(ns em4.f1-lib
  (:refer-clojure :exclude [deftype extend-type]))

(defmacro deftype [n & _] `(def ~n [:lib-deftype '~n]))
(defmacro extend-type [t & _] `[:lib-extend-type '~t])
;; a syntax-quote of an excluded name is this namespace's (em4.f1-lib/deftype), wherever the macro expands
(defmacro defthing [n] `(deftype ~n :via-defthing))

(deftype own)                                        ;; the bare name: this namespace's macro
(def own-ext (extend-type String))
(def local-shadow (let [deftype (fn [x] [:local x])] (deftype 1)))

;; the core's forms are untouched here: defrecord expands to clojure.core/deftype, extend-protocol to
;; clojure.core/extend-type (macros.vs -core-sym), never to this namespace's macros
(defprotocol LP (lp [x]))
(defrecord LR [a] LP (lp [_] [:record a]))
(extend-protocol LP String (lp [s] [:string s]))
(def core-forms [(lp (->LR 1)) (lp "s") (:a (map->LR {:a 2}))])

(ns em4.f1-user
  (:require [em4.f1-lib :as l]))

(l/deftype qualified)                                ;; a qualified head: the macro it names
(l/defthing via-sq)                                  ;; a syntax-quoted head: em4.f1-lib/deftype
(deftype T [a])                                      ;; no exclusion, no macro of that name here: the core's deftype
(def core-type (.-a (T. 7)))

(ns em4.f1-refer
  (:require [em4.f1-lib :refer [deftype]]))

(deftype referred)                                   ;; a referred macro wins its head (Clojure: a warning, then it)

(ns em4.f1-special-name-test
  (:require [clojure.test :refer [deftest is testing]]
            [em4.f1-lib :as l]
            [em4.f1-user :as u]
            [em4.f1-refer :as r]))

(deftest a-namespace-replaces-a-macro-like-special-name
  (testing "its own macro, bare"
    (is (= [:lib-deftype 'own] l/own))
    (is (= [:lib-extend-type 'String] l/own-ext)))
  (testing "a qualified head, a syntax-quoted head, a referred macro"
    (is (= [:lib-deftype 'qualified] u/qualified))
    (is (= [:lib-deftype 'via-sq] u/via-sq))
    (is (= [:lib-deftype 'referred] r/referred)))
  (testing "a local still shadows the name"
    (is (= [:local 1] l/local-shadow))))

(deftest the-core-forms-are-untouched
  (testing "defrecord and extend-protocol in the replacing namespace"
    (is (= [[:record 1] [:string "s"] 2] l/core-forms)))
  (testing "deftype in a namespace that replaced nothing"
    (is (= 7 u/core-type))))
