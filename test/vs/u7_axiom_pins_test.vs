;; vs-test-timeout: 300
(ns u7-axiom-pins-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.5, §3 step 1): every row of vs.cost.axioms/rows is MEASURED
   here, by the deftest its :pin names. A row is read from the code its :why cites; this file is where that reading
   meets the running kernel. A pin that measures more than its row is a wrong row: the row is corrected, never the
   pin.

   Every pin is a DIFFERENCE, because a window also holds what the runtime allocates once for it (vs.cost.pin: the
   scope's log chunk and keep block). A collection row is measured as one more call (pin/marginal: three calls less
   two), over the sizes where the kernel's path changes (a tail with room, a full tail, the trie's first, second and
   third level). A raw row is measured as a loop of the op that answers a boolean, at n and 2n trips: n more ops
   allocate what the row says, none — from 1,000 trips and from 70,000, past 65,535, where a long in a handle would
   be a block a trip. A scope row (S1-S6: what the runtime allocates FOR a call) is measured as the construct
   compiled: a call's window less what its other parts cost, read the same way or from their rows.

   A row's :kept is read from the code and NOT measured here: the live census cannot tell one call's blocks from
   none (vs.cost.pin/resolution)."
  (:require [vs.cost.axioms :as axioms]
            [vs.cost.pin :as pin]
            [vs.memstat :as memstat]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(defn mk [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) v)))
(defn conj1 [v x] (conj v x))
(defn conj-sum [v a b] (conj v (+ a b)))        ;; the element is a number made here: boxed to be stored
(defn count1 [v] (count v))

;; a tail with room (1, 33, 1057, 32801), a full tail (32), a full tail under one, two and three trie levels (1056,
;; 32800), the last room in a leaf (31, 1055, 32799), and the empty vector
(def sizes [0 1 31 32 33 1055 1056 1057 32799 32800 32801])
(def vectors (mapv mk sizes))

(defn- under?
  "one more call is within the row: its blocks, and its class-15 bytes where the row bounds them"
  [row m]
  (and (<= (:blocks m) (:blocks row))
       (or (nil? (:c15 row)) (<= (:c15-grown m) (:c15 row)))))

(deftest vector-empty
  (let [row (axioms/row "vector" [])
        m (pin/marginal (fn [] []))]
    (is (under? row m) (pr-str m))
    (is (= 1 (:blocks m)) "the root: the measurement sees it")))

(deftest conj-any-raw
  (let [row (axioms/row "conj" ["any" "raw"])
        ms (mapv (fn [v] (pin/marginal (fn [] (conj-sum v 100000 (count v))))) vectors)]
    (doseq [m ms] (is (under? row m) (pr-str m)))
    (is (every? (fn [m] (pos? (:blocks m))) ms) "a conj allocates: the measurement sees it")
    (is (= (mapv inc sizes) (mapv (fn [v] (count (conj-sum v 100000 (count v)))) vectors)))))

(deftest conj-any-box
  (let [row (axioms/row "conj" ["any" "box"])
        x (nth [123456789] 0)]                    ;; a number already in a handle
    (doseq [v vectors]
      (let [m (pin/marginal (fn [] (conj1 v x)))]
        (is (under? row m) (pr-str m))
        (is (pos? (:blocks m)))))))

(deftest conj-any-any
  (let [row (axioms/row "conj" ["any" "any"])]
    (doseq [v vectors x [:k "a string" [1 2 3] nil]]
      (let [m (pin/marginal (fn [] (conj1 v x)))]
        (is (under? row m) (pr-str m))))))

(deftest count-any
  (let [row (axioms/row "count" ["any"])]
    (doseq [v vectors]
      (let [m (pin/marginal (fn [] (count1 v)))]
        (is (under? row m) (pr-str m))
        (is (= 0 (:blocks m)))))))

(deftest fn-closure
  (let [row (axioms/row "fn" [])
        k 70000]
    (doseq [m [(pin/marginal (fn [] (fn [x] x)))
               (pin/marginal (fn [] (fn [x] (+ x k))))
               (pin/marginal (fn [] (fn [x y] [x y k sizes vectors])))]]
      (is (under? row m) (pr-str m)))))

;; ── the raw rows: a loop of the op, n trips ──────────────────────────────────────────────────────────────────────
;; Each loop answers a boolean, so its result is no block at any n: a long past 65,535 or under -1,024 returned
;; through a fn value is boxed, one block that is the call boundary's and not the op's (MEASURED 2026-12-11: the same
;; dec loop answering its long read 0 blocks at 1,000 trips and 1 at 2,000).
(defn lt-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (< a i) (inc a) a)) (< a 0))))
(defn gt-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (> i a) (inc a) a)) (< a 0))))
(defn le-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (<= a i) (inc a) a)) (< a 0))))
(defn ge-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (>= i a) (inc a) a)) (< a 0))))
(defn add-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a i)) (< a 0))))
(defn sub-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (- a i)) (< a 0))))
(defn mul-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (* i 3)) (< a 0))))
(defn inc-loop [n] (loop [i 0] (if (< i n) (recur (inc i)) (< i 0))))
(defn dec-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (dec a)) (< a 0))))
(defn quot-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (quot i 3)) (< a 0))))
(defn rem-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (rem i 7)) (< a 0))))
(defn bit-and-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (bit-and i 255)) (< a 0))))
(defn bit-or-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (bit-or a i)) (< a 0))))
(defn bit-xor-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (bit-xor a i)) (< a 0))))
;; identical? and even? (the scoreboard's kw-eq and protocol-bi): a keyword made at run time, compared in place as a
;; local (the uni frame's inline test) and as a var's value (the row's call), and a long's parity
(def kw-var (keyword (str "a")))
(defn ident-loop [n] (let [k (keyword (str "a"))] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (identical? k :a) (inc a) a)) (< a 0)))))
(defn ident-var-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (identical? kw-var :a) (inc a) a)) (< a 0))))
(defn even-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (even? i) (inc a) a)) (< a 0))))

(defn- more
  "what n more trips of the loop allocate: the measurement at 2n trips less the one at n, {:blocks :c15}. Both trip
   counts are in their handles before any window. What a call of the loop pays once is in both and cancels (MEASURED
   2026-12-11: called this way, `(f n)` from a closure, the `+` loop read 0 blocks at 140,000 trips; through
   `apply` it read 4, which are apply's)"
  [f n]
  (let [n2 (nth [(* 2 n)] 0)
        a (pin/measure (fn [] (f n)))
        b (pin/measure (fn [] (f n2)))]
    {:blocks (- (:blocks b) (:blocks a)) :c15 (+ (:c15-grown a) (:c15-grown b))}))

(defn- raw-pin
  "n more trips of the loop allocate what n calls of the row may (nothing): from 1,000 to 2,000 trips, and from
   70,000 to 140,000, past 65,535, where a long in a handle would be a block a trip"
  [row f]
  (doseq [n [1000 70000]]
    (let [d (more f n)]
      (is (<= (:blocks d) (* n (:blocks row))) (str n " more trips: " (pr-str d)))
      (is (<= (:c15 d) (:c15 row)) (str n " trips: " (pr-str d))))))

(deftest lt-raw (raw-pin (axioms/row "<" ["raw" "raw"]) lt-loop))
(deftest gt-raw (raw-pin (axioms/row ">" ["raw" "raw"]) gt-loop))
(deftest le-raw (raw-pin (axioms/row "<=" ["raw" "raw"]) le-loop))
(deftest ge-raw (raw-pin (axioms/row ">=" ["raw" "raw"]) ge-loop))
(deftest add-raw (raw-pin (axioms/row "+" ["raw" "raw"]) add-loop))
(deftest sub-raw (raw-pin (axioms/row "-" ["raw" "raw"]) sub-loop))
(deftest mul-raw (raw-pin (axioms/row "*" ["raw" "raw"]) mul-loop))
(deftest inc-raw (raw-pin (axioms/row "inc" ["raw"]) inc-loop))
(deftest dec-raw (raw-pin (axioms/row "dec" ["raw"]) dec-loop))
(deftest quot-raw (raw-pin (axioms/row "quot" ["raw" "raw"]) quot-loop))
(deftest rem-raw (raw-pin (axioms/row "rem" ["raw" "raw"]) rem-loop))
(deftest bit-and-raw (raw-pin (axioms/row "bit-and" ["raw" "raw"]) bit-and-loop))
(deftest bit-or-raw (raw-pin (axioms/row "bit-or" ["raw" "raw"]) bit-or-loop))
(deftest bit-xor-raw (raw-pin (axioms/row "bit-xor" ["raw" "raw"]) bit-xor-loop))
(deftest even-raw (raw-pin (axioms/row "even?" ["raw"]) even-loop))

;; ── an op in value position (U7 §2.3): the generic num-* row, its answer in a handle ────────────────────────────
;; Each op is a call's argument, its operands the definition's parameters (boxes already made, in their handles before
;; any window); the row is the call's window less the same call with its first operand alone (c1, c2), over Long
;; operands in the box table, past 65,535, negative, past 32 bits and with both 32-bit words past 65,535, and a Double
;; pair where the op takes one. A row's bound is the most the paths its :why reads allocate (the answer, an operand
;; boxed for the call, K8's answer box, the bit door); the pin holds each measured window under it.
;; MEASURED 2026-12-16 between 2:05 and 2:14 PM ET (#19's pair a0388bd686e1352b, u7 boxm and boxp2): + - * quot rem inc
;; dec 1 block at most (class 3), 0 where the answer is in the box table; the bit ops 1 for each operand Long past i32
;; (the bit door's complement: the frame is a rung frame, the answer read raw by the inlined sink), 2 at most;
;; comparisons 0; c15 0.
(defn sink [x] (if (nil? x) 0 1))
(defn c1 [a] (sink a))
(defn c2 [a b] (sink a))
(defn v-add [a b] (sink (+ a b)))
(defn v-sub [a b] (sink (- a b)))
(defn v-mul [a b] (sink (* a b)))
(defn v-inc [a] (sink (inc a)))
(defn v-dec [a] (sink (dec a)))
(defn v-quot [a b] (sink (quot a b)))
(defn v-rem [a b] (sink (rem a b)))
(defn v-band [a b] (sink (bit-and a b)))
(defn v-bor [a b] (sink (bit-or a b)))
(defn v-bxor [a b] (sink (bit-xor a b)))
(defn v-lt [a b] (sink (< a b)))
(defn v-gt [a b] (sink (> a b)))
(defn v-le [a b] (sink (<= a b)))
(defn v-ge [a b] (sink (>= a b)))
(defn v-ident [a b] (sink (identical? a b)))
(defn v-even [a] (sink (even? a)))

;; 281479271743489 is 65537 · 2^32 + 65537: both of its words outside the box table
(def longs1 [5 70000 -70000 8589934592 281479271743489])
(def nums1 (conj longs1 1.25))
;; the 1108101562368 pair's remainder is 2^33: a remainder past 32 bits
(def longs2 [[5 3] [70000 3] [-70000 3] [70000 70000] [8589934592 3] [8589934592 70000] [1108101562368 1099511627776]
             [281479271743489 281479271743489]])
(def nums2 (conj longs2 [1.25 0.5]))

(defn- window1 [f a] (pin/measure (fn [] (f a))))
(defn- window2 [f a b] (pin/measure (fn [] (f a b))))

(defn- box-pin1
  "each operand's call within the row; seen?: some operand's answer is a block the measurement sees"
  [row f as seen?]
  (let [ds (mapv (fn [a]
                   (let [c (window1 c1 a) m (window1 f a) d (- (:blocks m) (:blocks c))]
                     (is (<= d (:blocks row)) (str (pr-str a) ": " (pr-str m) " less " (pr-str c)))
                     (is (<= (:c15-grown m) (:c15 row)) (str (pr-str a) ": " (pr-str m)))
                     d))
                 as)]
    (when seen? (is (some pos? ds) (str "the answer's block: the measurement sees it " (pr-str ds))))))

(defn- box-pin2 [row f abs seen?]
  (let [ds (mapv (fn [[a b]]
                   (let [c (window2 c2 a b) m (window2 f a b) d (- (:blocks m) (:blocks c))]
                     (is (<= d (:blocks row)) (str (pr-str [a b]) ": " (pr-str m) " less " (pr-str c)))
                     (is (<= (:c15-grown m) (:c15 row)) (str (pr-str [a b]) ": " (pr-str m)))
                     d))
                 abs)]
    (when seen? (is (some pos? ds) (str "the answer's block: the measurement sees it " (pr-str ds))))))

;; The paths around the row in a rung frame (the :why's), each a vector item, the control the same one-item vector:
;; K8's answer box (k-inc, k-add), an operand held raw boxed for the row's call (k-mix, k-ltmix), each beside the
;; bit door that made the operand raw. The walk reads every op here "box" (value position, or a parameter operand),
;; so the certificate charges the op's box row and each bit-and's: the window less the control is held under that sum.
;; MEASURED 2026-12-16 2:25 PM ET (#19's pair, u7 boxp3), at 281479271743489 in each operand: k-inc 4 (the door 1,
;; K8's box 3), k-add 5, k-mix 5 (the door 1, the operand's box 3, the answer 1), k-ltmix 4; class 3; c15 0.
(defn kc1 [a] (sink (vector a)))
(defn kc2 [a b] (sink (vector a)))
(defn k-inc [a] (sink (vector (inc (bit-and a -1)))))
(defn k-add [a b] (sink (vector (+ (bit-and a -1) (bit-and b -1)))))
(defn k-mix [a b] (sink (vector (+ (bit-and a -1) b))))
(defn k-ltmix [a b] (sink (vector (< (bit-and a -1) b))))

(defn- blocks-of [op reps] (:blocks (axioms/row op reps)))
(defn- path-pin1 [bound f as]
  (doseq [a as]
    (let [c (window1 kc1 a) m (window1 f a)]
      (is (<= (- (:blocks m) (:blocks c)) bound) (str (pr-str a) ": " (pr-str m) " less " (pr-str c)))
      (is (<= (:c15-grown m) 0) (str (pr-str a) ": " (pr-str m))))))
(defn- path-pin2 [bound f abs]
  (doseq [[a b] abs]
    (let [c (window2 kc2 a b) m (window2 f a b)]
      (is (<= (- (:blocks m) (:blocks c)) bound) (str (pr-str [a b]) ": " (pr-str m) " less " (pr-str c)))
      (is (<= (:c15-grown m) 0) (str (pr-str [a b]) ": " (pr-str m))))))

(deftest add-box
  (box-pin2 (axioms/row "+" ["box" "box"]) v-add nums2 true)
  (path-pin2 (+ (blocks-of "+" ["box" "box"]) (* 2 (blocks-of "bit-and" ["box" "box"]))) k-add longs2)
  (path-pin2 (+ (blocks-of "+" ["box" "box"]) (blocks-of "bit-and" ["box" "box"])) k-mix longs2))
(deftest sub-box (box-pin2 (axioms/row "-" ["box" "box"]) v-sub nums2 true))
(deftest mul-box (box-pin2 (axioms/row "*" ["box" "box"]) v-mul nums2 true))
(deftest inc-box
  (box-pin1 (axioms/row "inc" ["box"]) v-inc nums1 true)
  (path-pin1 (+ (blocks-of "inc" ["box"]) (blocks-of "bit-and" ["box" "box"])) k-inc longs1))
(deftest dec-box (box-pin1 (axioms/row "dec" ["box"]) v-dec nums1 true))
(deftest quot-box (box-pin2 (axioms/row "quot" ["box" "box"]) v-quot nums2 true))
(deftest rem-box (box-pin2 (axioms/row "rem" ["box" "box"]) v-rem nums2 false))
(deftest bit-and-box (box-pin2 (axioms/row "bit-and" ["box" "box"]) v-band longs2 true))
(deftest bit-or-box (box-pin2 (axioms/row "bit-or" ["box" "box"]) v-bor longs2 true))
(deftest bit-xor-box (box-pin2 (axioms/row "bit-xor" ["box" "box"]) v-bxor longs2 true))
(deftest lt-box
  (box-pin2 (axioms/row "<" ["box" "box"]) v-lt nums2 false)
  (path-pin2 (+ (blocks-of "<" ["box" "box"]) (blocks-of "bit-and" ["box" "box"])) k-ltmix longs2))
(deftest gt-box (box-pin2 (axioms/row ">" ["box" "box"]) v-gt nums2 false))
(deftest le-box (box-pin2 (axioms/row "<=" ["box" "box"]) v-le nums2 false))
(deftest ge-box (box-pin2 (axioms/row ">=" ["box" "box"]) v-ge nums2 false))
(deftest even-box (box-pin1 (axioms/row "even?" ["box"]) v-even longs1 false))
(deftest identical-any
  (raw-pin (axioms/row "identical?" ["any" "any"]) ident-loop)
  (raw-pin (axioms/row "identical?" ["any" "any"]) ident-var-loop)
  (box-pin2 (axioms/row "identical?" ["any" "any"]) v-ident
            [[:a :a] ["x" "x"] [[1] [1]] [nil nil] [5 5] [70000 70000] [8589934592 8589934592] [1.25 1.25]] false))

;; a text and a number (the str door read back) and a text's count, the scoreboard's str-concat: a loop that counts
;; (str t i) with the counter in flight — the door's leaf for a text that is not empty (past 65,535 and past i32,
;; negative), and for the empty text the site's miss, prog--str--2 over the counter boxed (from 10 trips to 20: past
;; that its frees settle on no two windows alike, while its allocations do) — and each in value position, one more
;; call over the texts and the Longs as handles. A str row bounds no class-15 bytes (a long text's copy is class 15),
;; so only its blocks are held. MEASURED 2026-12-16 between 6:58 and 7:01 PM ET (pmt6, u7 sp and sp2): a loop trip 1
;; block, the empty text's 2; in value position 1 a call, 2 for the empty text, 5 for a Long past i32 (4 for a text
;; past class 14); a count 0, 1 past 65,535 chars
(defn str-loop [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (str "k" i)))) acc)))
(defn str-neg-loop [n]
  (loop [i (- 0 8589934592) acc 0] (if (< i (+ (- 0 8589934592) n)) (recur (inc i) (+ acc (count (str "k" i)))) acc)))
(defn str-empty-loop [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (str "" i)))) acc)))
(defn v-str [s i] (sink (str s i)))
(defn v-count [s] (sink (count s)))
(def texts ["" "k" "hello" (apply str (repeat 20000 "y")) (apply str (repeat 70000 "x"))])

(defn- str-pin [f ns]
  (let [row (axioms/row "str" ["any" "raw"]) cr (axioms/row "count-text" ["any"])]
    (doseq [n ns]
      (let [d (more f n)]
        (is (<= (:blocks d) (* n (+ (:blocks row) (:blocks cr)))) (str n " more trips: " (pr-str d)))))))

(deftest str-text-raw
  (str-pin str-loop [1000 70000])
  (str-pin str-neg-loop [1000 70000])
  (str-pin str-empty-loop [10])
  (let [row (axioms/row "str" ["any" "raw"])]
    (doseq [s texts i [5 70000 -70000 8589934592]]
      (let [m (pin/marginal (fn [] (v-str s i)))]
        (is (<= (:blocks m) (:blocks row)) (str (count s) " chars, " i ": " (pr-str m)))))))
(deftest count-text
  (let [row (axioms/row "count-text" ["any"])]
    (doseq [s texts]
      (let [m (pin/marginal (fn [] (v-count s)))]
        (is (<= (:blocks m) (:blocks row)) (str (count s) " chars: " (pr-str m)))
        (is (<= (:c15-grown m) (:c15 row)) (str (count s) " chars: " (pr-str m)))))))

;; a map built in its loop, the scoreboard's map-assoc: the accumulator seeded by {} is a transient (ZH) and each trip
;; is the transient write door, its count the exit. The door frees as it goes (hm_assoc_mut_off's call-local block,
;; k7tokey's staging), and those frees land on no two windows alike (MEASURED 2026-12-16 between 7:05 and 7:08 PM ET,
;; pmt6, u7 mp: pin/measure throws :vs.cost/unsteady on every map loop, its windows apart in freed). So the loop pins
;; read allocations alone (alloc-more, below). In value position: {} 1 (class 7), (persistent! (transient {})) 2, a
;; count 0 to 40,000 entries
(defn ma-loop [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn mg-loop [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i i)) (count m))))
(defn mg-big-loop [n] (let [e (+ 70000 n)] (loop [i 70000 m {}] (if (< i e) (recur (inc i) (assoc m i i)) (count m)))))
(defn mg-long-loop [n]
  (let [e (+ 8589934592 n)] (loop [i 8589934592 m {}] (if (< i e) (recur (inc i) (assoc m i i)) (count m)))))
(defn mg-neg-loop [n] (let [e (+ -100000 n)] (loop [i -100000 m {}] (if (< i e) (recur (inc i) (assoc m i i)) (count m)))))
(defn v-map-empty [] (sink {}))
(defn v-map-tp [] (sink (persistent! (transient {}))))
(defn mk-map [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i i)) m)))
(def maps (mapv mk-map [0 1 33 1000 40000 70000]))

(defn- settle! []
  (loop [k 0 last nil]
    (let [l (memstat/lap!)]
      (cond (and (>= k 3) (= l last) (= 0 (nth l 32)) (= 0 (nth l 33))) nil
            (>= k 32) (throw (ex-info "the laps do not settle" {:lap l}))
            :else (recur (inc k) l)))))
;; Nor do the allocations agree: the retire sinks the frees run on are allocated as they run (src/vs/kernel/wasm/
;; retire.vs:791, class 4, :212 RT_SINK_CLASS), so they land unlike too (MEASURED 2026-12-16 7:14 PM ET, pmt6: at
;; 40,000 trips 20 class-4 blocks in one window, 18 in the next, every other class equal). And a window can read a
;; few blocks short of its fellows: on pmt8 (2026-12-16) rm-cxv-loop read [1330000 1329995 1330000] at 70,000 trips
;; and [2660000 2660000 2659995] at 140,000, each window less an empty one's (11:25 PM ET); read whole, a two-item
;; vector store read [2018 2018 2013] at 1,000 trips and [4018 4018 4018] at 2,000 (11:36 PM ET). Read again apart,
;; neither repeats: rm-cxv-loop's window 19n + 20 and the empty one's 18 in each of three windows at 1,000, 70,000 and
;; 140,000 trips (.work/st st7), and thirty whole windows each of the two vector stores at 1,000 trips, 2,020 every
;; time, and of an empty thunk, 18 every time (st8, 11:40 PM ET). The most of the windows at 2n less the fewest at n
;; turned one such window into 5 blocks over the trips, against rows the loops meet exactly.
;; So a loop is read at each size until two of its windows agree, and that reading is the loop's: a trip's blocks are
;; in every window, so the windows' agreement never leaves one out. A window is read whole; what it allocates for
;; itself (the lap's own, 18 blocks) is in both sizes' readings and cancels. When no two of seven windows agree, the
;; pin reads the upper bound instead: the most at 2n less the fewest at n
(defn- alloc-window [thunk] (settle!) (thunk) (memstat/lap!))
(defn- alloc-blocks [thunk]
  (let [r (alloc-window (fn [] (thunk) nil))]
    (reduce + 0 (subvec (vec r) 0 15))))
;; agree and more-of are pure, so the reading is pinned below on window sets written out (agreed-reading)
(defn- agree
  "a loop's windows, the k-th read by (read k), until two agree (at most seven): {:reads [...] :agreed <reading or nil>}"
  [read]
  (loop [rs []]
    (let [x (read (count rs)) rs (conj rs x)]
      (cond (some (fn [y] (= x y)) (pop rs)) {:reads rs :agreed x}
            (>= (count rs) 7) {:reads rs :agreed nil}
            :else (recur rs)))))
(defn- more-of
  "n more trips from the window sets at n and at 2n: the agreed readings' difference, else the most at 2n less the
   fewest at n"
  [a b]
  (if (and (some? (:agreed a)) (some? (:agreed b)))
    (- (:agreed b) (:agreed a))
    (- (apply max (:reads b)) (apply min (:reads a)))))
(defn- alloc-reads [thunk] (thunk) (agree (fn [_] (alloc-blocks thunk))))
(defn- alloc-more [f n]
  (let [n2 (nth [(* 2 n)] 0)
        a (alloc-reads (fn [] (f n)))
        b (alloc-reads (fn [] (f n2)))]
    {:blocks (more-of a b) :at-n (:reads a) :at-2n (:reads b)}))
(defn- sets [xs] (agree (fn [k] (nth xs k))))
(deftest agreed-reading
  ;; one short window: pmt8's two reds read as their windows agree, the short window first, last or between
  (is (= 1330000 (more-of (sets [1330000 1329995 1330000]) (sets [2660000 2660000 2659995]))))
  (is (= 2000 (more-of (sets [2018 2018 2013]) (sets [4018 4018 4018]))))
  (is (= 2000 (more-of (sets [2013 2018 2018]) (sets [4013 4018 4018]))))
  (is (= [2018 2018] (:reads (sets [2018 2018 2013]))) "agreement stops the reading: the third window is not read")
  ;; a real trip: 2,000 trips of a 2-block loop that allocates 2 blocks more at 2n, in every window, or in two of three
  ;; with a short window beside them; every reading counts it, so a pin of 2 blocks a trip fails on it
  (doseq [[a b] [[[2018 2018 2018] [4020 4020 4020]]
                 [[2018 2018 2018] [4020 4018 4020]]
                 [[2018 2013 2018] [4020 4015 4020]]
                 [[2013 2018 2018] [4015 4020 4020]]]]
    (let [d (more-of (sets a) (sets b))]
      (is (= 2002 d) (pr-str a b))
      (is (< (* 1000 2) d) "the pin's own check fails on it")))
  ;; no two of seven agree: the upper bound, the most at 2n less the fewest at n
  (let [a (sets [10 11 12 13 14 15 16 17]) b (sets [20 22 24 26 28 30 32 34])]
    (is (= 7 (count (:reads a))) "seven windows, no more")
    (is (nil? (:agreed a)))
    (is (= (- 32 10) (more-of a b)))))

(deftest map-empty
  (let [row (axioms/row "map" []) m (pin/marginal (fn [] (v-map-empty)))]
    (is (under? row m) (pr-str m))))
(deftest assoc-map-raw
  (let [row (axioms/row "assoc!" ["any" "raw" "raw"])]
    (doseq [f [ma-loop mg-loop mg-big-loop mg-long-loop mg-neg-loop] n [1000 20000]]
      (let [d (alloc-more f n)]
        (is (<= (:blocks d) (* n (:blocks row))) (str n " more trips: " (pr-str d)))))))
(deftest count-map
  (let [row (axioms/row "count-map" ["any"])]
    (doseq [m maps]
      (let [x (pin/marginal (fn [] (v-count m)))]
        (is (under? row x) (str (count m) " entries: " (pr-str x)))))))
(deftest scope-map-builder
  (let [row (axioms/row "scope/map-builder" [])
        e (:blocks (pin/marginal (fn [] (v-map-empty))))
        m (pin/marginal (fn [] (v-map-tp)))]
    (is (<= (- (:blocks m) e) (:blocks row)) (str (pr-str m) " less {}'s " e))))

;; a receiver of a stated kind (U7 §2.8 (B)): a keyword get of a map, hit and miss, over an array map and hash maps of
;; keyword and integer keys; nth of a kernel vector and of a tuple, at an INT32 and a Double index; a deref; a long
;; array's read, its elements past i32 and 2^53 (a box each), and its write in a loop, the value a long the loop holds
;; raw (from 0, past 65,535 and past i32) or a Double the write casts
(defn v-get-kw [m] (sink (:b m)))
(defn v-get-kw2 [m] (sink (get m :b)))
(defn v-nth [v i] (sink (nth v i)))
(defn v-deref [a] (sink @a))
(defn v-aget [a i] (sink (aget a i)))
(defrecord PR [a b])
(def kmaps [(zipmap [:a :b :c] [1 2 3]) (zipmap (mapv (fn [i] (keyword (str "k" i))) (range 40)) (range 40))
            (zipmap (range 1000) (range 1000)) (assoc (zipmap (range 1000) (range 1000)) :b 7)])
(def la (let [a (long-array 1000)] (aset a 5 70000) (aset a 6 8589934592) (aset a 7 1152921504606846976) a))
(defn aset-loop [a n] (loop [i 0] (if (< i n) (do (aset a (rem i 1000) i) (recur (inc i))) (< i 0))))
(defn aset-big-loop [a n] (let [e (+ 70000 n)] (loop [i 70000] (if (< i e) (do (aset a (rem i 1000) i) (recur (inc i))) (< i 0)))))
(defn aset-long-loop [a n]
  (let [e (+ 8589934592 n)] (loop [i 8589934592] (if (< i e) (do (aset a (rem i 1000) i) (recur (inc i))) (< i 0)))))
(defn aset-dbl-loop [a n] (loop [i 0 x 0.5] (if (< i n) (do (aset a (rem i 1000) x) (recur (inc i) (+ x 1.0))) (< i 0))))

(deftest get-map-kw
  (let [row (axioms/row "get-map" ["any" "any"])]
    (doseq [m kmaps f [v-get-kw v-get-kw2]]
      (let [x (pin/marginal (fn [] (f m)))]
        (is (under? row x) (str (count m) " entries: " (pr-str x)))))))
;; an integer key within 32 bits (:key :int): a raw scalar or an INT32 box, hit and miss, zero, negative, past 65,535
;; and at both ends of i32, over every map above and over maps keyed by them; and the board's form, (get m (rem i 1000))
;; in a loop, n more trips within n of the row and rem's box
(defn v-get-int [m k] (sink (get m k)))
(defn mgi-loop [m n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) (< acc 0))))
(def ikeys [0 5 999 1000 -3 70000 2147483647 -2147483648])
(deftest get-map-int
  (let [row (axioms/row "get-map" ["any" "box"]) rr (axioms/row "rem" ["box" "box"])]
    (doseq [m (conj kmaps (zipmap ikeys (range 8)) (zipmap (range -500 500) (range 1000))) k ikeys]
      (let [x (pin/marginal (fn [] (v-get-int m k)))]
        (is (under? row x) (str (count m) " entries at " k ": " (pr-str x)))))
    (doseq [n [1000 20000]]
      (let [d (alloc-more (fn [j] (mgi-loop (nth kmaps 2) j)) n)]
        (is (<= (:blocks d) (* n (+ (:blocks row) (:blocks rr)))) (str n " more trips: " (pr-str d)))))))
(deftest nth-vector
  (let [row (axioms/row "nth-vector" ["any" "box"]) v (mk 1000) t [7 8]]
    (doseq [[c i] [[v 0] [v 5] [v 999] [v 5.0] [v 998.5] [t 0] [t 1] [t 1.0]]]
      (let [x (pin/marginal (fn [] (v-nth c i)))]
        (is (under? row x) (str (count c) " items at " i ": " (pr-str x)))))))
(deftest deref-atom
  (let [row (axioms/row "deref-atom" ["any"])]
    (doseq [v [(PR. 5 2) {:a 1 :b 2} [1 2] nil 70000]]
      (let [a (atom v)
            y (pin/marginal (fn [] (v-deref a)))]
        (is (under? row y) (str (pr-str v) ": " (pr-str y)))))))
(deftest aget-longs
  (let [row (axioms/row "aget-longs" ["any" "box"])]
    (doseq [i [0 5 6 7 999 6.0]]
      (let [x (pin/marginal (fn [] (v-aget la i)))]
        (is (under? row x) (str "at " i ": " (pr-str x)))))
    (is (= 1 (:blocks (pin/marginal (fn [] (v-aget la 6))))) "a Long past i32 is boxed: the measurement sees it")))
(deftest aset-longs
  (let [row (axioms/row "aset-longs" ["any" "box" "raw"]) rr (axioms/row "rem" ["box" "box"]) a (long-array 1000)]
    (doseq [f [aset-loop aset-big-loop aset-long-loop aset-dbl-loop] n [1000 20000]]
      (let [d (more (fn [k] (f a k)) n)]
        (is (<= (:blocks d) (* n (+ (:blocks row) (:blocks rr)))) (str n " more trips: " (pr-str d)))))))

;; the store and the literals it stores (U7 §2.8 (B), stored-map2 and stored-vec2), allocations only (alloc-more): a
;; reset!'s gated flush frees a different count in each window, so pin/measure's windows do not agree there (MEASURED,
;; pmt8 .work/st/st.vs, 2026-12-16). Each literal by every path its row takes: a key from the memo and minted (the memo
;; filled first by 4,000 keywords, THE KEYWORD'S KEY MEMO's 256 slots), the chain (:q2478 and :q12842, whose 24-bit
;; FNV-1a fingerprints are equal), the vector path (a value `(if t k k)` is a temporary, which allocates nothing), and
;; the numbers boxed past 65,535 and past i32
(defn fill-memo [n] (loop [i 0 acc 0] (if (< i n) (let [k (keyword (str "zfill" i))] (recur (inc i) (+ acc (count {k i})))) acc)))
(defn rk-loop [a v n] (loop [i 0] (if (< i n) (do (reset! a v) (recur (inc i))) (< i 0))))
(defn rv-loop [a k n] (loop [i 0] (if (< i n) (do (reset! a [k k]) (recur (inc i))) (< i 0))))
(defn rvc-loop [a k n] (let [t (some? k)] (loop [i 0] (if (< i n) (do (reset! a [(if t k k) (if t k k)]) (recur (inc i))) (< i 0)))))
(defn sv-loop [a s n] (let [e (+ s n)] (loop [i s] (if (< i e) (do (reset! a [i i]) (recur (inc i))) (< i 0)))))
(defn rm-loop [a k n] (loop [i 0] (if (< i n) (do (reset! a {:a k :b k}) (recur (inc i))) (< i 0))))
(defn rm-miss-loop [a k n] (loop [i 0] (if (< i n) (do (reset! a {:mzz1 k :mzz2 k}) (recur (inc i))) (< i 0))))
(defn rm-cx-loop [a k n] (loop [i 0] (if (< i n) (do (reset! a {:q2478 k :q12842 k}) (recur (inc i))) (< i 0))))
(defn rm-cxv-loop [a k n] (let [t (some? k)] (loop [i 0] (if (< i n) (do (reset! a {:q2478 (if t k k) :q12842 (if t k k)}) (recur (inc i))) (< i 0)))))
(defn sm-loop [a s n] (let [e (+ s n)] (loop [i s] (if (< i e) (do (reset! a {:a i :b i}) (recur (inc i))) (< i 0)))))
(defn sm-cx-loop [a s n] (let [e (+ s n)] (loop [i s] (if (< i e) (do (reset! a {:q2478 i :q12842 i}) (recur (inc i))) (< i 0)))))
(defn- store-pin [row loop-of fs]
  (let [rs (axioms/row "reset-atom" ["any" "any"])]
    (doseq [f fs n [1000 70000]]
      (let [d (alloc-more (loop-of f (atom nil)) n)]
        (is (<= (:blocks d) (* n (+ (:blocks row) (:blocks rs)))) (str n " more trips: " (pr-str d)))))))
(defn- kw-of [f a] (fn [n] (f a :k n)))
(defn- from [s] (fn [f a] (fn [n] (f a s n))))
(deftest reset-atom
  (let [row (axioms/row "reset-atom" ["any" "any"])]
    (doseq [v [:k (PR. 5 2) [1 2] {:a 1}] n [1000 70000]]
      (let [d (alloc-more (fn [k] (rk-loop (atom nil) v k)) n)]
        (is (<= (:blocks d) (* n (:blocks row))) (str (pr-str v) ", " n " more trips: " (pr-str d)))))))
(deftest vector-two-any
  (store-pin (axioms/row "vector" ["any" "any"]) kw-of [rv-loop rvc-loop]))
(deftest vector-two-raw
  (doseq [s [0 70000 8589934592]]
    (store-pin (axioms/row "vector" ["raw" "raw"]) (from s) [sv-loop])))
(deftest map-two-any
  (fill-memo 4000)
  (store-pin (axioms/row "map" ["any" "any" "any" "any"]) kw-of [rm-loop rm-miss-loop rm-cx-loop rm-cxv-loop])
  (is (< 10000 (:blocks (alloc-more (kw-of rm-cx-loop (atom nil)) 1000))) "the chain: the measurement sees it"))
(deftest map-two-raw
  (fill-memo 4000)
  (doseq [s [0 70000 8589934592]]
    (store-pin (axioms/row "map" ["any" "raw" "any" "raw"]) (from s) [sm-loop sm-cx-loop])))

;; a record of a type a domain names (U7 §2.8 (B), the record unit): a declared field's read over every value a field
;; holds, nil among them (the kernel door's record arm answers it, rec_kw_field); and the constructor the board's
;; stored-record stores, by every path its operands take: the number in flight under and past 16 bits and past i32, the
;; second a literal within 16 bits, past 65,535, past i32 and a double, and a keyword local
(defn v-get-rec [r] (sink (:a r)))
(defn v-get-rec2 [r] (sink (:b r)))
(deftest get-record
  (let [row (axioms/row "get-record" ["any" "any"])]
    (doseq [v [5 70000 8589934592 2.5 nil :k [1 2]] f [v-get-rec v-get-rec2]]
      (let [r (PR. v nil) x (pin/marginal (fn [] (f r)))]
        (is (under? row x) (str (pr-str v) ": " (pr-str x)))))))
(defn rr-loop [a s n] (let [e (+ s n)] (loop [i s] (if (< i e) (do (reset! a (PR. i 2)) (recur (inc i))) (< i 0)))))
(defn rrw-loop [a s n] (let [e (+ s n)] (loop [i s] (if (< i e) (do (reset! a (PR. i 70000)) (recur (inc i))) (< i 0)))))
(defn rrl-loop [a s n] (let [e (+ s n)] (loop [i s] (if (< i e) (do (reset! a (PR. i 8589934592)) (recur (inc i))) (< i 0)))))
(defn rrd-loop [a s n] (let [e (+ s n)] (loop [i s] (if (< i e) (do (reset! a (PR. i 2.5)) (recur (inc i))) (< i 0)))))
(defn rrk-loop [a k n] (loop [i 0] (if (< i n) (do (reset! a (PR. i k)) (recur (inc i))) (< i 0))))
(deftest record-two-raw
  (doseq [s [0 70000 8589934592]]
    (store-pin (axioms/row "record" ["any" "raw" "any"]) (from s) [rr-loop rrw-loop rrl-loop rrd-loop]))
  (store-pin (axioms/row "record" ["any" "raw" "any"]) kw-of [rrk-loop]))

;; THE INLINED CLOSURE read back (vs.cost.infer :lcall, no row of its own): a call of a let-bound fn literal the kernel
;; admits costs its body and no more (MEASURED before, pmt8 .work/lc/lc.vs: 0 blocks over 1,000 and 70,000 more trips)
(defn lc-loop [k n] (let [g (fn [x] (+ x k)) z (bit-and n (quot n (inc n)))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g (bit-xor i z)))) (< acc 0)))))
(deftest inlined-closure
  (doseq [k [3 70000] n [1000 70000]]
    (let [d (more (fn [m] (lc-loop k m)) n)]
      (is (<= (:blocks d) 0) (str k ", " n " more trips: " (pr-str d))))))

;; ── what the runtime allocates FOR a call (S1-S6, U7 §2.4b) ─────────────────────────────────────────────────────
;; A scope row is measured as the construct compiled: a call's whole window (pin/measure, the value dropped) less
;; what its other parts cost, each part read the same way or from its own row. The calls go through a fn value, as
;; pin! makes them (probe 10, 2026-12-11 ET: every reading the same on every repeat).
(defn- call-of [f a] (fn [] (f a)))
(defn- blocks-of [f a] (:blocks (pin/measure (call-of f a))))
(defn- class-of [m c] (or (some (fn [[k x]] (when (= c k) x)) (:classes m)) 0))
(defn- within? [row x s]           ;; x blocks within the row's :blocks + its size coefficient times s
  (let [[bn bd] (if (vector? (:blocks row)) (:blocks row) [(:blocks row) 1])
        [[sn sd]] (or (:size row) [[0 1]])]
    (<= (* x bd sd) (+ (* bn sd) (* sn bd s)))))

;; THE SUM SITE (U7 2.8, the walks unit; vs.cost.infer sum-site): one more trip of a loop whose trip is the site, by the
;; accumulator's representation - raw (a loop local seeded 0), box (the literal seed), any (a parameter, a Long and a
;; Double) - in both spellings, C9's (reduce + ACC c) and the spine's seq walk, over the elements every number row takes:
;; Longs, Doubles, and Longs of 2^61, whose partial passes 2^62 (prog-h-c9-vsum's and prog-h-ld-sum's rerun). The raw
;; pins run past 65,536 (the fold's two slices of the floor, and the index's box past 65,535) and C9 over 140,000 Longs
;; of 2^61, the most an element MEASURED (.work/st/st16.vs); the per-element arms are the ACC's alike, so the box and any
;; pins run the once-paid sizes
(defn sr-raw [c t] (loop [k 0 acc 0] (if (< k t) (recur (inc k) (reduce + acc c)) acc)))
(defn sr-box [c t] (loop [k 0 acc 0] (if (< k t) (recur (inc k) (reduce + 0 c)) acc)))
(defn sr-any [c a t] (loop [k 0 acc a] (if (< k t) (recur (inc k) (reduce + a c)) acc)))
(defn ss-raw [c t] (loop [k 0 acc 0] (if (< k t) (recur (inc k) (loop [s (seq c) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn ss-box [c t] (loop [k 0 acc 0] (if (< k t) (recur (inc k) (loop [s (seq c) a 0] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn ss-any [c b t] (loop [k 0 acc b] (if (< k t) (recur (inc k) (loop [s (seq c) a b] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn- sum-colls [ms list?]
  (for [m ms e [(fn [i] i) (fn [i] (+ 0.5 i)) (fn [_] 2305843009213693952)]]
    (let [v (mapv e (range m))] (if list? (apply list v) v))))
;; W5 (2027-01-01): the sum pins over a 1,000-element vector read windows that do not agree on the whole d:
;; the freed class-3 counts fluctuate (deferred retire/flush frees; classes 4, 5, 7, 8-12 vary with them) and the
;; transient class-4/5 blocks a call's scopes allocate and free in-window (the tally's keep blocks) vary by 1-3
;; between readings, while the allocation classes 0-3 and 6-14 and class 15's grown bytes are the same every
;; reading. pin/measure requires the whole d (alloc + freed) to agree and throws :vs.cost.unsteady. These read the
;; window the same way (two windows, the thunk's less an empty one's, the thunk called once before) and agree on
;; the stable allocation classes; the transient blocks only add, so the agreeing readings' least :blocks is the
;; call's.
(defn- aw-settle []
  (loop [k 0 last nil]
    (let [l (memstat/lap!)]
      (cond (and (>= k 3) (= l last) (= 0 (nth l 32)) (= 0 (nth l 33))) nil
            (>= k 32) (throw (ex-info "vs.cost.pin: the laps do not settle" {:vs.cost/unsteady {:lap l :before last}}))
            :else (recur (inc k) l)))))
(defn- aw-window [thunk] (aw-settle) (let [v (thunk) l (memstat/lap!)] [v l]))
(defn- alloc-window-reading
  "one reading: the thunk's window less an empty window's, as pin/measure reads it (the thunk's value dropped)"
  [thunk]
  (let [nothing (fn [] nil)
        dropped (fn [] (thunk) nil)
        e (nth (aw-window nothing) 1)
        r (nth (aw-window dropped) 1)]
    (mapv - r e)))
(defn- agree-alloc
  "two readings agree on the stable allocation classes: 0-3 and 6-14 (indices) and class 15's grown bytes (32);
   the transient class-4/5 blocks (a call's scopes' keep blocks) and the freed counts are not required to agree"
  [a b]
  (and (= (subvec a 0 4) (subvec b 0 4))
       (= (subvec a 6 15) (subvec b 6 15))
       (= (nth a 32) (nth b 32))))
(defn- alloc-window-reads
  "six readings; the largest group that agrees on agree-alloc (at least two, else :vs.cost.unsteady); answers the
   least :blocks of that group (the transient blocks only add) with the group's :c15-grown"
  [thunk]
  (let [_ (thunk)
        rs (loop [k 0 acc []] (if (< k 6) (recur (inc k) (conj acc (alloc-window-reading thunk))) acc))
        grp-of (fn [r] (filter (fn [x] (agree-alloc x r)) rs))
        best (reduce (fn [a b] (if (>= (count (grp-of b)) (count (grp-of a))) b a)) (nth rs 0) rs)
        grp (grp-of best)
        sum (fn [d from to] (reduce + 0 (subvec d from to)))]
    (if (< (count grp) 2)
      (throw (ex-info "vs.cost.pin: the allocation windows do not agree" {:vs.cost/unsteady {:readings rs}}))
      (let [d (reduce (fn [a b] (if (< (sum b 0 15) (sum a 0 15)) b a)) (nth grp 0) grp)]
        {:blocks (sum d 0 15)
         :freed (sum d 16 31)
         :c15-grown (max 0 (nth d 32))
         :c15-shrunk (max 0 (nth d 33))}))))
(defn- alloc-more-2
  "one more trip of (f t) over the allocation window, and the class-15 bytes one trip grows"
  [f n]
  (let [a (alloc-window-reads (fn [] (f n)))
        b (alloc-window-reads (fn [] (f (* 2 n))))]
    {:blocks (- (:blocks b) (:blocks a)) :c15 (:c15-grown a)}))
(defn- trip-more
  "one more trip of (f c t), and the class-15 bytes one trip grows"
  [f c]
  (alloc-more-2 (fn [t] (f c t)) 1))
(defn- sum-pin [row fs colls]
  (doseq [c colls f fs]
    (let [m (trip-more f c)
          n (count c)
          [[w d]] (or (:c15-size row) [[0 1]])]
      (is (within? row (:blocks m) n) (str (count c) " items, first " (pr-str (first c)) ": " (pr-str m)))
      (is (<= (* (:c15 m) d) (+ (* (:c15 row) d) (* w n))) (str (count c) " items, class 15: " (pr-str m))))))
(def ^:private sum-small [0 1 33 1000])
(deftest sum-vector-raw
  (let [row (axioms/row "sum-vector" ["any" "raw"])]
    (sum-pin row [sr-raw ss-raw] (sum-colls [0 1 33 1000 70000] false))
    (sum-pin row [sr-raw] [(vec (repeat 140000 2305843009213693952))])))
(deftest sum-vector-box
  (sum-pin (axioms/row "sum-vector" ["any" "box"]) [sr-box ss-box] (sum-colls sum-small false)))
(deftest sum-vector-any
  (sum-pin (axioms/row "sum-vector" ["any" "any"])
           [(fn [c t] (sr-any c 0 t)) (fn [c t] (sr-any c 0.5 t)) (fn [c t] (ss-any c 0 t)) (fn [c t] (ss-any c 0.5 t))]
           (sum-colls sum-small false)))
(deftest sum-list-raw
  (sum-pin (axioms/row "sum-list" ["any" "raw"]) [sr-raw ss-raw] (sum-colls [0 1 33 1000 2000 70000] true)))
(deftest sum-list-box
  (sum-pin (axioms/row "sum-list" ["any" "box"]) [sr-box ss-box] (sum-colls (conj sum-small 2000) true)))
(deftest sum-list-any
  (sum-pin (axioms/row "sum-list" ["any" "any"])
           [(fn [c t] (sr-any c 0 t)) (fn [c t] (sr-any c 0.5 t)) (fn [c t] (ss-any c 0 t)) (fn [c t] (ss-any c 0.5 t))]
           (sum-colls (conj sum-small 2000) true)))

(defn kv [x] (conj [] x))                         ;; a vector the caller's scope keeps
(defn keeps1 [a] (count (kv a)))
(defn keeps2 [a] (+ (count (kv a)) (count (kv a))))
(defn keeps3 [a] (+ (count (kv a)) (+ (count (kv a)) (count (kv a)))))
(defn keeps26 [a]   ;; 26 calls in one scope, nested as keeps3
  (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (count (kv a)) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))))
(defn keeps27 [a]   ;; 27 calls in one scope, nested as keeps3
  (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (count (kv a)) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))))
(defn keeps28 [a]   ;; 28 calls in one scope, nested as keeps3
  (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (+ (count (kv a)) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))) (count (kv a))))

(deftest scope-keep
  (let [row (axioms/row "scope/keep" [])
        a (nth [3] 0)
        one (blocks-of kv a)
        over (fn [f k] (- (blocks-of f a) (* k one)))]
    (is (= 4 one) "kv: the [] root and the staging slot (both freed), the tail leaf and the root")
    (doseq [[f k] [[keeps1 1] [keeps2 2] [keeps3 3] [keeps26 26] [keeps27 27] [keeps28 28]]]
      (let [x (over f k)]
        (is (<= 0 x) (str k " kept: " x))
        (is (<= (* x (second (:blocks row))) (* k (first (:blocks row))))
            (str k " values kept into one scope: " x " blocks, over k times the row"))))
    (is (= 0 (over keeps1 1)) "the first value kept is the frame's own word")
    (is (= 1 (over keeps2 2)) "the second makes the keep block")
    (is (= 1 (over keeps3 3)) "the third goes in it")))

(defn carry [n a] (loop [i 0 s (kv a)] (if (< i n) (recur (inc i) s) (count s))))

(deftest scope-carry
  (let [row (axioms/row "scope/carry" [])
        a (nth [3] 0)
        one (blocks-of kv a)]
    (doseq [n [0 1 1000]]
      (let [x (- (:blocks (pin/measure (fn [] (carry n a)))) one)]
        (is (within? row x 0) (str n " trips: " x " blocks for the carry"))
        (is (pos? x) (str n " trips: the carry scope's keep block is read"))))))

;; U3 step 7's fresh seed (docs/type-system/U3-effects-ownership.md, amended 2026-12-16): THE OWNED LOOP ACCUMULATOR is
;; one the loop updates. carry only carries the vector its seed call answers, so it opens no builder for it; grows conjs
;; onto it and opens one, the builder's handle in class 3 as scope-builder-seeded reads it. On landing #18, scope-carry
;; read x 5 where its row is 1: the 4 blocks of a builder carry never writes, the handle among them.
(defn grows [n a] (loop [i 0 s (kv a)] (if (< i n) (recur (inc i) (conj s i)) (count s))))

(deftest scope-carry-opens-no-builder
  (let [a (nth [3] 0)
        k3 (class-of (pin/measure (call-of kv a)) 3)]
    (doseq [n [0 1 1000]]
      (is (= k3 (class-of (pin/measure (fn [] (carry n a))) 3)) (str n " trips: the carried vector gets no builder handle")))
    (is (= (+ k3 1) (class-of (pin/measure (fn [] (grows (nth [1] 0) a))) 3)) "a loop that conjs onto it gets one")))

(deftest scope-builder-empty
  (let [row (axioms/row "scope/builder" [])
        m (pin/measure (call-of mk (nth [0] 0)))
        x (- (:blocks m) (:blocks (axioms/row "vector" [])) (:blocks (axioms/row "scope/carry" [])))]
    (is (within? row x 0) (pr-str m))
    (is (= 5 (:blocks m)) (pr-str m))
    (is (= 1 (class-of m 3)) "the builder's handle, class 3")))

(defn grow-from [v n] (loop [i 0 w v] (if (< i n) (recur (inc i) (conj w i)) w)))

(deftest scope-builder-seeded
  (let [row (axioms/row "scope/builder" ["any"])
        zero (nth [0] 0)]
    ;; the copy is the kernel's (core.vs prog-h-cat -> rt-acc-cat, $pcat), its index an i32. Its own loop boxed each
    ;; index of 65,535 or more for rt-seqat: MEASURED on pmt9 and pmt10, 37,709 blocks at 100,000 items, 34,465 of them
    ;; class-3 boxes (U7 2.8, the seeding's index box). 1,057 items is the row's closest size in st14's table
    (doseq [v (map mk [0 5 33 1057 3000 33000 100000])]
      (let [m (pin/measure (fn [] (grow-from v zero)))
            x (- (:blocks m) (:blocks (axioms/row "scope/carry" [])))]
        (is (within? row x (count v)) (str (count v) " items seeded: " (pr-str (dissoc m :value))))
        (is (= 1 (class-of m 3))
            (str (count v) " items seeded: the builder's handle, class 3, and no box of an index"))))))

(defn let-unused [] (let [a []] 5))

(deftest scope-drop
  (let [row (axioms/row "scope/drop" [])
        m (pin/measure (fn [] (let-unused)))
        x (- (:blocks m) (:blocks (axioms/row "vector" [])))]
    (is (within? row x 0) (pr-str m))
    (is (= [[4 1 1] [7 1 1]] (:classes m)) "the root, and the sink its drop runs in (class 4): both freed")))

;; The loop local's init is a literal holding a non-constant, fresh by A1's reading, so A2 rewrites the conj to
;; rt-supersede. It was a call, `(fresh0)` of a defn answering []: since unit 3's step 7 (24b5a286db1, ad755feecb2) a
;; :fresh call seed is bound in front of the loop, so A2 sees a local and writes no supersede, and a vector seed is
;; taken as ZH's builder. MEASURED (2026-12-16, main 0f57675ede0 and #18's probe pair e0f73ed7c8570cb0, the same on
;; both): this loop 2,000 class-4 blocks a 1,000 trips, its twin seeded through a fn value (no A2) 1,000 — one sink a
;; trip over the conj's staging slot; `(fresh0)` read 2,000 on main and 1 on #18.
(defn supersedes [n] (loop [i 0 v [n]] (if (< i n) (recur (inc i) (conj v :k)) (count v))))

(deftest scope-supersede
  (let [row (axioms/row "scope/supersede" [])
        n 1000
        c4 (fn [k] (class-of (pin/measure (call-of supersedes k)) 4))
        sinks (- (c4 (nth [n] 0)) (c4 (nth [0] 0)) n)]  ;; class 4 a trip, less the conj's staging slot
    (is (<= sinks (* n (:blocks row))) (str sinks " sinks over " n " trips"))
    (is (pos? sinks) "the supersession's sink is read")))

;; U3 step 7 binds a fresh seed call once, in front of the loop (docs/type-system/U3-effects-ownership.md, amended
;; 2026-12-16); where ZH's run-time test sends the seed down the loop as written (a set: no builder), A2 still reads the
;; binding as fresh and supersedes, as on main. The reference is the same loop over a set it does not own (a
;; parameter), which A2 never supersedes; the difference, each at 1,000 trips less 0, is the supersession's sink, one
;; class-4 block a trip (u7 read 2,000 class-4 blocks per 1,000 trips on #18's probe pair against main's 3,000)
(defn set0 [] #{})
(defn set-owned [n] (loop [i 0 v (set0)] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn set-lent [s n] (loop [i 0 v s] (if (< i n) (recur (inc i) (conj v i)) (count v))))

(deftest scope-supersede-set-seed
  (let [n 1000
        c4 (fn [f] (class-of (pin/measure f) 4))
        owned (- (c4 (fn [] (set-owned (nth [n] 0)))) (c4 (fn [] (set-owned (nth [0] 0)))))
        lent (- (c4 (fn [] (set-lent #{} (nth [n] 0)))) (c4 (fn [] (set-lent #{} (nth [0] 0)))))
        x (- owned lent)]
    (is (<= (- n 1) x) (str x " sinks over " n " trips: the seed's supersession is read"))
    (is (<= x n) (str x " sinks over " n " trips: one a trip at most"))))

;; S6's box is the body's: a long on one branch meets a heap value on the other, so the definition answers in a handle
;; and boxes the long where the branches meet, called by name as through a fn value. A definition that answers raw
;; everywhere has no such box; the one its caller makes through a fn value is the call shape's, vs.cost.pin/call-shape
;; (U7 §7 Q10, ruling (ii)), pinned in u7_pin_test.vs.
(defn either [n v] (if (< n 5) (+ n 70000) v))   ;; a long, or the vector it was given
(defn either-nil? [n v] (nil? (either n v)))      ;; either by name, answering a boolean: no call shape's box
(defn- call2 [f a b] (fn [] (f a b)))

(deftest scope-box
  (let [row (axioms/row "scope/box" [])
        v (nth [[1 2 3]] 0)
        long-branch (pin/measure (call2 either-nil? (nth [1] 0) v))     ;; 70,001: past the permanent boxes
        heap-branch (pin/measure (call2 either-nil? (nth [9] 0) v))]
    (is (within? row (:blocks long-branch) 0) (pr-str long-branch))
    (is (= 1 (:blocks long-branch)) (pr-str long-branch))
    (is (= [3] (mapv first (:classes long-branch))) "a box, class 3")
    (is (= 0 (:blocks heap-branch)) (pr-str heap-branch))))

;; σ (§3 step 9, §7 Q1): what a definition's own module runs, read from the meter (vs.cost.pin/spent). A definition is
;; metered when its certificate bounds σ; these two have one because each declares a σ claim (generous: what is pinned
;; here is the ROW, against the measurement). Each is called through a fn value read at run time, so no caller inlines it.
(defn ^{:sigma '(<= (+ 1000 (* 100 n)))} trips [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn ^{:sigma '(<= 1000)} one-node [x] x)

(deftest sigma-node
  ;; a trip of `trips` is 10 charges of the row: its test (3 nodes), its recur and the recur's arguments (6), and the
  ;; trip's own; 1,000 more trips spend at most 10,000 of them
  (let [w (:sigma (axioms/row "sigma/node" []))
        f (nth [trips] 0)
        s (fn [n] (pin/spent (fn [] (f n))))
        d (- (s 2000) (s 1000))]
    (is (<= d (* 1000 10 w)) (str d " over 1,000 trips"))
    (is (pos? d) "a trip spends σ: the measurement sees it")
    (is (= (s 1000) (s 1000)) "a call's σ is the same every time")))

(deftest sigma-entry
  ;; one call of a definition of one node: the entry's row and that node's
  (let [e (:sigma (axioms/row "sigma/entry" []))
        w (:sigma (axioms/row "sigma/node" []))
        f (nth [one-node] 0)
        m (pin/spent (fn [] (f 5)))]
    (is (<= m (+ e w)) (str m))
    (is (pos? m) "a call spends σ: the measurement sees it")))

;; ── the vec-assoc and char-scan unit (U7 §2.8): the type predicates a stated kind decides, the vector builder's write
;; door, THE TEXT CURSOR's reads. MEASURED first on pmt9 (b557bbcbbca3e1eb), .work/st st9-st11, 2026-12-17 1:15-1:55 AM ET
(defn v-vq [v] (if (vector? v) 1 2))
(defn v-mq [s] (if (vs.core/rt-map? s) 1 2))
(deftest vector-pred
  (let [row (axioms/row "vector?" ["any"])]
    (is (= ["vector"] (:true-of row)))
    (doseq [v [[] [7 8] (mk 3) (mk 1000) (mk 40000)]]
      (let [x (pin/marginal (fn [] (v-vq v)))]
        (is (under? row x) (str (count v) " items: " (pr-str x)))
        (is (= 1 (v-vq v)) (str (count v) " items: a vector of the kind is a vector?"))))
    (doseq [y [{:a 1} "text" nil 5]]
      (is (under? row (pin/marginal (fn [] (v-vq y)))) (pr-str y)))))
(def ptexts [(apply str (repeat 1000 "a")) (apply str (repeat 1000 "\u00e9")) (apply str (repeat 500 "\uD83D\uDE00")) "" (apply str (repeat 70000 "x"))])
(deftest rt-map-pred
  (let [row (axioms/row "rt-map?" ["any"])]
    (is (= ["text"] (:false-of row)))
    (doseq [s ptexts]
      (is (under? row (pin/marginal (fn [] (v-mq s)))) (str (count s) " chars"))
      (is (= 2 (v-mq s)) (str (count s) " chars: a text is no map")))))
;; vec-assoc's transient arm: (assoc v k x) in a loop over a vector, ZH's builder and its write door
(defn va-loop [v n] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) i)) (count v))))
(defn va-big-loop [v n] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) (+ 100000 i))) (count v))))
(defn va-dbl-loop [v n] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (rem i 1000) (+ 0.5 i))) (count v))))
(defn va-far-loop [v n] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v (+ 65536 (rem i 1000)) i)) (count v))))
(defn va-push-loop [v n] (loop [i 0 v v] (if (< i n) (recur (inc i) (assoc v i i)) (count v))))
(deftest assoc-vector-raw
  (let [row (axioms/row "assoc!-vector" ["any" "raw" "raw"]) v (mk 1000) w (mk 70000) e (mk 0)]
    (doseq [[nm f] [["below" (fn [j] (va-loop v j))] ["a value past 65,535" (fn [j] (va-big-loop v j))]
                    ["a double" (fn [j] (va-dbl-loop v j))] ["an index past 65,535" (fn [j] (va-far-loop w j))]
                    ["a push a trip" (fn [j] (va-push-loop e j))]]
            n [1000 20000]]
      (let [d (alloc-more f n)]
        (is (<= (:blocks d) (* n (:blocks row))) (str nm ", " n " more trips: " (pr-str d)))))))
(defn v-tab [s] (if (< 0 (vs.core/num-long (vs.core/rt-text-ascii-base s))) 1 2))
(deftest text-ascii-base
  (let [row (axioms/row "text-ascii-base" ["any"])]
    (doseq [s ptexts]
      (is (under? row (pin/marginal (fn [] (v-tab s)))) (str (count s) " chars")))))
(defn v-miss [s i] (vs.core/prog-h-text-miss! s i))
(deftest text-miss
  (doseq [[s i] [["abc" 5] ["abc" 1] ["" 0] [(apply str (repeat 1000 "a")) 1000]]]
    (is (= :thrown (try (v-miss s i) (catch :default e :thrown))) (str (count s) " chars at " i ": it returns on no path"))))
(defn v-cc [c] (if (< 0 (vs.core/num-long (vs.core/rt-ch-code c))) 1 2))
(deftest ch-code
  (let [row (axioms/row "ch-code" ["any"])]
    (doseq [c [\a \u00e9 (nth (nth ptexts 2) 0) (nth (nth ptexts 2) 1)]]
      (is (under? row (pin/marginal (fn [] (v-cc c)))) (pr-str c)))))
(defn long-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (vs.core/num-long (rem i 1000)))) (< a 0))))
(defn int-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (vs.core/num-int? (rem i 1000)) (inc a) a)) (< a 0))))
(defn eq-loop [n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (if (= (rem i 7) 3) (inc a) a)) (< a 0))))
;; the scoreboard's char-scan: over an ASCII text THE TEXT CURSOR's arm (u8, long, int?, =), over any other its nth arm
(defn cs-loop [s n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (.charAt ^String s (rem i 1000)) \a) (inc acc) acc)) acc)))
(deftest long-raw (raw-pin (axioms/row "long" ["raw"]) long-loop) (raw-pin (axioms/row "long" ["raw"]) (fn [n] (cs-loop (nth ptexts 0) n))))
(deftest int-raw (raw-pin (axioms/row "int?" ["raw"]) int-loop) (raw-pin (axioms/row "int?" ["raw"]) (fn [n] (cs-loop (nth ptexts 0) n))))
(deftest u8-raw (raw-pin (axioms/row "u8" ["raw"]) (fn [n] (cs-loop (nth ptexts 0) n))))
(deftest eq-raw
  (let [row (axioms/row "=" ["raw" "raw"])]
    (raw-pin row eq-loop)
    (raw-pin row (fn [n] (cs-loop (nth ptexts 0) n)))))
(defn v-nt [s i] (sink (nth s i)))
(deftest nth-text-box
  (let [row (axioms/row "nth-text" ["any" "box"]) rr (axioms/row "rem" ["box" "box"]) er (axioms/row "=" ["raw" "raw"])]
    (doseq [s (take 3 ptexts) i [0 1 999]]
      (is (under? row (pin/marginal (fn [] (v-nt s i)))) (str (count s) " chars at " i)))
    (doseq [s (take 3 ptexts) n [1000 20000]]
      (let [d (alloc-more (fn [j] (cs-loop s j)) n)]
        (is (<= (:blocks d) (* n (+ (:blocks row) (:blocks rr) (:blocks er)))) (str (count s) " chars, " n " more trips: " (pr-str d)))))))
;; the nth door at the call over a text, its index a rem bound first and held raw (analyzer.vs gd-nth-form)
(defn ntr-loop [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (vs.core/num-long (vs.core/rt-ch-code (nth s (rem i 1000)))))) (< a 0))))
(deftest nth-text-raw
  (let [row (axioms/row "nth-text" ["any" "raw"]) cr (axioms/row "ch-code" ["any"])]
    (doseq [s (take 3 ptexts) n [1000 20000]]
      (let [d (alloc-more (fn [j] (ntr-loop s j)) n)]
        (is (<= (:blocks d) (* n (+ (:blocks row) (:blocks cr)))) (str (count s) " chars, " n " more trips: " (pr-str d)))))))

;; ── the table and this file name each other ─────────────────────────────────────────────────────────────────────
(def pinned
  ["vector-empty" "conj-any-raw" "conj-any-box" "conj-any-any" "count-any" "fn-closure"
   "lt-raw" "gt-raw" "le-raw" "ge-raw" "add-raw" "sub-raw" "mul-raw" "inc-raw" "dec-raw" "quot-raw" "rem-raw"
   "bit-and-raw" "bit-or-raw" "bit-xor-raw"
   "add-box" "sub-box" "mul-box" "inc-box" "dec-box" "quot-box" "rem-box" "bit-and-box" "bit-or-box" "bit-xor-box"
   "lt-box" "gt-box" "le-box" "ge-box" "identical-any" "even-raw" "even-box" "str-text-raw" "count-text"
   "map-empty" "assoc-map-raw" "count-map" "scope-map-builder"
   "scope-keep" "scope-carry" "scope-builder-empty" "scope-builder-seeded" "scope-drop" "scope-supersede" "scope-box"
   "sigma-node" "sigma-entry"
   "get-map-kw" "get-map-int" "nth-vector" "deref-atom" "aget-longs" "aset-longs"
   "reset-atom" "vector-two-any" "vector-two-raw" "map-two-any" "map-two-raw" "get-record" "record-two-raw"
   "sum-vector-raw" "sum-vector-box" "sum-vector-any" "sum-list-raw" "sum-list-box" "sum-list-any"
   "vector-pred" "rt-map-pred" "assoc-vector-raw" "text-ascii-base" "text-miss" "ch-code" "long-raw" "int-raw" "u8-raw"
   "eq-raw" "nth-text-box" "nth-text-raw"])

;; the table's id is taken over every row's text, which vs.cost.axioms escapes and refuses outside printable ASCII, and
;; a pair whose table does not escape refuses every certificate it writes (MEASURED 2026-12-16, probe pair pmt7: an em
;; dash in the assoc! row's :why; gate 22 read 8,820 absent and 0 certified, and this file walled at its compile). A
;; program reads the rows from source, so this runs on the pair before the one that bakes them
(deftest the-table-has-an-id
  (is (str/starts-with? (axioms/axioms-id) "sha256:")))

(deftest every-row-is-pinned-here
  (is (= (set (map (fn [[_ row]] (:pin row)) axioms/rows))
         (set (map (fn [nm] (str "u7_axiom_pins_test/" nm)) pinned))))
  (is (= (count axioms/rows) (count pinned)) "one pin a row")
  ;; and each name is a deftest of this file, as its source reads
  (let [me (slurp "test/vs/u7_axiom_pins_test.vs")]
    (doseq [nm pinned]
      (is (or (str/includes? me (str "\n(deftest " nm " ")) (str/includes? me (str "\n(deftest " nm "\n"))) nm))))
