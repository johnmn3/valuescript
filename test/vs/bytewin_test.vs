;; bytewin_test.vs — Landing C (W3): the byte-window rewrites of the kernel
;; bw pass (C1 registry + producers, C2 index-of, C3/R1 phi, C5 = over a
;; window, C6 count door, R2 first-byte compare) and the C8 mixed table.
;;
;; The sites sit in top-level defns (the walk rule of pscr_agg_test): each
;; fixture defn carries one let's bindings in order — a (+ (rt-addr s) 24)
;; intro, a bw-view seed, then the producer/use shapes of W3 DESIGN §5.
;; Every row asserts the fused shape's answer equals the generic spelling's
;; answer over materialised strings — a wrong rewrite fails the row, and
;; the unfused path (any pair without the pass) answers identically.
(ns bytewin-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; ── generic twins over materialised strings ────────────────────────────────
(defn row-of [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-long (subs line (+ i 1)))]))
(defn name-of [line]
  (let [i (str/index-of line ";")] (subs line 0 i)))
(defn count-of [s] (count s))
(defn neg-of [s] (= (first s) \-))
(defn abs-of [s]
  (let [neg (= (first s) \-)
        s2 (if neg (subs s 1) s)]
    (parse-long s2)))
(defn is-oslo [s] (= s "oslo"))

;; ── the window chain: intro + seed + producers + uses in one let ──────────
(defn win-row [s]
  (let [base (+ (vs.core/rt-addr s) 24)
        e (vs.core/rt-strlen s)
        w (vs.core/bw-view s 0 e)
        i (str/index-of w ";")
        n (subs w 0 i)
        t (subs w (+ i 1))]
    [n (parse-long t)]))

(defn win-name [s]
  (let [base (+ (vs.core/rt-addr s) 24)
        e (vs.core/rt-strlen s)
        w (vs.core/bw-view s 0 e)
        i (str/index-of w ";")]
    (subs w 0 i)))

(defn win-count [s]
  (let [base (+ (vs.core/rt-addr s) 24)
        e (vs.core/rt-strlen s)
        w (vs.core/bw-view s 0 e)]
    (count w)))

(defn win-is-oslo [s]
  (let [base (+ (vs.core/rt-addr s) 24)
        e (vs.core/rt-strlen s)
        w (vs.core/bw-view s 0 e)]
    (= w "oslo")))

(defn win-is-oslo-flip [s]
  (let [base (+ (vs.core/rt-addr s) 24)
        e (vs.core/rt-strlen s)
        w (vs.core/bw-view s 0 e)]
    (= "oslo" w)))

(defn win-neg [s]
  (let [base (+ (vs.core/rt-addr s) 24)
        e (vs.core/rt-strlen s)
        w (vs.core/bw-view s 0 e)]
    (= (first w) \-)))

(defn win-abs [s]
  (let [base (+ (vs.core/rt-addr s) 24)
        e (vs.core/rt-strlen s)
        w (vs.core/bw-view s 0 e)
        neg (= (first w) \-)
        w2 (if neg (subs w 1) w)]
    (parse-long w2)))

;; a window narrowed twice, then parsed: the chained producer
(defn win-temp [s]
  (let [base (+ (vs.core/rt-addr s) 24)
        e (vs.core/rt-strlen s)
        w (vs.core/bw-view s 0 e)
        i (str/index-of w ";")
        t (subs w (+ i 1))]
    (parse-long t)))

;; ── §5 rows: each rewrite against its unfused answer ───────────────────────
(deftest window-chain-rows
  (testing "C1/C2/C4: index-of + subs producers + parse over the window"
    (is (= (row-of "oslo;5") (win-row "oslo;5")))
    (is (= ["oslo" 5] (win-row "oslo;5")))
    (is (= ["oslo" -12] (win-row "oslo;-12")))
    (is (= ["bergen" 0] (win-row "bergen;0"))))
  (testing "multibyte under license (i): the needle byte cannot occur inside
            a multi-byte sequence, so byte bounds are char-exact"
    (is (= (row-of "oslø;5") (win-row "oslø;5")))
    (is (= ["oslø" 5] (win-row "oslø;5")))
    (is (= ["tromsø" -3] (win-row "tromsø;-3")))
    (is (= (name-of "oslø;5") (win-name "oslø;5"))))
  (testing "the name as a plain value: the narrowed window materialises"
    (is (= "oslo" (win-name "oslo;5")))
    (is (= (name-of "bergen;3") (win-name "bergen;3"))))
  (testing "R3a: a not-found index through a subs bound throws the NPE class,
            fused (the nil bound reaches the +) or not"
    (is (thrown? NullPointerException (win-row "oslo")))
    (is (thrown? NullPointerException (win-name "oslo")))))

(deftest count-door-rows
  (testing "C6: count under the door — small leaves take the char arm,
            multibyte answers char count, long ASCII answers the value"
    (is (= 4 (win-count "oslo")))
    (is (= (count-of "oslø") (win-count "oslø")))
    (is (= 4 (win-count "oslø")))
    (is (= 0 (win-count "")))
    (let [big (apply str (repeat 11000 "x"))]
      (is (= 11000 (win-count big)))
      (is (= (count-of big) (win-count big))))))

(deftest eq-rows
  (testing "C5: = over a window against a string literal, both sides"
    (is (= true (win-is-oslo "oslo")))
    (is (= true (win-is-oslo-flip "oslo")))
    (is (= false (win-is-oslo "osla")))
    (is (= false (win-is-oslo "oslo!")))
    (is (= (is-oslo "oslø") (win-is-oslo "oslø")))
    (is (= false (win-is-oslo "oslø")))))

(deftest first-byte-rows
  (testing "R2: (= (first w) \\-) is a byte compare at ws; empty is false"
    (is (= true (win-neg "-5")))
    (is (= false (win-neg "5")))
    (is (= false (win-neg "")))
    (is (= (neg-of "-42") (win-neg "-42")))))

(deftest phi-rows
  (testing "R1/C3: the sign window — (if neg (subs w 1) w) is a window"
    (is (= 42 (win-abs "-42")))
    (is (= 42 (win-abs "42")))
    (is (= (abs-of "-42") (win-abs "-42")))
    (is (= (abs-of "7") (win-abs "7")))
    (is (= nil (win-abs "-4ø")))
    (is (= (abs-of "-4ø") (win-abs "-4ø")))))

(deftest chained-producer-rows
  (testing "the temp field alone, ASCII and multibyte"
    (is (= 5 (win-temp "oslo;5")))
    (is (= -3 (win-temp "tromsø;-3")))
    (is (= (parse-long (subs "oslo;5" 5)) (win-temp "oslo;5")))))

;; ── §8: the mixed table — one station keyed by window and by string ───────
(deftest mixed-table-one-entry
  (let [tab (vs.ThreadUnsafePscr/open! 16908544 0 4 [0 0 0 0 0 0 1 1])]
    (try
      (is (not= 0 tab) "the frame claims")
      ;; the window row first: "oslo" is bytes [2, 6) of "xxosloyy"
      (is (= 0 (vs.ThreadUnsafePscr/add-row-w! tab "xxosloyy" 2 6 5 5 5 1))
          "the window row lands")
      (is (= 1 (vs.ThreadUnsafePscr/win-rows)) "the C8 counter read the landing")
      ;; the same key by its materialised string must find the same entry
      (is (not= :miss (vs.ThreadUnsafePscr/probe-and-update! tab "oslo" 9))
          "the string probe finds the window-keyed entry")
      (is (= 1 (count (vs.ThreadUnsafePscr/promote tab)))
          "one entry for the station, keyed once by window and once by string")
      (finally (vs.ThreadUnsafePscr/close! tab))))
  (let [tab (vs.ThreadUnsafePscr/open! 16908544 0 4 [0 0 0 0 0 0 1 1])]
    (try
      ;; and the other order: string first, then the window over its bytes
      (is (= 0 (vs.ThreadUnsafePscr/add-row! tab "oslo" 5 5 5 1)))
      (is (= 0 (vs.ThreadUnsafePscr/add-row-w! tab "xxosloyy" 2 6 9 9 9 1)))
      (is (= 1 (count (vs.ThreadUnsafePscr/promote tab)))
          "the window row merges into the string-keyed entry")
      (finally (vs.ThreadUnsafePscr/close! tab)))))
