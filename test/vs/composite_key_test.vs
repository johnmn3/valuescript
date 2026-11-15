(ns composite-key-test
  (:require [clojure.test :refer [deftest is]]))

;; sim-fixes-2 F13 (FIXES-dfound.md): a map or set keyed by a collection holding a string the program BUILT meets
;; an equal key. The kernel keys a collection by its content SHA, which folds a string leaf by its slab offset; a
;; built string is not the interned leaf, so `(get (assoc {} [(str "a" "b")] 1) ["ab"])` answered nil while `=` said
;; the keys were equal. The program runtime now keys the collection with its strings interned.

(defn built [] (str "a" "b"))

(deftest a-key-holding-a-built-string-meets-an-equal-key
  (let [m (assoc {} [(built)] 1)]
    (is (= 1 (get m ["ab"]))) (is (= 1 (get m [(built)]))) (is (= 1 (get m [(subs "xaby" 1 3)]))))
  (is (= 1 (get {["ab"] 1} [(built)])))
  (is (= 1 (get {["ab"] 1} (vec (list "ab")))))
  (is (= 2 (get {[:a] 2} [(keyword "a")])))
  (is (= 3 (get {{:a "ab"} 3} {:a (built)})))
  (is (= 4 (get {(list "ab") 4} (list (built)))))
  (is (= 5 (get {[["ab"] 1] 5} [[(built)] 1]))))

;; Unit KR (2026-10-07): a REGEX compares by IDENTITY — `(= #"a+" #"a+")` is false, as two Clojure Patterns are — so
;; a key or set member holding one meets only a key holding THAT regex object, and keyed lookup agrees with `=`. The
;; kernel images a regex child by reference (eve.vs _slot_image tier 4). Unit KD's content tier for flat-bytes values
;; (2026-10-07) imaged it by its pattern instead: over a builder baked from that kernel the lookups below answered
;; :hit / true / 1 while `=` still said false. (`(is (false? (= …)))`, not `(is (not= …))`: the builder's emitter gaps
;; `is` over `not=` with a regex literal argument — `V <form> 0 … vs.jit-wasm/emit-gap`.)
(deftest a-key-holding-a-regex-meets-only-that-regex
  (is (false? (= #"a+" #"a+")))
  (is (false? (= [#"a+"] [#"a+"])))
  (is (false? (= {:r #"a+"} {:r #"a+"})))
  (is (nil? (get {[#"a+"] :hit} [#"a+"])))
  (is (nil? (get {{:r #"a+"} :hit} {:r #"a+"})))
  (is (not (contains? #{[#"a+"]} [#"a+"])))
  (is (= 2 (count (distinct [[#"a+"] [#"a+"]]))))
  (is (= 2 (count (conj #{[#"a+"]} [#"a+"]))))
  (let [r #"a+"]
    (is (= [r] [r]))
    (is (= :hit (get {[r] :hit} [r])))
    (is (= :hit (get {{:r r} :hit} {:r r})))
    (is (contains? #{[r]} [r]))
    (is (= 1 (count (distinct [[r] [r]]))))))

(deftest sets-and-the-core-fns-over-them
  (is (contains? (conj #{} [(built)]) ["ab"]))
  (is (= 1 (count (conj #{["ab"]} [(built)]))))
  (is (= {["ab"] 2} (frequencies [[(built)] ["ab"]])))
  (is (= 1 (count (distinct [[(built)] ["ab"]]))))
  (is (= [["ab"]] (keys (assoc {} [(built)] 1)))))
