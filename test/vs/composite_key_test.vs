(ns composite-key-test
  (:require [clojure.test :refer [deftest is testing]]))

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

;; A key that is only asked for is not kept. MEASURED before (2026-12-24, pair 7f39dc69ba6be0c3): every lookup by a
;; collection registered its key for the run (kmap.vs tkr), as storing it does, so a memo asked for keys it did not hold
;; grew the heap by each of them.
(defn- live [] (reduce + (subvec (js/kr.alloc_class_audit) 0 15)))

(deftest a-key-only-asked-for-is-not-kept
  (let [m (reduce (fn [m i] (assoc m [i :in] i)) {} (range 20))
        ;; round r asks for a thousand keys no round before asked for, made of the numbers 0 to 99: a number inside a
        ;; key is kept once for the run (program_runtime.vs $ncanon), and this counts the keys
        ask (fn [r]
              (dotimes [i 1000]
                (let [a (+ (* 10 r) (quot i 100)) b (rem i 100)]
                  (get m [a b :out]) (get m [a b :out] :none) (contains? m [a b :also-out]) (m [a b :called])
                  (dissoc m [a b :gone]) (find m [a b :found?]))))]
    (dotimes [r 8] (ask r))   ;; the first rounds' one-time blocks: the numbers, the free lists' own
    (let [b0 (live) _ (ask 8) grew (- (live) b0)]
      (is (< grew 200) (str "live blocks grew by " grew " over 6,000 lookups"))))
  (testing "and answers as a stored one does"
    (let [m (reduce (fn [m i] (assoc m [i {:tag :cat :n i}] i)) {} (range 50))]
      (is (= (range 50) (map (fn [i] (get m [i {:tag :cat :n i}])) (range 50))))
      (is (= (range 50) (map (fn [i] (get m (list i {:tag :cat :n i}))) (range 50))))
      (is (= [7 {:tag :cat :n 7}] (key (find m [7 {:tag :cat :n 7}]))))
      (is (= 49 (count (dissoc m [3 {:tag :cat :n 3}]))))
      (is (= 50 (count (dissoc m [3 {:tag :cat :n 4}]))))
      (is (= :none (get m [3 {:tag :cat :n 4}] :none)))
      (is (= 1 (get {{:a 1 :b [2 "x"]} 1} {:b [2 (str "" "x")] :a 1})))
      (is (= 1 (get {#{1 2 3} 1} #{3 2 1})))
      (is (nil? (get {{1 1} 1} #{1})))
      (is (= 1 (get (persistent! (dissoc! (transient {[1 2] 1 [3 4] 2}) [3 4])) [1 2]))))))
