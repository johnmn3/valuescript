;; text_cursor_test.vs — P text cursor (2026-12-07): a loop that reads a text by index through `.charAt`, the char
;; compared with a char literal or taken as its code, reads the text's bytes where they lie while the text is one
;; pure-ASCII string leaf (analyzer.vs tc-loop-site; the kernel's rt-text-ascii-base is the proof, read once before the
;; loop). Every answer is the loop as written: a text that is not ASCII, a value led by 0x01, an index outside the text
;; and every loop that names its text any other way run as written. Each expectation is the JVM's.
(ns text-cursor-test
  (:require [clojure.test :refer [deftest is]]))

;; ── the served shapes ───────────────────────────────────────────────────────────────────────────────────────────
(defn scan-row [n s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s (rem i 1000)) \a) (inc acc) acc)) acc)))
(defn scan-eq [^String s c] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) c) (inc acc) acc)) acc)))
(defn scan-a [^String s] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) \a) (inc acc) acc)) acc)))
(defn scan-a-rev [^String s] (loop [i 0 acc 0] (if (< i (.length s)) (recur (inc i) (if (= \a (.charAt s i)) (inc acc) acc)) acc)))
(defn sum-int [^String s] (loop [i 0 acc 0] (if (< i (.length s)) (recur (inc i) (+ acc (int (.charAt s i)))) acc)))
(defn sum-long [^String s] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (+ acc (long (.charAt s i)))) acc)))
(defn scan-e-acute [^String s] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) \é) (inc acc) acc)) acc)))
(defn scan-let [^String s] (loop [i 0 acc 0] (if (< i (count s)) (let [hit (= \b (.charAt s i))] (recur (inc i) (if hit (+ acc i) acc))) acc)))
(defn scan-cond [^String s]
  (loop [i 0 acc 0]
    (cond (>= i (count s)) acc
          (and (= (.charAt s i) \a) (even? i)) (recur (inc i) (inc acc))
          :else (recur (inc i) acc))))
(defn scan-when [^String s] (let [out (atom [])] (loop [i 0] (when (< i (count s)) (when (= (.charAt s i) \a) (swap! out conj i)) (recur (inc i)))) @out))
(defn scan-nested [^String s k]
  (loop [r 0 acc 0]
    (if (< r k)
      (recur (inc r) (loop [i 0 a acc] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) \a) (inc a) a)) a)))
      acc)))
(defn scan-once [^String s c] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (if (= (.charAt s (do (swap! c inc) i)) \a) (inc acc) acc)) acc)))
(defn scan-mixed [^String s] (loop [i 0 out ""] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) \a) (str out (.charAt s i) "!") out)) out)))
(defn scan-two-level [^String s] (loop [i 0 acc 0] (if (< i 3) (recur (inc i) (if (= (.charAt s (int (.charAt s i))) \a) (inc acc) acc)) acc)))
(defn at-eq [^String s k] (loop [i 0 r false] (if (< i 1) (recur (inc i) (= (.charAt s k) \a)) r)))
(defn at-code [^String s k] (loop [i 0 r 0] (if (< i 1) (recur (inc i) (int (.charAt s k))) r)))
(defn last-code [^String s] (loop [i 0 r 0] (if (< i 1) (recur (inc i) (int (.charAt s (dec (count s))))) r)))

;; ── the loops left as written ───────────────────────────────────────────────────────────────────────────────────
(defn other-first [^String s] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) (first s)) (inc acc) acc)) acc)))
(defn other-passed [^String s] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) \a) (+ acc (count (str s))) acc)) acc)))
(defn other-case [^String s] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (+ acc (case (.charAt s i) \a 1 \b 2 0))) acc)))
(defn other-thread [^String s] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (if (-> (.charAt s i) (= \a)) (inc acc) acc)) acc)))
(defn other-fn [^String s] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (if ((fn [j] (= (.charAt s j) \a)) i) (inc acc) acc)) acc)))
(defn other-rebound [^String s] (loop [i 0 acc 0] (if (< i 3) (let [s "zzz"] (recur (inc i) (if (= (.charAt s i) \z) (inc acc) acc))) acc)))
(defn other-loop-binds [^String s0] (loop [i 0 s s0 acc 0] (if (< i (count s)) (recur (inc i) s (if (= (.charAt ^String s i) \a) (inc acc) acc)) acc)))
(defn local-eq [^String s] (let [= (fn [a b] false)] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) \a) (inc acc) acc)) acc))))
(defn local-int [^String s] (let [int (fn [c] 1)] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (+ acc (int (.charAt s i)))) acc))))
(defn local-count [^String s] (let [count (fn [x] 2)] (loop [i 0 acc 0] (if (< i (count s)) (recur (inc i) (if (= (.charAt s i) \a) (inc acc) acc)) acc))))
(defn inner-binds-eq [^String s] (loop [i 0 acc 0] (if (< i (count s)) (let [= (fn [a b] true)] (recur (inc i) (if (= (.charAt s i) \a) (inc acc) acc))) acc)))

;; ── the texts ───────────────────────────────────────────────────────────────────────────────────────────────────
(def small "abracadabra")                                          ;; 11 bytes
(def row-text (apply str (repeat 100 "abcdefghij")))               ;; 1,000 bytes, the scoreboard row's size
(def big-ascii (apply str (repeat 2000 "abcdefgh\n")))             ;; 18,000 bytes: past the largest bitmap class
(def small-multi "héllo wörld, ça va — aéa")                       ;; not ASCII
(def big-multi (apply str (repeat 3000 "aééa\n")))                 ;; 21,000 bytes of mixed text
(def astral "a😀b")                                                ;; a surrogate pair between two ASCII chars
(def led-by-one (str (char 1) "aXa"))                              ;; a leaf whose first byte is 0x01

(defn ref-count [s c] (count (filter (fn [x] (= x c)) (seq s))))
(defn ref-sum [s] (reduce + 0 (map int (seq s))))

(deftest ascii-texts-read-on-the-cursor
  (is (= 5 (scan-a small)))
  (is (= 5 (scan-a-rev small)))
  (is (= (ref-count small \a) (scan-eq small \a)))
  (is (= 2 (scan-eq small \b)))
  (is (= 0 (scan-eq small \z)))
  (is (= (ref-sum small) (sum-int small)))
  (is (= (ref-sum small) (sum-long small)))
  (is (= 1108 (sum-int small)))
  (is (= 100 (scan-a row-text)))
  (is (= 10000 (scan-row 100000 row-text)) "the scoreboard row's own shape and count")
  (is (= 10 (scan-row 100 row-text)))
  (is (= 0 (scan-row 0 row-text)))
  (is (= 2000 (scan-a big-ascii)))
  (is (= 2000 (scan-eq big-ascii \newline)))
  (is (= (ref-sum big-ascii) (sum-int big-ascii)))
  (is (= 0 (scan-e-acute small)) "a char past ASCII is never a byte of an ASCII text")
  (is (= 0 (scan-e-acute big-ascii)))
  (is (= 0 (scan-a "")))
  (is (= 0 (sum-int ""))))

(deftest the-loop-s-other-shapes
  (is (= (+ 1 8) (scan-let small)) "b sits at 1 and 8")
  (is (= 2 (scan-cond small)) "a at 0, 3, 5, 7, 10: the even ones are 0 and 10")
  (is (= [0 3 5 7 10] (scan-when small)))
  (is (= 15 (scan-nested small 3)))
  (is (= 0 (scan-nested small 0)))
  (is (= "a!a!a!a!a!" (scan-mixed small)))
  (is (= 97 (last-code small)))
  (is (= 10 (last-code big-ascii)))
  (let [c (atom 0)]
    (is (= 5 (scan-once small c)))
    (is (= 11 @c) "the index form is evaluated once a read")))

(deftest texts-that-are-not-one-ascii-leaf-answer-as-written
  (is (= (ref-count small-multi \a) (scan-a small-multi)))
  (is (= (ref-count small-multi \é) (scan-e-acute small-multi)))
  (is (= 2 (scan-e-acute small-multi)))
  (is (= (ref-sum small-multi) (sum-int small-multi)))
  (is (= 6000 (scan-a big-multi)))
  (is (= 6000 (scan-e-acute big-multi)))
  (is (= (ref-sum big-multi) (sum-long big-multi)))
  (is (= 1 (scan-a astral)) "a, then the pair's two units, then b: four units, one a")
  (is (= 55357 (at-code astral 1)))
  (is (= 56832 (at-code astral 2)))
  (is (= 98 (at-code astral 3)))
  (is (= 2 (scan-a led-by-one)))
  (is (= (ref-sum led-by-one) (sum-int led-by-one)))
  (is (= 1 (at-code led-by-one 0)))
  (let [cut (subs big-ascii 3 9003)]
    (is (= 1000 (scan-a cut)))
    (is (= (ref-sum cut) (sum-int cut)))))

(deftest an-index-outside-the-text-throws-what-it-threw
  (is (thrown? StringIndexOutOfBoundsException (at-eq small 11)))
  (is (thrown? StringIndexOutOfBoundsException (at-eq small -1)))
  (is (thrown? StringIndexOutOfBoundsException (at-code small 99)))
  (is (thrown? StringIndexOutOfBoundsException (at-eq big-ascii 18000)))
  (is (thrown? StringIndexOutOfBoundsException (at-code big-ascii -5)))
  (is (thrown? StringIndexOutOfBoundsException (scan-row 5 "abc")) "index 3 of a 3-char text")
  (is (thrown? StringIndexOutOfBoundsException (at-eq "" 0)))
  (is (thrown? StringIndexOutOfBoundsException (at-eq small-multi 500)))
  (is (= true (at-eq small 10)))
  (is (= false (at-eq small 9)))
  (is (= 97 (at-code big-ascii 17991))))

(deftest a-loop-that-names-its-text-otherwise-runs-as-written
  (is (= 5 (other-first small)))
  (is (= 55 (other-passed small)))
  (is (= 9 (other-case small)) "five a's and two b's")
  (is (= 5 (other-thread small)))
  (is (= 5 (other-fn small)))
  (is (= 3 (other-rebound small)))
  (is (= 5 (other-loop-binds small)))
  (is (= 2000 (other-first big-ascii)))
  (is (= 3 (scan-two-level (str (char 3) (char 3) (char 4) "aab"))) "an index read from the text itself: 3, 3 and 4 all hold a"))

(deftest a-local-named-like-core-is-the-local
  (is (= 0 (local-eq small)))
  (is (= 11 (local-int small)))
  (is (= 1 (local-count small)) "the local count answers 2: indexes 0 and 1")
  (is (= 11 (inner-binds-eq small))))

;; ── the read's cold arms (2026-12-08): an int outside the text takes core's nth's own throw (vs.core/prog-h-text-miss!),
;; any other index the read as written. A long index — the row's (rem i 1000) — makes the loop pure: no scope an iteration
(defn msg [f] (try (f) "no throw" (catch Exception e (.getMessage e))))
(defn scan-step [n ^String s k] (loop [i 0 acc 0] (if (< i n) (recur (+ i k) (if (= (.charAt s i) \a) (inc acc) acc)) acc)))
(defn sum-step [n ^String s] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (int (.charAt s (rem i 11))))) acc)))

(deftest the-miss-throws-the-read-s-own-message
  (is (= (msg (fn [] (nth small 11))) (msg (fn [] (at-eq small 11)))))
  (is (= (msg (fn [] (nth small -1))) (msg (fn [] (at-code small -1)))))
  (is (= (msg (fn [] (nth big-ascii 18000))) (msg (fn [] (at-eq big-ascii 18000)))))
  (is (= (msg (fn [] (nth "abc" 3))) (msg (fn [] (scan-row 5 "abc")))) "a long index, the pure loop's miss")
  (is (= (msg (fn [] (nth small 11))) (msg (fn [] (scan-step 100 small 1)))) "the loop runs off the text's end")
  (is (not= "no throw" (msg (fn [] (scan-step 100 small 1))))))

(deftest a-long-index-reads-every-byte-it-names
  (is (= 5 (scan-step 11 small 1)))
  (is (= 3 (scan-step 11 small 5)) "indexes 0, 5 and 10 each hold a")
  (is (= (* 3 1108) (sum-step 33 small)) "three passes over the text by (rem i 11)")
  (is (= 0 (sum-step 0 small)))
  (is (= 2000 (scan-step 18000 big-ascii 1))))

(deftest an-index-that-is-no-int-answers-as-written
  (is (= (= (nth small 3.0) \a) (at-eq small 3.0)))
  (is (= (int (nth small 4.5)) (at-code small 4.5)))
  (is (= (msg (fn [] (nth small nil))) (msg (fn [] (at-eq small nil))))))
