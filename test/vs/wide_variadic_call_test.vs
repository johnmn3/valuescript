(ns wide-variadic-call-test
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]))

;; sim-fixes-3 F20 (FIXES-sf3-f20.md): a call by name wider than its frame's call-direct slots — u.d0–u.d8, the uni
;; frame's u.d7/u.d8 only when its body asked for them, the multi-arity frame's none past u.d6 — compiles and runs. Its
;; arguments ride ONE vector, the rep a rest parameter receives, and THE LINK resolves the call at its full arity
;; (boot.wat $lk_dspread). Before: the uni and wext frames gapped (`V <form> 0 … vs.jit-wasm/emit-gap`, the whole unit
;; walled); a body the wxc frame took (it builds a collection) called `h.Y` (applyArr), which no template serves — the
;; linked program ran `unreachable` (rc 134) — and a keyword lookup among the arguments made a module wasmtime refuses
;; (`type mismatch: expected i32 but nothing on stack`). With the emitter half alone (bake A, sim-fixes-3) the file
;; walled at run time: `RUN-TRIP form 35 println &9`.

(defn vargs [a & more] [a (count more) (vec more)])          ; a user variadic defn

(def m0 {:a 1 :b 2})

;; the uni frame: calls, keyword lookups and literals among 9 / 13 / 20 arguments
(defn v9 [m x] (vector x (:a m) (:b m) (inc x) (* 2 x) "s" :k nil (count m)))
(defn v13 [m x] (vector x (:a m) (:b m) (inc x) (* 2 x) "s" :k nil (count m) (str x "!") [x] {:k x} (dec x)))
(defn v20 [m x] (vector 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 (:a m) (inc x)))
(defn s9 [m x] (str x "-" (:a m) "-" (:b m) "-" (inc x) "-" (count m)))
(defn s13 [m x] (str x "-" (:a m) "-" (:b m) "-" (inc x) "-" (count m) "-" (* 2 x) "-" "end"))
(defn s20 [m x] (str 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 (:a m) (inc x)))
(defn u9 [m x] (vargs x (:a m) (:b m) (inc x) 5 6 7 8 9))
(defn u13 [m x] (vargs x (:a m) (:b m) (inc x) 5 6 7 8 9 10 11 12 13))
(defn u20 [m x] (vargs x (:a m) (:b m) (inc x) 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20))
(defn p9 [m x] (println "p9" x (:a m) (:b m) (inc x) 6 7 8 9))
(defn p13 [m x] (println "p13" x (:a m) (:b m) (inc x) 6 7 8 9 10 11 12 13))
(defn p20 [m x] (println "p20" x (:a m) (:b m) (inc x) 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20))
(defn l13 [m x] (list x (:a m) (:b m) 4 5 6 7 8 9 10 11 12 13))
(defn c12 [m x] (conj [x] (:a m) (:b m) 4 5 6 7 8 9 10 11 12))            ; conj [coll & xs]: two params
(defn a11 [m x] (assoc {} :a (:a m) :b (:b m) :c x :d 4 :e 5))            ; assoc [m k v & kvs]: four params
(defn cat9 [m x] (concat [x] [(:a m)] [(:b m)] [4] [5] [6] [7] [8] [9]))
(defn mrg9 [m x] (merge {:x x} {:a (:a m)} {:b (:b m)} {:d 4} {:e 5} {:f 6} {:g 7} {:h 8} {:i 9}))

;; FIXES-sf3-f11.md item 9's shape: a let-bound map literal, keyword lookups and calls among 13 arguments
(defn show [label data]
  (let [m {:a 1 :b 2}]
    (println label "| m" m "| data" data "| :a" (:a m) ":b" (:b m) "| inc?" (inc 1) "of?" (inc 2))))

;; eight params, past the uni frame's seven: the def framer's frames — wxc for a body that builds a collection (the
;; frame that called h.Y), and for a wide call without one (the wext frame has no collection ABI to pack with)
(defn w8c [a b c d e f g h] (let [v [a b]] (vector v c d e f g h (:k a) (inc c))))
(defn w8 [a b c d e f g h] (println "w8" a b c d e f g h (inc a)))

;; a multi-arity fn — its frame has no u.d7/u.d8, so a call of seven or eight args spreads too — and a top-level value def
(defn ma ([x] x) ([x y] (vector x y 3 4 5 6 7 8 9 10)))
(defn ma7 ([x] x) ([x y] (vector x y 3 4 5 6 7)))
(defn mw ([x] x) ([x y] (w8c x y 3 4 5 6 7 8)))                           ; an 8-param program fn, spread at 8
(def root13 (vector 1 2 3 4 5 6 7 8 9 10 11 12 13))
;; a value def whose init is a wide call (the uni frame over `(fn [] init)`; before: it gapped, and so did the def framer
;; after it) and a top-level wide call (before: the wxc root frame's h.Y, linked to `LEG!host.spread-apply` — rc 134)
(def rootl9 (list 1 2 3 4 5 6 7 8 (inc 8)))
(println "top-level" 1 2 3 4 5 6 7 8 9)

;; a program fn called by name with nine or more args it has no arity for: the spread's link resolves the call at its
;; full count and throws Clojure's arity error (F18) — a program exception a `try` catches, never a trap or a trip
(defn- one [x] x)
(defn- f4 [a b c d] a)
(defn- m01 ([] 0) ([x] x))
(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))
(defn- arity-msg [thunk]
  (let [e (caught thunk)
        m (if (string? e) e (ex-message e))
        i (when (string? m) (str/index-of m " passed to"))]
    (cond i (subs m 0 (+ i 10)) (some? m) m :else e)))
(defn- wrong [n] (str "Wrong number of args (" n ") passed to"))

;; a core name called by name past the frame's slots at a count Clojure does not have — `subs` is declared 2,3 (core.vs
;; `;;@arity`, F18b) — is the same catchable arity error; a count the declared set holds that nothing serves stays a
;; trip — `bytes` is declared 0+ and served to eight pieces (its prog-- ladder), so nine is an unimplemented call
(defn- trip? [thunk] (vs.core/rt-trip? (vs.core/rt-try-any thunk)))

(deftest wide-vector-calls
  (is (= [5 1 2 6 10 "s" :k nil 2] (v9 m0 5)))
  (is (= [5 1 2 6 10 "s" :k nil 2 "5!" [5] {:k 5} 4] (v13 m0 5)))
  (is (= [1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 1 6] (v20 m0 5)))
  (is (= [[{:k 7} 2] 3 4 5 6 7 8 7 4] (w8c {:k 7} 2 3 4 5 6 7 8)))
  (is (= [1 2 3 4 5 6 7 8 9 10] (ma 1 2)))
  (is (= [1 2 3 4 5 6 7] (ma7 1 2)))
  (is (= [[{:k 7} 2] 3 4 5 6 7 8 7 4] (mw {:k 7} 2)))
  (is (= 13 (count root13)))
  (is (= 13 (nth root13 12)))
  (is (list? rootl9))
  (is (= [1 2 3 4 5 6 7 8 9] (vec rootl9))))

(deftest wide-str-calls
  (is (= "5-1-2-6-2" (s9 m0 5)))
  (is (= "5-1-2-6-2-10-end" (s13 m0 5)))
  (is (= "12345678910111213141516171816" (s20 m0 5))))

(deftest wide-user-variadic-calls
  (is (= [5 8 [1 2 6 5 6 7 8 9]] (u9 m0 5)))
  (is (= [5 12 [1 2 6 5 6 7 8 9 10 11 12 13]] (u13 m0 5)))
  (is (= [5 19 [1 2 6 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20]] (u20 m0 5))))

(deftest wide-println-calls
  (is (nil? (p9 m0 5)))
  (is (nil? (p13 m0 5)))
  (is (nil? (p20 m0 5)))
  (is (nil? (show "F11" {:x 1})))
  (is (nil? (w8 1 2 3 4 5 6 7 8))))

(deftest wide-calls-to-rest-members
  (is (list? (l13 m0 5)))
  (is (= [5 1 2 4 5 6 7 8 9 10 11 12 13] (vec (l13 m0 5))))
  (is (= [5 1 2 4 5 6 7 8 9 10 11 12] (c12 m0 5)))
  (is (= {:a 1 :b 2 :c 5 :d 4 :e 5} (a11 m0 5)))
  (is (= [5 1 2 4 5 6 7 8 9] (vec (cat9 m0 5))))
  (is (= {:x 5 :a 1 :b 2 :d 4 :e 5 :f 6 :g 7 :h 8 :i 9} (mrg9 m0 5))))

(deftest wide-calls-at-a-missing-arity
  (is (= (wrong 9) (arity-msg (fn [] (one 1 2 3 4 5 6 7 8 9)))))
  (is (= (wrong 13) (arity-msg (fn [] (f4 1 2 3 4 5 6 7 8 9 10 11 12 13)))))
  (is (= (wrong 9) (arity-msg (fn [] (m01 1 2 3 4 5 6 7 8 9)))))
  (is (= :after (do (caught (fn [] (one 1 2 3 4 5 6 7 8 9))) :after))))

(deftest wide-core-calls-at-a-missing-arity
  (is (thrown? Exception (subs "abcdef" 1 2 3 4 5 6 7 8 9)))
  (is (= (wrong 10) (arity-msg (fn [] (subs "abcdef" 1 2 3 4 5 6 7 8 9)))))
  (is (not (trip? (fn [] (subs "abcdef" 1 2 3 4 5 6 7 8 9)))))
  (is (trip? (fn [] (bytes "a" "b" "c" "d" "e" "f" "g" "h" "i")))))
