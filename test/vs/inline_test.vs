(ns inline-test
  (:require [clojure.test :refer [deftest is testing]]))

;; FIXES-d1.md unit b. The stage-4 pre-pass inlines a call to a small defn of the same namespace (program-runtime.wat
;; THE INLINER): the body is copied into the caller with its locals renumbered, each param let-bound to its arg (a
;; literal or local arg substituted outright). Every assertion here holds called or inlined; they pin what an inliner
;; must keep: the args' evaluation order and effects, shadowing, recursion left a call, and
;; the loop typing a long recur feed chain needs once helper results are numbers in the caller's frame.
;; (This file also pinned "the first def of a name": `(defn first-def [] 1) (defn uses-first [] (first-def)) (defn first-def [] 2)`
;; answered 1 and 1. Clojure answers 2 and 2 — a later def REPLACES the earlier one for every call after it — and the inliner
;; keys a body by a name's FIRST def only because the link did; L12 round 6 retired that pin (a redefined name is never inlined
;; now): the Clojure rows are test-xfail/jit-backend/redef_test.vs, JVM-measured.)

;; 32-bit wrapping add and rotate over a user namespace's longs: Clojure's arithmetic and bit ops are 64-bit (UP1 A2),
;; so the helpers mask and fold to the int range themselves, as Clojure's own SHA-256 code must (every value below is
;; the one Clojure computes — MEASURED with babashka; the language's namespaces keep the 32-bit words the inline ops
;; give, which the first shape of these helpers leaned on)
(defn add32 [a b]
  (let [s (+ a b)]
    (cond (>= s 2147483648) (- s 4294967296)
          (< s -2147483648) (+ s 4294967296)
          :else s)))
(defn rotr [x k]
  (add32 (bit-and (bit-or (unsigned-bit-shift-right (bit-and x 4294967295) k) (bit-shift-left x (- 32 k))) 4294967295) 0))
(defn sq [x] (* x x))
(defn twice-sq [x] (+ (sq x) (sq x)))
(defn pick [a b c] (if (pos? a) b c))
(defn shadow [x] (let [x (+ x 1)] (let [x (* x 10)] x)))
(defn ignore-arg [x] 7)
(defn nested-let [a] (let [b (inc a) c (let [a (* b 2)] (+ a b))] (+ a b c)))
(defn str-helper [s i] (.charCodeAt s i))
(defn hex-digit [d] (.charAt "0123456789abcdef" d))
(defn byte-at [s n i] (if (< i n) (.charCodeAt s i) 128))
(defn coll-helper [v] [(first v) (count v) {:k (last v)}])
(defn countdown [n] (if (<= n 0) 0 (+ 1 (countdown (dec n)))))

(def effects (atom []))
(defn note! [x] (swap! effects conj x) x)

(deftest helper-values
  (is (= -2147483648 (add32 2147483647 1)))
  (is (= 0 (add32 -1 1)))
  (is (= 2147483647 (add32 -2147483648 -1)))
  (is (= 11 (add32 5 6)))
  (is (= 2 (rotr 1 31)))
  (is (= 1 (rotr 2 1)))
  (is (= 1116352408 (rotr (rotr 1116352408 7) 25)))
  (is (= 25 (sq 5)))
  (is (= 50 (twice-sq 5)))
  (is (= :b (pick 1 :b :c)))
  (is (= :c (pick -1 :b :c)))
  (is (= 60 (shadow 5)))
  (is (= 7 (ignore-arg 99)))
  (is (= 24 (nested-let 4)))
  (is (= 98 (str-helper "abc" 1)))
  (is (= \a (hex-digit 10)))                       ;; a String's .charAt is a char (UP1 A1)
  (is (= "0f" (str (hex-digit 0) (hex-digit 15))))
  (is (= [97 128] [(byte-at "ab" 2 0) (byte-at "ab" 2 2)]))
  (is (= [1 3 {:k 3}] (coll-helper [1 2 3]))))

(deftest args-evaluate-once-in-order
  (reset! effects [])
  (is (= 7 (add32 (note! 3) (note! 4))))
  (is (= [3 4] @effects))
  (reset! effects [])
  (is (= 18 (twice-sq (note! 3))))
  (is (= [3] @effects))
  (reset! effects [])
  (is (= 7 (ignore-arg (note! :x))))
  (is (= [:x] @effects))
  (reset! effects [])
  (is (= :b (pick (note! 1) (note! :b) (note! :c))))
  (is (= [1 :b :c] @effects)))

(deftest locals-and-literals-substituted
  (let [a 2147483647 b 1 k 31]
    (is (= -2147483648 (add32 a b)))
    (is (= 2 (rotr b k)))
    (is (= 16 (sq (sq (- a 2147483645)))))))

(deftest recursion-left-a-call
  (is (= 5 (countdown 5))))

;; the SHA-256 shape: a sixteen-word window shifted by one each step, fed by inlined helpers — its loop typing must
;; reach its fixed point (sixteen passes along w0 <- w1 <- … <- w15 <- nw)
(defn window-sum [n]
  (loop [i 0
         w0 0 w1 0 w2 0 w3 0 w4 0 w5 0 w6 0 w7 0 w8 0 w9 0 w10 0 w11 0 w12 0 w13 0 w14 0 w15 0]
    (if (< i n)
      (let [nw (add32 (add32 w0 (rotr w1 7)) (add32 w9 (rotr w14 17)))]
        (recur (inc i) w1 w2 w3 w4 w5 w6 w7 w8 w9 w10 w11 w12 w13 w14 w15 (add32 nw (+ i 1))))
      [w0 w7 w15])))

(deftest long-feed-chain
  (is (= [0 0 1] (window-sum 1)))
  (is (= [0 1 1342431244] (window-sum 9)))
  (let [r (window-sum 100)]
    (is (= 3 (count r)))
    (is (every? integer? r))
    (is (every? (fn [x] (and (>= x -2147483648) (<= x 2147483647))) r))))

;; a rest-param defn is never a template: premark relinks `(defn f [a & xs] …)` as a fixed fn of [a xs] before the
;; inliner runs, and the call's trailing args are packed into xs only afterwards — so a call with exactly ONE rest arg
;; matched the relinked arity and was inlined with xs bound to the bare arg (MEASURED on fa268d80: `(rest-of 1 "no")`
;; inside a defn answered "no", (count xs) 2 — the nREPL server's `(done … "no-info")` statuses went out as characters)
(defn- rest-of [a & xs] xs)
(defn- rest-vec [a & xs] (vector a xs))
(defn- rest-done [send conn & statuses] (send conn (vec (concat statuses ["done"]))))
(defn one-rest [a] (rest-of a "no"))
(defn one-rest-vec [a] (rest-vec a "no"))
(defn one-rest-count [a] (count (rest-of a "no")))
(defn statuses-of [s] (rest-done (fn [c m] m) 1 s))

(deftest rest-params-are-packed
  (is (= '("no") (one-rest 1)) "one rest arg is a one-element seq")
  (is (= [1 '("no")] (one-rest-vec 1)))
  (is (= 1 (one-rest-count 1)))
  (is (= ["no-info" "done"] (statuses-of "no-info")))
  (is (= '("a" "b") (rest-of 0 "a" "b")) "two rest args")
  (is (nil? (rest-of 0)) "none: nil"))
