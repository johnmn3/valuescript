;; The source-location table (program-runtime THE SOURCE-LOCATION TABLE; the source-map work, slice 1): where each form
;; a compile reads came from, carried form -> analyzed node -> IR node, by execution of the pipeline the compile verb
;; drives — read (vs.reader/read-string-all), analyze (vs.analyzer/vs-analyze), IR (vs.ir/vs-emit-ir-inner).
;;
;; Recording is the compile verb's (boot.vs turns it on before the read); a program drives it with rt-loc-begin, and
;; until then its reader places nothing. A record reads back as [line col end-line end-col macro file]: lines and
;; columns from 1, the end just past the form's last character, macro the name of the macro whose expansion the form
;; is (nil for a form the reader read), file 1 the compiled source (0 a prelude in front of it).
;;
;; MEASURED before the work (the committed builder 38becb45): the emitter compiled the reader's cursor-loc to nil and
;; its attach-loc to the bare form, __vs-extractLoc answered nil, the analyzed node's `loc` read nil (h.g loc -> nilany),
;; and __vs-srcPosSet / __vs-srcPositions were nil / an empty map: no position survived the read.
(ns source-loc-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.ir :as ir]))

(def src
  (str "(ns t)\n"                      ;; line 1
       "(defn f [x]\n"                 ;; line 2
       "  (+ x 1))\n"                  ;; line 3
       "(when (f 1)\n"                 ;; line 4
       "  (println [1 2]))\n"          ;; line 5
       "^{:line 40 :col 3} (f 2)\n"))  ;; line 6

(defn- forms [s] (an/form-vec (rd/read-string-all s nil)))

(defn- ir-all [fv]                     ;; every form analyzed and lowered, as the compile verb's stages 2 and 3 do
  (loop [i 0 ns (sc/nsc-new nil)]
    (when (< i (count fv))
      (ir/vs-emit-ir-inner (an/vs-analyze (jw/ir-nth fv i) (sc/sc-new) ns nil))
      (recur (inc i) ns))))

(defn- has? [ps rec] (some (fn [p] (= p rec)) ps))

(deftest nothing-recorded-until-a-compile-records
  (testing "a program's reader places no form while no compile records (a linked program's read-string)"
    (let [fv (forms "(+ 1 2)")]
      (is (nil? (rd/rt-loc-of (jw/ir-nth fv 0)))))))

(deftest the-reader-places-collection-forms
  (rd/rt-loc-begin "t.vs")
  (let [fv (forms src)]
    (testing "a form's start, and its end just past its closing paren"
      (is (= [1 1 1 7 nil 1] (rd/rt-loc-of (jw/ir-nth fv 0))))
      (is (= [2 1 3 11 nil 1] (rd/rt-loc-of (jw/ir-nth fv 1))))
      (is (= [4 1 5 19 nil 1] (rd/rt-loc-of (jw/ir-nth fv 2)))))
    (testing "an explicit ^{:line :col} wins over the reader's line and column; the reader's end stays"
      (is (= [40 3 6 25 nil 1] (rd/rt-loc-of (jw/ir-nth fv 3)))))
    (testing "the compiled source's name is the one recording began with"
      (is (= "t.vs" (ir/vs-current-source-file))))))

(deftest the-ir-carries-the-forms-places
  (rd/rt-loc-begin "t.vs")
  (ir-all (forms src))
  (let [ps (ir/vs-get-ir-source-positions)]
    (testing "an IR node takes its form's record"
      (is (has? ps [3 3 3 10 nil 1]))               ;; (+ x 1)
      (is (has? ps [4 7 4 12 nil 1]))               ;; (f 1)
      (is (has? ps [5 3 5 18 nil 1]))               ;; (println [1 2])
      (is (has? ps [5 12 5 17 nil 1])))             ;; [1 2]
    (testing "a macro's expansion is placed at the macro call, the macro named (the breadcrumb)"
      (is (has? ps [2 1 3 11 "defn" 1]))            ;; (defn f …) -> (def f (fn …))
      (is (has? ps [4 1 5 19 "when" 1]))))          ;; (when …) -> (if …)
  (testing "the side table empties"
    (ir/vs-clear-ir-source-positions)
    (is (= [] (ir/vs-get-ir-source-positions)))))
