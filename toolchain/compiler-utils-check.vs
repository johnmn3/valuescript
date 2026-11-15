(ns compiler-utils-check
  "compiler-utils-check.vs — vs.compiler-utils read as MEMBERS: run by toolchain/member-check with the kit as the member
   source (`member-check <dir> vs/src/vs/compiler_utils.vs -- vs/toolchain/compiler-utils-check.vs`), every call below
   goes to the kit's member in the linked builder — the builder's core under it, as when a compiler namespace calls it.
   Linked over a builder that already carries the kit (a landing), a plain `vs compile` reads the same members. Prints
   one line a failed check and `COMPILER-UTILS-CHECK: <pass>/<checks>`; exits 1 unless every check passes."
  (:require [vs.compiler-utils :as cu]))

(def results (atom []))

(defn check [what ok]
  (when (not ok) (println "FAIL" what))
  (reset! results (conj (deref results) ok)))

(defn els "a list form's (or a vector form's) elements as a vector: `=` of a vector and a list form is false" [f]
  (mapv (fn [i] (cu/form-nth f i)) (range (cu/form-count f))))

;; dsl-list0 … dsl-list6: each reads back element by element; the form is a dsl-form? (a vector is not)
(let [l1 (cu/dsl-list1 'a)
      l6 (cu/dsl-list6 'wasm/if :- :i32 1 2 (cu/dsl-list1 'wasm/unreachable))]
  (check "dsl-list0: empty" (= 0 (cu/form-count (cu/dsl-list0))))
  (check "dsl-list1: count" (= 1 (cu/form-count l1)))
  (check "dsl-list1: head" (= 'a (cu/form-nth l1 0)))
  (check "dsl-list6: count" (= 6 (cu/form-count l6)))
  (check "dsl-list6: elements" (= ['wasm/if :- :i32 1 2] (subvec (els l6) 0 5)))
  (check "dsl-list6: a nested form" (and (cu/dsl-form? (cu/form-nth l6 5)) (= 'wasm/unreachable (cu/form-nth (cu/form-nth l6 5) 0))))
  (check "dsl-form? of a form" (cu/dsl-form? l6))
  (check "dsl-form? of a vector, a vector form, a symbol, a number"
         (not (or (cu/dsl-form? [1]) (cu/dsl-form? (cu/vec-form [1])) (cu/dsl-form? 'a) (cu/dsl-form? 3))))
  (check "dsl-list2..5" (= [2 3 4 5] [(cu/form-count (cu/dsl-list2 1 2)) (cu/form-count (cu/dsl-list3 1 2 3))
                                      (cu/form-count (cu/dsl-list4 1 2 3 4)) (cu/form-count (cu/dsl-list5 1 2 3 4 5))]))
  (check "dsl-list5: last" (= 5 (cu/form-nth (cu/dsl-list5 1 2 3 4 5) 4)))
  (check "count / nth / first read a list form too" (and (= 6 (count l6)) (= :i32 (nth l6 2)) (= 'wasm/if (first l6))))
  (check "dsl-list prints as a list" (= "(wasm/if :- :i32 1 2 (wasm/unreachable))" (pr-str l6))))

;; dsl-list*: head then the elements of a list form or a vector, any length, the empty one included
(let [l (cu/dsl-list* 'wasm/do (cu/dsl-list3 (cu/dsl-list2 'wasm/drop 1) 2 3))
      w (cu/dsl-list* 'wasm/module (cu/form-range 40 (fn [i] i)))]
  (check "dsl-list*: count" (= 4 (cu/form-count l)))
  (check "dsl-list*: elements" (and (= 'wasm/do (cu/form-nth l 0)) (= 'wasm/drop (cu/form-nth (cu/form-nth l 1) 0)) (= 3 (cu/form-nth l 3))))
  (check "dsl-list* of a vector" (= ['wasm/do 1 2] (els (cu/dsl-list* 'wasm/do [1 2]))))
  (check "dsl-list* of ()" (= 1 (cu/form-count (cu/dsl-list* 'wasm/do (cu/dsl-list0)))))
  (check "dsl-list* past eight" (and (= 41 (cu/form-count w)) (= 39 (cu/form-nth w 40)) (cu/dsl-form? w))))

;; the reads, over a list form, a vector form and a vector
(check "form-nth of a list form" (= 'b (cu/form-nth (cu/dsl-list2 'a 'b) 1)))
(check "form-nth of a vector form" (= 'b (cu/form-nth (cu/vec-form (cu/dsl-list2 'a 'b)) 1)))
(check "form-nth of a vector" (= 'b (cu/form-nth ['a 'b] 1)))
(check "form-count of a vector" (= 3 (cu/form-count [1 2 3])))
(check "form-nth-or inside" (= 'b (cu/form-nth-or (cu/dsl-list2 'a 'b) 1 nil)))
(check "form-nth-or past a list form's end" (nil? (cu/form-nth-or (cu/dsl-list2 'a 'b) 5 nil)))
(check "form-nth-or past a vector's end" (= :d (cu/form-nth-or [1] 3 :d)))

;; the sequences, as list forms
(check "form-range" (= [0 2 4] (els (cu/form-range 3 (fn [i] (* 2 i))))))
(check "form-range over a closure" (let [k 10] (= [10 11] (els (cu/form-range 2 (fn [i] (+ i k)))))))
(check "form-range 0" (= 0 (cu/form-count (cu/form-range 0 (fn [i] i)))))
(check "form-range-from" (= [3 4] (els (cu/form-range-from 3 5 (fn [i] i)))))
(check "form-range-from empty" (= 0 (cu/form-count (cu/form-range-from 5 5 (fn [i] i)))))
(check "form-map" (= ['l0 'l1] (els (cu/form-map (fn [s] (vs.reader-host/sym (str "l" s) nil)) (cu/dsl-list2 0 1)))))
(check "form-map over a vector" (= [2 3] (els (cu/form-map (fn [x] (inc x)) [1 2]))))
(check "form-concat" (= [1 2 3 4] (els (cu/form-concat (cu/dsl-list2 1 2) [3 4]))))
(check "form-concat onto ()" (= [:a] (els (cu/form-concat (cu/dsl-list0) (cu/dsl-list1 :a)))))
(check "form-conj" (= [1 2 3] (els (cu/form-conj (cu/dsl-list2 1 2) 3))))
(check "form-conj of nil" (= [nil] (els (cu/form-conj (cu/dsl-list0) nil))))
(check "form-repeat" (= [:i32 :i32 :i32] (els (cu/form-repeat 3 :i32))))
(check "form-some" (= 20 (cu/form-some (fn [x] (when (> x 1) (* 10 x))) (cu/dsl-list3 1 2 3))))
(check "form-some none" (nil? (cu/form-some (fn [x] (> x 9)) (cu/dsl-list3 1 2 3))))
(check "form-every?" (cu/form-every? (fn [p] (= p :i32)) (cu/dsl-list2 :i32 :i32)))
(check "form-every? false" (not (cu/form-every? (fn [p] (= p :i32)) (cu/dsl-list2 :i32 :f64))))
(check "form-index-of" (= 2 (cu/form-index-of (cu/dsl-list3 'l0 'l1 'l2) 'l2)))
(check "form-index-of a built symbol" (= 1 (cu/form-index-of (cu/dsl-list2 'u/d0 'u/d1) (vs.reader-host/sym "d1" "u"))))
(check "form-index-of none" (= -1 (cu/form-index-of (cu/dsl-list1 'l0) 'l9)))

;; vector forms and the accumulator
(let [v (cu/vec-form (cu/dsl-list3 'l0 :- :i32))]
  (check "vec-form: its elements" (= ['l0 :- :i32] (els v)))
  (check "vec-form? of a vector form" (cu/vec-form? v))
  (check "isVector of a vector form (vector? of one is false in a member, true in a program)" (if (vs.form-runtime/isVector v) true false))
  (check "vec-form? of a vector" (cu/vec-form? [1]))
  (check "vec-form? of a list form is false" (not (cu/vec-form? (cu/dsl-list1 1)))))
(check "acc-vec" (= [1 2] (els (cu/acc-vec (cu/acc+ (cu/acc+ (cu/acc) 1) 2)))))
(check "acc-list" (and (= [1 2] (els (cu/acc-list (cu/acc+ (cu/acc+ (cu/acc) 1) 2)))) (cu/dsl-form? (cu/acc-list (cu/acc)))))

;; pairs
(let [p (cu/pair (cu/dsl-list2 'wasm/i32-load 'l0) 0x7f)]
  (check "pair-form" (= 'wasm/i32-load (cu/form-nth (cu/pair-form p) 0)))
  (check "pair-mt" (= 0x7f (cu/pair-mt p))))

;; fresh-label: distinct, prefix kept
(let [a (cu/fresh-label "L") b (cu/fresh-label "L")]
  (check "fresh-label distinct" (not (= a b)))
  (check "fresh-label is a symbol" (symbol? a))
  (check "fresh-label prefix" (= "L" (subs (name a) 0 1))))

(let [rs (deref results) n (count rs) p (count (filter (fn [x] x) rs))]
  (println (str "COMPILER-UTILS-CHECK: " p "/" n))
  (when (not (= p n)) (throw (ex-info "compiler-utils-check failed" {}))))
