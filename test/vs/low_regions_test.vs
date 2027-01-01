;; vs-test-timeout: 180
(ns low-regions-test
  "THE LOW REGIONS (alloc.vs claim_low; docs/memory-model.md): a program's data lies in region 16 and nothing wrote the 16
   MiB below it, so the kernel's bookkeeping and the windows (mmap/reserve! n) take regions 1-15 before the memory grows.

   MEASURED before (pair of 5febf4addbf): every such region lay above the data. Pinned here: where they lie, that each is
   given out once however many threads ask and is as empty as a fresh one, that a claim past the fifteenth goes on above,
   and that an index into a text stays an index when it is the address of such a region's bytes, whatever the bytes look
   like (an index is unboxed by the word at its address). low_regions_array_test.vs has the same for an array, and
   test/hosts/session/low_regions_const.vs for a constant.
   The race needs workers: vs run --workers 4 test/vs/low_regions_test.vs"
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bin]
            [vs.base.net.pages :as pages]))

(def REGION 1048576)
(def LOW-END 16842752)   ;; region 16's base (alloc.vs LOW_END)
(def TOP 188)            ;; header cell LOW_TOP_OFF: regions 1 .. its value - 1 are free
(def PAGE 1346455365)    ;; 'PAGE': the first word of an allocator page
(def EH1 1412515909)     ;; 'EH1T': the first word of an instance's allocator bookkeeping (alloc.vs)

(defn low? [a] (and (<= 1114112 a) (< a LOW-END)))
(defn top [] (mmap/i32 TOP))

(defn tables-above
  "the regions past the data's that hold a table of the kernel's: an instance's bookkeeping, or a region a header cell
   names by its base that is no allocator page — [slot cell], cell 0 for an instance's"
  []
  (let [n (vs.core/rt-region-ctr)
        named (vec (for [c (range 4 65536 4)
                         :let [v (mmap/i32 c) k (quot (- v 65536) REGION)]
                         :when (and (< LOW-END v) (= 0 (rem (- v 65536) REGION)) (< k n) (not= PAGE (mmap/i32 v)))]
                     [k c]))
        own (vec (for [k (range 17 n) :when (= EH1 (mmap/i32 (+ 65536 (* k REGION))))] [k 0]))]
    (into own named)))

(def at-start (tables-above))

(deftest a-program-starts-with-its-bookkeeping-below-its-data
  (is (= [] at-start)))

;; The region list is made when a region first goes back: here the region of a page that is not the one asked for. (A window
;; made it too until 2026-12-26, when the windows' record moved out of the list's region into the slab's header.)
(defn give-a-region-back! []
  (let [root (:root (pages/write-pages {:a [1 2 3]} #{} (bin/of-ints (range 32))))]
    (pages/install! (fn [_] "AAAA"))
    (try (pages/root-value root) (catch :default _ nil) (finally (pages/install! nil)))))

(deftest the-kernels-tables-lie-below-the-data
  (let [a (atom [0])]
    (dotimes [i 10] (swap! a conj i))
    (is (= 11 (count @a)))
    (is (pos? (mmap/reserve! 65536)))
    (give-a-region-back!)
    (doseq [[what cell] [["the readers' ring" 472] ["the zero queue" 804] ["the region list" 176]]]
      (is (low? (mmap/i32 cell)) (str what " at " (mmap/i32 cell))))))

;; bytes that look like a string leaf, a boxed long and a boxed double, in a window
(def w (mmap/reserve! 900000))
(def as-leaf (+ w 4096))
(def as-long (+ w 8192))
(def as-double (+ w 12288))
(defn plant! []
  (mmap/i32! as-leaf 2610732338) (mmap/i32! (+ as-leaf 16) 3) (mmap/i32! (+ as-leaf 24) 6513249)
  (mmap/i32! as-long -791621423) (mmap/i32! (+ as-long 16) 77)
  (mmap/i32! as-double -151587082) (mmap/f64! (+ as-double 16) 2.5))

(defn text-of
  "the letters a..p over and over, n characters or more"
  [n]
  (loop [s "abcdefghijklmnop"] (if (< (count s) n) (recur (str s s)) s)))

(defn letter [i] (nth [\a \b \c \d \e \f \g \h \i \j \k \l \m \n \o \p] (rem i 16)))
(defn char-at [s i] (.charAt s i))
(defn letters-from [s i n] (loop [i i k 0 acc []] (if (< k n) (recur (inc i) (inc k) (conj acc (.charAt s i))) acc)))

(deftest an-index-that-is-such-an-address-is-an-index
  (plant!)
  (is (low? w))
  (let [s (text-of (+ as-double 4096))]
    (doseq [a [as-leaf as-long as-double]
            :let [i (+ a 0) c (letter i)]]
      (testing (str "the index " a)
        (is (= [c c c c] [(char-at s i) (.charAt s i) (nth s i) (get s i)]))
        (is (= [c (letter (inc i))] (letters-from s i 2)))
        (is (= (str c (letter (inc i))) (subs s i (+ i 2))))
        (let [head (subs s 0 i) k (count head)]
          (is (= [i true (str i) (inc i) c] [k (= k i) (str k) (inc k) (.charAt s k)]))
          (is (= i (.indexOf (str head "Z") "Z")))
          (is (= i (str/index-of (str head "Z") "Z"))))))))

(defn fill! [a n] (loop [i 0] (if (< i n) (do (mmap/i64! (+ a (* 8 i)) (+ 7 (* 31 (+ a i)))) (recur (inc i))) n)))
(defn wrong
  "how many of the n words from a are not what fill! wrote, and how many are not zero"
  [a n]
  (loop [i 0 bad 0 set 0]
    (if (< i n)
      (let [x (mmap/i64 (+ a (* 8 i)))]
        (recur (inc i) (if (= x (+ 7 (* 31 (+ a i)))) bad (inc bad)) (if (= x 0) set (inc set))))
      [bad set])))

(deftest each-region-is-given-out-once-and-the-sixteenth-lies-above
  (let [words 114688   ;; 917,504 bytes: a one-region window's
        free (dec (top))
        take-five (fn [] (loop [k 0 out []]
                           (if (< k 5)
                             (let [a (mmap/reserve! 900000) fresh (second (wrong a words))]
                               (fill! a words)
                               (recur (inc k) (conj out [a fresh])))
                             out)))
        got (vec (mapcat deref (mapv (fn [_] (future (take-five))) (range 4))))
        ws (mapv first got)]
    (is (< 0 free 15))
    (is (= 20 (count (set ws))))
    (testing "all of them empty when given out" (is (= (repeat 20 0) (map second got))))
    (testing "the regions below the data are used up, and the rest lie past it"
      (is (= 1 (top)))
      (is (< 0 (count (filter low? ws)) 16))
      (is (every? (fn [a] (or (low? a) (< (+ LOW-END REGION) a))) ws)))
    (testing "each holds what its taker wrote"
      (is (= (repeat 20 0) (map (fn [a] (first (wrong a words))) ws))))
    (testing "and no table lies in one of them"
      (is (= #{} (set (filter (set (map (fn [a] (- a 65536)) ws)) (map (fn [c] (mmap/i32 c)) [472 804 176]))))))))
