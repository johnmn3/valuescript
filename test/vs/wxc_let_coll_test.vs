(ns wxc-let-coll-test
  (:require [clojure.test :refer [deftest is]]))

;; Defect sweep F20b (FIXES-sf3-f20.md §F20b): a collection literal bound by a `let` in the host-call frame — the def
;; framer's wxc frame, which every defn of eight params whose body builds a collection takes — reads back as its value.
;; jit_wasm.vs w5-value-mt typed the literal i32 there (its offset arm was the uni frame's only), while w5-emit-vector /
;; -map / -set emit the root as a host offset: the let's init was unboxed (`r.u`, an @+16 load of the root) and every
;; use re-boxed as an INT (`r.bi`). MEASURED on the committed builder (main f6ff748f, 12:35 PM ET): `(w8h 1 2 3 4 5 6 7
;; 8)` answered `[22273888 3]`; the count, 4-element, nested-let and if shapes trapped or answered numbers; the loop
;; `[22276384 22278880 22282208]`. A map and a set happened to survive the round trip; the uni frame (2 params) and a
;; let-bound call result were right. Every call below is in a deftest's fn, never a defn, so THE INLINER (program-
;; runtime.wat) does not copy the body into a uni frame: the wxc module itself runs.

(defn w8h [a b c d e f g h] (let [v [a b]] (vector v c)))
(defn w8cnt [a b c d e f g h] (let [v [a b c]] (count v)))
(defn w8v4 [a b c d e f g h] (let [v [a b c d]] [v (count v) (nth v 3)]))
(defn w8ops [a b c d e f g h] (let [v [a b]] [(first v) (nth v 1) (conj v c) (= v [1 2]) (vector? v)]))
(defn w8nest [a b c d e f g h] (let [v [a b] w (let [u [c v]] u)] [w (count w)]))
(defn w8loop [a b c d e f g h] (loop [i 0 acc []] (if (< i 3) (let [p [i a]] (recur (inc i) (conj acc p))) acc)))
(defn w8if [a b c d e f g h] (let [v (if (= a 1) [a b] [c d])] (vector v c)))
(defn w8ret [a b c d e f g h] (let [v [a b]] v))
(defn w8map [a b c d e f g h] (let [m {:x a :y b}] [m (:x m) (count m)]))
(defn w8set [a b c d e f g h] (let [s #{1 2 3}] [(count s) (contains? s 2)]))
;; defect sweep 2: a set literal in the 8-param frame is a SET — it was built as the region frames' map of dummy values
;; (`#{1 2}` read `{2 0, 1 0}`, `set?` false, `map?` true; count / contains? could not tell), and a set of params gapped
(defn w8setv [a b c d e f g h] (let [s #{1 2}] [s (set? s) (map? s)]))
(defn w8setp [a b c d e f g h] (let [s #{c d}] [s (count s) (contains? s 4) (contains? s 1)]))
(defn w8setlit [a b c d e f g h] [#{a b} (set? #{a b}) (conj #{a} c) (disj #{a b c} b)])
(defn w8setmix [a b c d e f g h] (let [m {:x a} s #{1 2} v [s m]] [(set? (first v)) (map? (second v)) v]))
(defn w8setnest [a b c d e f g h] [{:k #{1}} [#{a}]])
;; a map whose key is not a string / keyword / int literal (a param, a call) gapped the literal in this frame
(defn w8mapk [a b c d e f g h] (let [m {a b c d}] [m (get m 1) (get m 3) (count m)]))
(defn w8mapmix [a b c d e f g h] {:k a b #{c} (inc d) [e]})
(defn- sum2 [v] (+ (first v) (second v)))
(defn w8pass [a b c d e f g h] (let [v [a b]] (sum2 v)))

;; the host-call frame without a collection literal: a let-bound call result — the wext frame, and the wxc frame a
;; wide call takes (F20's spread) — and a literal beside a wide call (wxc, both)
(defn w8call [a b c d e f g h] (let [v (vector a b)] (vector v c)))
(defn w8sp [a b c d e f g h] (let [v (vector a b)] (vector v c d e f g h a b)))
(defn w8lsp [a b c d e f g h] (let [v [a b]] (vector v c d e f g h a b)))

;; the uni frame (two params), right before and after
(defn u2 [a b] (let [v [a b]] (vector v 1)))

(deftest let-bound-vector-in-the-8-param-frame
  (is (= [[1 2] 3] (w8h 1 2 3 4 5 6 7 8)))
  (is (= 3 (w8cnt 1 2 3 4 5 6 7 8)))
  (is (= [[1 2 3 4] 4 4] (w8v4 1 2 3 4 5 6 7 8)))
  (is (= [1 2 [1 2 3] true true] (w8ops 1 2 3 4 5 6 7 8)))
  (is (= [[3 [1 2]] 2] (w8nest 1 2 3 4 5 6 7 8)))
  (is (= [[0 1] [1 1] [2 1]] (w8loop 1 2 3 4 5 6 7 8)))
  (is (= [[1 2] 3] (w8if 1 2 3 4 5 6 7 8)))
  (is (= [[3 4] 3] (w8if 9 2 3 4 5 6 7 8)))
  (is (= [1 2] (w8ret 1 2 3 4 5 6 7 8)))
  (is (= 3 (w8pass 1 2 3 4 5 6 7 8))))

(deftest let-bound-map-and-set-in-the-8-param-frame
  (is (= [{:x 1 :y 2} 1 2] (w8map 1 2 3 4 5 6 7 8)))
  (is (= [3 true] (w8set 1 2 3 4 5 6 7 8)))
  (is (= [#{1 2} true false] (w8setv 1 2 3 4 5 6 7 8)))
  (is (= (pr-str #{1 2}) (pr-str (first (w8setv 1 2 3 4 5 6 7 8)))))   ;; printed as the set it is (in hash order)
  (is (= [#{3 4} 2 true false] (w8setp 1 2 3 4 5 6 7 8)))
  (is (= [#{1 2} true #{1 3} #{1 3}] (w8setlit 1 2 3 4 5 6 7 8)))
  (is (= [true true [#{1 2} {:x 1}]] (w8setmix 1 2 3 4 5 6 7 8)))
  (is (= [{:k #{1}} [#{1}]] (w8setnest 1 2 3 4 5 6 7 8)))
  (is (= [{1 2 3 4} 2 4 2] (w8mapk 1 2 3 4 5 6 7 8)))
  (is (= {:k 1 2 #{3} 5 [5]} (w8mapmix 1 2 3 4 5 6 7 8))))

(deftest host-frame-with-and-without-a-literal
  (is (= [[1 2] 3] (w8call 1 2 3 4 5 6 7 8)))
  (is (= [[1 2] 3 4 5 6 7 8 1 2] (w8sp 1 2 3 4 5 6 7 8)))
  (is (= [[1 2] 3 4 5 6 7 8 1 2] (w8lsp 1 2 3 4 5 6 7 8))))

(deftest the-uni-frame
  (is (= [[1 2] 1] (u2 1 2))))
