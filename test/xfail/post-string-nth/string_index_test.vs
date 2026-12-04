;; vs-test-timeout: 300
;; gaps: numstr-03 · constraints: L05/C17 L10/C6   (L05 C17 is the 1BRC scaling constraint whose `.charAt`/`nth` rows measured the O(index) read; it has no gap id of its own in L05's table)
(ns post-string-nth-string-index-test
  "A string's char at code-point index k — `nth`, `get`, `.charAt` (a user namespace lowers it to `nth`, analyzer.vs
   java-served-node), `subs`, `count` — read in time independent of k.

   Contract: chars are code points over UTF-8 (vs/docs/semantics.md \"Strings: three index units\", UP1 A1): `count`,
   `nth`, `get`, `subs` and `.charAt` count code points; `.charCodeAt` / `.substring` read bytes and are not touched.
   Clojure's String reads char k in O(1) (VSv1: a JS string, core.js `coll.length` / `coll[i]` at 8d27ffda6^).

   DEFECT (measured by L05 C17, re-measured by this unit on the committed builder 496993534, load ~6):
     2,000 `(.charAt s i)` over a 6.5 MB ASCII string: 10 ms at i = 100, 4,965 ms at 1,000,000, 26,499 ms at 6,000,000;
     `nth` the same (8 / 4,782 / 29,658 ms); `subs` ~1.5 ms a call at every index (it recounted the string).
   CAUSE: program_runtime.vs `prog:vs.core/rt-str-char-at` walked UTF-8 from byte 0 to char k on every read, and
   `$str_csub` / `$str_ccount` walked the whole string per call.
   FIX: the STRING_LEAF's word @+20 (written 0 by every builder) carries the leaf's classification, published once by
   CAS: ASCII (char k is byte k), or the char count and then a code-point index table (the byte offset of every 64th
   char) built on the first read past char 64 (program_runtime.vs THE INDEX WORD; string.vs string_create writes the
   word; retire.vs frees a table with its leaf).

   The correctness deftests pass on the committed builder (the walk answers the same values); the four `bound-*`
   deftests are the red-first set: FAIL there (each read pays the walk), PASS on a builder carrying the change. Each
   bound compares 2,000 reads far into the string with 2,000 reads at index 100 (or with `.substring`, the byte row,
   at the same index): within 4x, with a 10 ms floor on the reference (the clock reads whole milliseconds; after the
   fix both sides are a few ms, so the bound is `big <= 40 ms` whenever the reference is under 10 ms). Each side is
   the MIN OF 3 timings (a descheduling under `vs test --jobs 3` on a loaded box inflates one run, not the minimum);
   the far side stops early after a run more than 10x over the bound, which is the defect, not noise (the red
   readings on the committed builder are 8 to 36 s against a 40 ms bound)."
  (:require [clojure.test :refer [deftest testing is]]))

(defn- ms [f] (let [t0 (System/currentTimeMillis)] (f) (- (System/currentTimeMillis) t0)))
(defn- within? [big small] (<= big (* 4 (max small 10))))
(defn- best-small [f] (min (ms f) (ms f) (ms f)))
;; the far side: the minimum of up to 3 runs, stopping after a run more than 10x over the bound (a defect, not noise)
(defn- best-big [f small]
  (let [limit (* 4 (max small 10))]
    (loop [n 0 best nil]
      (if (>= n 3)
        best
        (let [t (ms f) b (if best (min best t) t)]
          (if (> t (* 10 limit)) b (recur (inc n) b)))))))

;; ---- correctness: short strings (the walk) and long strings (the ASCII word, the index table) ----

(def cyc "aé€𝄞")                         ; 1-, 2-, 3- and 4-byte code points: 4 chars, 10 bytes
(def cyc-chars [\a \é \€ (nth "𝄞" 0)])

(deftest short-strings
  (is (= \a (nth "abc" 0)))
  (is (= \c (nth "abc" 2)))
  (is (= \é (nth "héllo" 1)))
  (is (= \l (nth "héllo" 2)))
  (is (= \€ (.charAt "x€y" 1)))
  (is (= \y (.charAt "x€y" 2)))
  (is (= 119070 (int (nth "a𝄞b" 1))))
  (is (= \b (nth "a𝄞b" 2)))
  (is (= 5 (count "héllo")))
  (is (= "él" (subs "héllo" 1 3)))
  (is (= :nf (nth "abc" 3 :nf)))
  (is (nil? (get "abc" 3))))

(def long-mb (apply str (repeat 4000 cyc)))   ; 16,000 chars, 40,000 bytes: past the 64-char walk, a table
(def long-ascii (apply str (repeat 4000 "abcdefghij")))   ; 40,000 chars and bytes: the ASCII word

(deftest long-multibyte-every-char
  (is (= 16000 (count long-mb)))
  (is (= 40000 (.-length long-mb)))
  ;; every char, in order, then again (the table answers the second pass), then out of order
  (is (every? (fn [k] (= (nth cyc-chars (mod k 4)) (nth long-mb k))) (range 16000)))
  (is (every? (fn [k] (= (nth cyc-chars (mod k 4)) (.charAt long-mb k))) (range 16000)))
  (is (every? (fn [k] (= (nth cyc-chars (mod k 4)) (get long-mb k))) [15999 64 63 65 127 128 129 0 1 8191 8192 12345]))
  (is (= 16000 (count long-mb)) "the count again, from the word or the table"))

(deftest long-multibyte-subs
  (is (= cyc (subs long-mb 64 68)))
  (is (= "€𝄞" (subs long-mb 15998 16000)) "a slice to the end is the last two chars")
  (is (= "𝄞a" (subs long-mb 3 5)))
  (is (= "" (subs long-mb 16000 16000)))
  (is (= 16000 (count (subs long-mb 0))))
  (is (= (apply str (repeat 10 cyc)) (subs long-mb 4000 4040)))
  (is (= 12000 (count (subs long-mb 4000))))
  (is (thrown? StringIndexOutOfBoundsException (subs long-mb 16001))))

(deftest long-ascii-every-char
  (is (= 40000 (count long-ascii)))
  (is (every? (fn [k] (= (nth "abcdefghij" (mod k 10)) (nth long-ascii k))) (range 0 40000 7)))
  (is (= \j (nth long-ascii 39999)))
  (is (= \a (.charAt long-ascii 30000)))
  (is (= "hij" (subs long-ascii 39997)))
  (is (= "efg" (subs long-ascii 64 67))))

(deftest ascii-prefix-then-multibyte
  ;; 20,106 bytes: a leaf past the bitmap classes whose first non-ASCII byte is at 20,000 (the classifier's ASCII prefix
  ;; then its walk), read through the table
  (let [s (str (apply str (repeat 20000 "x")) "é" (apply str (repeat 100 "y")) "𝄞")]
    (is (= 20102 (count s)))
    (is (= \x (nth s 19999)))
    (is (= \é (nth s 20000)))
    (is (= \y (nth s 20001)))
    (is (= \y (nth s 20100)))
    (is (= 119070 (int (nth s 20101))))
    (is (= "xéy" (subs s 19999 20002)))
    (is (= :nf (nth s 20102 :nf)))))

(deftest the-word-threshold-edges
  (testing "a leaf of 10,216 payload bytes walks, one of 10,217 reads its word: both answer the same chars"
    (let [a (str (apply str (repeat 10206 "x")) cyc)                  ; 10,216 bytes, 10,210 chars
          b (str (apply str (repeat 10207 "x")) cyc)]                 ; 10,217 bytes, 10,211 chars
      (is (= 10216 (.-length a)))
      (is (= 10217 (.-length b)))
      (is (= 10210 (count a)))
      (is (= 10211 (count b)))
      (is (= [\x \a \é \€] [(nth a 10205) (nth a 10206) (nth a 10207) (nth a 10208)]))
      (is (= [\x \a \é \€] [(nth b 10206) (nth b 10207) (nth b 10208) (nth b 10209)]))
      (is (= 119070 (int (nth a 10209))))
      (is (= 119070 (int (nth b 10210))))
      (is (= "é€" (subs b 10208 10210)))
      (is (= :nf (nth b 10211 :nf))))))

(deftest out-of-range
  (testing "nth past the end throws String.charAt's exception on every path (walk, ASCII word, table)"
    (is (thrown? StringIndexOutOfBoundsException (nth "abc" 3)))
    (is (thrown? StringIndexOutOfBoundsException (nth long-ascii 40000)))
    (is (thrown? StringIndexOutOfBoundsException (nth long-mb 16000)))
    (is (thrown? StringIndexOutOfBoundsException (nth long-mb 1000000)))
    (is (thrown? StringIndexOutOfBoundsException (nth long-mb -1))))
  (testing ".charAt at the end: a user namespace's .charAt is nth (Java's charAt throws there)"
    (is (thrown? StringIndexOutOfBoundsException (.charAt long-mb 16000)))
    (is (thrown? StringIndexOutOfBoundsException (.charAt "abc" 3))))
  (testing "a not-found, and get, answer past the end"
    (is (= :nf (nth long-mb 16000 :nf)))
    (is (= :nf (nth long-ascii 40000 :nf)))
    (is (nil? (get long-mb 16000)))
    (is (nil? (get long-ascii 99999)))))

;; ---- the measured bounds (red on the committed builder) ----

(def big-ascii (apply str (repeat 650000 "abcdefghij")))   ; 6,500,000 chars and bytes
(def big-mb (apply str (repeat 262500 cyc)))               ; 1,050,000 chars, 2,625,000 bytes

(defn- read-charat [s base] (loop [i 0 acc 0] (if (>= i 2000) acc (recur (inc i) (+ acc (int (.charAt s (+ base i))))))))
(defn- read-nth [s base] (loop [i 0 acc 0] (if (>= i 2000) acc (recur (inc i) (+ acc (int (nth s (+ base i))))))))
(defn- read-subs [s base] (loop [i 0 acc 0] (if (>= i 2000) acc (recur (inc i) (+ acc (count (subs s (+ base i) (+ base i 1))))))))
(defn- read-substring [s base] (loop [i 0 acc 0] (if (>= i 2000) acc (recur (inc i) (+ acc (count (.substring s (+ base i) (+ base i 1))))))))

(deftest bound-ascii-charat
  (let [small (best-small #(read-charat big-ascii 100))
        big (best-big #(read-charat big-ascii 6000000) small)]
    (is (within? big small) (str "2,000 .charAt at 6,000,000: " big " ms; at 100: " small " ms"))))

(deftest bound-ascii-nth
  (let [small (best-small #(read-nth big-ascii 100))
        big (best-big #(read-nth big-ascii 6000000) small)]
    (is (within? big small) (str "2,000 nth at 6,000,000: " big " ms; at 100: " small " ms"))))

(deftest bound-multibyte-nth
  (let [small (best-small #(read-nth big-mb 100))
        big (best-big #(read-nth big-mb 1000000) small)]
    (is (within? big small) (str "2,000 nth of a multi-byte string at 1,000,000: " big " ms; at 100: " small " ms"))))

(deftest bound-ascii-subs
  (let [ref (best-small #(read-substring big-ascii 6000000))
        big (best-big #(read-subs big-ascii 6000000) ref)]
    (is (within? big ref) (str "2,000 subs at 6,000,000: " big " ms; .substring there: " ref " ms"))))
