(ns region-runs-test
  "A block past 960 KB is a run of whole 1 MiB regions without a page header (alloc.vs claim_regions). The walks that go by
   region index ask THE REGIONS THAT HOLD NO PAGE (alloc.vs NO_PAGE_OFF) before they read a region's first word, so a page
   whose bytes a program also keeps in memory, as the page writer and the page reader do, is counted once. MEASURED on the
   pair 0b0cd587efd67929: 2 regions answered the id of one page after its text had been decoded, 6 once a binary held it twice.
   The tests of large texts and binaries check that they keep their bytes; they passed before the change too."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bin]
            [vs.base.net.pages :as pages]))

(def ^:private MIB 1048576)
(def ^:private HEAD 24)                       ;; a leaf's bytes begin 24 bytes into its first region
(def ^:private QUARTER (bin/join (repeat 1024 (bin/of-ints (range 256)))))   ;; 256 KiB

(defn- regions [] (:regions (pages/stats)))
(defn- cid-of [k] (vs.core/rt-page-cid-at k))
(defn- ids "{page id: how many regions answer it}" [] (frequencies (keep cid-of (range (regions)))))

(deftest a-page-kept-in-memory-is-counted-once
  (let [cid (some cid-of (range 16 (regions)))
        whole (bin/from-b64 (vs.core/rt-page-text cid 0 MIB))]
    (is (= MIB (count whole)))
    (is (= 1 (get (ids) cid)) "its text decoded")
    (let [twice (bin/join [(bin/slice QUARTER 0 (- MIB HEAD 786432)) QUARTER QUARTER QUARTER whole whole])]
      (is (= 1 (get (ids) cid)) "a binary that holds it")
      (is (= #{1} (set (vals (ids)))) "every page of the slab has an id of its own")
      (is (= whole (bin/slice twice (- MIB HEAD) (- (* 2 MIB) HEAD)))))))

;; ── large texts and binaries keep their bytes ────────────────────────────────────────────────────────────────────────
(defn- large "a binary of n bytes, the byte at i is i mod 256" [n]
  (let [k (quot n (count QUARTER))]
    (bin/join (conj (vec (repeat k QUARTER)) (bin/slice QUARTER 0 (- n (* k (count QUARTER))))))))
(defn- kept? [b n]
  (and (= n (count b))
       (loop [at 0]
         (if (>= at n)
           true
           (let [to (min n (+ at (count QUARTER)))]
             (if (= (bin/slice b at to) (bin/slice QUARTER 0 (- to at))) (recur to) false))))))

(defn- small-blocks "n small values of several sizes, all held: every size class of small blocks asks for more pages" [n]
  (mapv (fn [i] [(+ i 100000) (str "k" i) {:i i} (list i (+ i 0.5))]) (range n)))
(defn- right? [vs]
  (loop [i 0] (cond (= i (count vs)) true
                    (= (nth vs i) [(+ i 100000) (str "k" i) {:i i} (list i (+ i 0.5))]) (recur (inc i))
                    :else false)))

(def ^:private SIZES                          ;; to either side of the byte a second region begins at, of 1 MiB, and several MiB
  [983040 (- MIB HEAD 1) (- MIB HEAD) (- MIB HEAD -1) (- MIB 1) MIB (+ MIB 1) (- (* 2 MIB) HEAD) (+ (* 3 MIB) 7) (* 8 MIB)])

(deftest a-binary-over-1-mb-stays-as-it-was-while-blocks-are-allocated
  (doseq [n SIZES]
    (let [b (large n) held (small-blocks 4000)]
      (is (kept? b n) (str "a binary of " n " bytes"))
      (is (right? held) (str "the values made beside a binary of " n " bytes")))))

(deftest a-text-over-1-mb-stays-as-it-was-while-blocks-are-allocated
  (let [line "a line of an ordinary text, sixty-four characters with its end.\n"]
    (is (= 64 (count line)))
    (doseq [n [16384 65536]]
      (let [t (apply str (repeat n line)) held (small-blocks 4000)]
        (is (= (* 64 n) (count t)))
        (is (every? (fn [i] (= line (subs t (* 64 i) (* 64 (inc i))))) (range 0 n 97)) (str "a text of " n " lines"))
        (is (right? held))))))

(deftest made-and-let-go-one-after-the-other
  (is (= 0 (reduce (fn [bad i] (let [n (+ (* 2 MIB) i) b (large n) held (small-blocks 500)]
                                 (if (and (kept? b n) (right? held)) bad (inc bad))))
                   0 (range 30)))))

(deftest beside-threads-that-allocate
  ;; three threads fill size classes while this one makes, reads and lets go binaries of 2 to 5 MiB
  (let [ws (mapv (fn [w] (future (loop [n 0 ok true] (if (and ok (< n 20)) (recur (inc n) (right? (small-blocks 1500))) ok)))) (range 3))
        bad (reduce (fn [bad i] (let [n (+ (* (+ 2 (rem i 4)) MIB) (* 13 i)) b (large n) held (small-blocks 300)]
                                  (if (and (kept? b n) (right? held)) bad (conj bad i))))
                    [] (range 12))]
    (is (= [] bad))
    (is (= [true true true] (mapv deref ws)))))
