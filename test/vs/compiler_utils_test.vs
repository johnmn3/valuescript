;; vs.compiler-utils — the sequence kit a compiler namespace builds with (vs/docs/compiler-members.md): each function
;; answers what the core function it stands for answers, as a list form. Compiled in front of this file as program code
;; until a landing carries the namespace in the builder; then every call below reaches the kit's MEMBER — the same body a
;; compiler namespace calls, on the builder's core. toolchain/compiler-utils-check.vs reads the members before a landing
;; (toolchain/member-check).
(ns compiler-utils-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.compiler-utils :as cu]))

(defn- els "a list form's (or a vector form's) elements as a vector: `=` of a vector and a list form is false" [f]
  (mapv (fn [i] (cu/form-nth f i)) (range (cu/form-count f))))

(deftest dsl-lists
  (testing "dsl-list1 … dsl-list6: a list form, read back by count / nth / first and by form-nth / form-count"
    (let [l (cu/dsl-list6 'wasm/if :- :i32 1 2 (cu/dsl-list1 'wasm/unreachable))]
      (is (= 6 (count l)))
      (is (= 6 (cu/form-count l)))
      (is (= 'wasm/if (first l)))
      (is (= :i32 (nth l 2)))
      (is (= :i32 (cu/form-nth l 2)))
      (is (= 'wasm/unreachable (cu/form-nth (cu/form-nth l 5) 0)))
      (is (= "(wasm/if :- :i32 1 2 (wasm/unreachable))" (pr-str l)))))
  (testing "every width"
    (is (= [0 1 2 3 4 5] [(cu/form-count (cu/dsl-list0)) (cu/form-count (cu/dsl-list1 1)) (cu/form-count (cu/dsl-list2 1 2))
                          (cu/form-count (cu/dsl-list3 1 2 3)) (cu/form-count (cu/dsl-list4 1 2 3 4))
                          (cu/form-count (cu/dsl-list5 1 2 3 4 5))])))
  (testing "dsl-list*: head, then the elements of a list form or a vector, any width"
    (let [w (cu/dsl-list* 'wasm/module (cu/form-range 40 (fn [i] i)))]
      (is (= 41 (cu/form-count w)))
      (is (= 39 (cu/form-nth w 40))))
    (is (= ['wasm/do 1 2] (els (cu/dsl-list* 'wasm/do [1 2]))))
    (is (= 1 (cu/form-count (cu/dsl-list* 'wasm/do (cu/dsl-list0))))))
  (testing "dsl-form?: a list form, not a vector, a vector form, a symbol or a number"
    (is (cu/dsl-form? (cu/dsl-list2 'a 1)))
    (is (not (cu/dsl-form? [1])))
    (is (not (cu/dsl-form? (cu/vec-form (cu/dsl-list1 1)))))
    (is (not (cu/dsl-form? 'a)))
    (is (not (cu/dsl-form? 3)))))

(deftest reads
  (testing "form-nth / form-count read a list form, a vector form and a vector alike"
    (is (= 'b (cu/form-nth (cu/dsl-list2 'a 'b) 1)))
    (is (= 'b (cu/form-nth (cu/vec-form (cu/dsl-list2 'a 'b)) 1)))
    (is (= 'b (cu/form-nth ['a 'b] 1)))
    (is (= 3 (cu/form-count [1 2 3]))))
  (testing "form-nth-or: past the end the default (nth with a nil default throws past a list form's end)"
    (is (= 'b (cu/form-nth-or (cu/dsl-list2 'a 'b) 1 nil)))
    (is (nil? (cu/form-nth-or (cu/dsl-list2 'a 'b) 5 nil)))
    (is (= :d (cu/form-nth-or [1] 3 :d)))))

(deftest sequences
  (is (= [0 2 4] (els (cu/form-range 3 (fn [i] (* 2 i))))))
  (is (= [] (els (cu/form-range 0 (fn [i] i)))))
  (is (= [3 4] (els (cu/form-range-from 3 5 (fn [i] i)))))
  (is (= [2 3] (els (cu/form-map inc [1 2]))))
  (is (= [2 3] (els (cu/form-map inc (cu/dsl-list2 1 2)))))
  (is (= [1 2 3 4] (els (cu/form-concat (cu/dsl-list2 1 2) [3 4]))))
  (is (= [1 2 3] (els (cu/form-conj (cu/dsl-list2 1 2) 3))))
  (is (= [nil] (els (cu/form-conj (cu/dsl-list0) nil))))
  (is (= [:i32 :i32] (els (cu/form-repeat 2 :i32))))
  (is (= 20 (cu/form-some (fn [x] (when (> x 1) (* 10 x))) (cu/dsl-list3 1 2 3))))
  (is (nil? (cu/form-some (fn [x] (> x 9)) (cu/dsl-list2 1 2))))
  (is (cu/form-every? (fn [p] (= p :i32)) (cu/dsl-list2 :i32 :i32)))
  (is (not (cu/form-every? (fn [p] (= p :i32)) [:i32 :f64])))
  (is (= 2 (cu/form-index-of (cu/dsl-list3 'l0 'l1 'l2) 'l2)))
  (is (= -1 (cu/form-index-of (cu/dsl-list1 'l0) 'l9))))

(deftest vector-forms
  (testing "a vector form: vec-form? true (`vector?` of one is false in a member, true in a program); its elements read by form-nth"
    (let [v (cu/vec-form (cu/dsl-list3 'l0 :- :i32))]
      (is (cu/vec-form? v))
      (is (vs.form-runtime/isVector v))
      (is (= ['l0 :- :i32] (els v)))))
  (testing "built on the accumulator"
    (is (= [1 2] (els (cu/acc-vec (cu/acc+ (cu/acc+ (cu/acc) 1) 2)))))
    (is (= [1 2] (els (cu/acc-list (cu/acc+ (cu/acc+ (cu/acc) 1) 2))))))
  (testing "vec-form? of a vector is true, of a list form false"
    (is (cu/vec-form? [1]))
    (is (not (cu/vec-form? (cu/dsl-list1 1))))))

(deftest pairs
  (let [p (cu/pair (cu/dsl-list2 'wasm/i32-load 'l0) 0x7f)]
    (is (= 'wasm/i32-load (cu/form-nth (cu/pair-form p) 0)))
    (is (= 0x7f (cu/pair-mt p)))))

(deftest labels
  (let [a (cu/fresh-label "L") b (cu/fresh-label "L")]
    (is (symbol? a))
    (is (not (= a b)))
    (is (= "L" (subs (name a) 0 1)))))
