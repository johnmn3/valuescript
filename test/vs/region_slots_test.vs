(ns region-slots-test
  "What reads a page by an address asks the kernel first whether the region holds a page (alloc.vs NO_PAGE_OFF, WINDOW_OFF).
   All but the last test need a program in which no region was given back yet; the last gives a large binary back."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bin]
            [vs.base.region :as region]))
(def ^:private MIB 1048576)
(def ^:private QUARTER (bin/join (repeat 1024 (bin/of-ints (range 256)))))   ;; 256 KiB
(defn- large "a binary of n bytes, the byte at i is i mod 256" [n]
  (let [k (quot n (count QUARTER))]
    (bin/join (conj (vec (repeat k QUARTER)) (bin/slice QUARTER 0 (- n (* k (count QUARTER))))))))
;; ── a slot that names a place inside a window ─────────────────────────────────────────────────────────
;; A slot is a page's id (16 bytes) and an address. The address is the one its writer gave the block; the reader looks
;; there first and goes by the id when the page is not there. The place may lie in a window of the reader's, or past the end
;; of the file mapped there. The sums of a vector and of a list of numbers read their slots themselves (core.vs
;; prog-h-vd-run, prog-h-ld-sum). MEASURED on the pair 12eacccabeb68a19: both sums took the window's numbers, 4040820 for
;; 4000820; past a mapped file's end the vector's ended the program (SIGBUS under vs-eve-host).
;; Here the slots of an ordinary value get such addresses, their ids as they are, and a page tier serves the pages by id.
(defn- base-of [r] (+ 65536 (* r MIB)))
(defn- region-of [a] (quot (- a 65536) MIB))
(defn- file-path "a new file's path under vs-eve-host, with EVE_DISK_TEST_STATE a folder below its --eve-root; elsewhere no file can be mapped" [n]
  (when (System/getenv "VS_EVE_DOORBELL") (some-> (System/getenv "EVE_DISK_TEST_STATE") (str n (System/currentTimeMillis)))))
(defn- named "the address slot s names" [s] (mmap/i32 (+ s 16)))
(defn- elements "the slots of the n elements of the leaf that slot s names" [s n] (mapv (fn [k] (+ (named s) 265 (* 64 k))) (range n)))
(defn- vector-slots "{:walk the slots of v's nodes, :numbers those of its elements}; v has 33 to 64 of them" [v]
  (let [r (vs.core/rt-addr v) tail (+ r 273) trie (+ r 337) tl (mmap/i32 (+ r 265))
        leaf (if (< (mmap/i32 (+ r 261)) 5) trie (+ (named trie) 265))]
    {:walk (vec (distinct [tail trie leaf])) :numbers (into (elements leaf 32) (elements tail tl))}))
(defn- list-slots "the same of a list" [l]
  (let [nodes (loop [s (+ (vs.core/rt-addr l) 261) n (count l) o []] (if (= n 0) o (recur (+ (named s) 261) (- n 1) (conj o s))))]
    {:walk nodes :numbers (mapv (fn [s] (+ (named s) 325)) nodes)}))
(defn- copy! "the region at a to the one at b" [a b]
  (loop [i 0] (when (< i MIB) (mmap/i32! (+ b i) (mmap/i32 (+ a i))) (recur (+ i 4)))))
(defn- point-at!
  "the slots of ss name the same places of regions from k on, one for each region they named; when copied is true, there
   lie the same bytes but 1,000 more in every number. The regions they named"
  [ss k copied]
  (let [all (into (:walk ss) (:numbers ss))
        from (vec (distinct (map (fn [s] (region-of (named s))) all)))
        by (into {} (map-indexed (fn [i r] [r (* MIB (- (+ k i) r))]) from))
        boxes (mapv named (:numbers ss))]
    (doseq [s all] (let [a (named s)] (mmap/i32! (+ s 16) (+ a (get by (region-of a))))))
    (when copied
      (doseq [r from] (copy! (base-of r) (+ (base-of r) (get by r))))
      (doseq [b boxes] (let [p (+ b 16 (get by (region-of b)))] (mmap/i32! p (+ 1000 (mmap/i32 p))))))
    from))

(def ^:private NUMBERS (range 100001 100041))
(defn- right-sum [x what] (is (= 4000820 (reduce + 0 x)) (str "the sum, " what)))
(defn- right-numbers [x what] (is (= (vec NUMBERS) (vec x)) (str "the numbers, " what)))

(defn- serving
  "calls f while a page tier serves the pages of these regions by their ids, each a copy; the copies leave memory after it,
   since the pages they were made of go on being written"
  [regions f]
  (let [ids (into {} (map (fn [r] [(vs.core/rt-page-cid-at r) r])) regions)
        served (atom [])
        w (+ 1 (region-of (mmap/reserve! (* MIB (+ 1 (count regions))))))]   ;; a window's first region holds no page
    (vs.core/rt-page-tier! (fn [id] (when-let [r (get ids id)]
                                      (let [b (base-of (+ w (count (deref served))))] (copy! (base-of r) b) (swap! served conj b) b))))
    (try (f) (finally (vs.core/rt-page-tier! nil) (doseq [b (deref served)] (vs.core/rt-region-evict! b))))))
(defn- sums-and-numbers "of a vector and of a list whose slots name places in the window at w" [w copied]
  (let [v (vec NUMBERS) l (apply list NUMBERS) k (+ 1 (region-of w))
        r (into (point-at! (vector-slots v) k copied) (point-at! (list-slots l) (+ k 8) copied))]
    (serving (distinct r) (fn [] (right-sum v "a vector") (right-sum l "a list")
                                 (right-numbers v "a vector") (right-numbers l "a list")))))

;; ── the doors of one read ──
;; A record's field, a map's keyword and integer, a vector's index: each has a row that reads its slots itself
;; (program_runtime.vs $pm_get_door, $get_long, $pm_nth_ix, $pm_nth_door). A slot whose place holds no page is not theirs: it
;; is asked for by its page's id, and here nobody serves one, so :asked is the answer. These come before the first page tier
;; of the program, since the doors stand aside once the page tier has served a page.
(defrecord Row [a b])
(defn- kw-a [m] (:a m))
(defn- int-at [m i] (loop [j i r nil] (if (< j (+ i 1)) (recur (inc j) (get m j)) r)))
(defn- ix-at [v i] (loop [j i r nil] (if (< j (+ i 1)) (recur (inc j) (nth v j)) r)))
(defn- nth-at [v i] (nth v i))
(defn- entry-slots "of a map of one entry: its node's slot and its value's" [m]
  (let [root (+ (vs.core/rt-addr m) 261) kv (+ (named root) 285)]
    {:walk [root] :numbers [(+ kv 8 (mmap/i32 kv))]}))
(defn- field-slot "of a record's first field" [r]
  (let [a (vs.core/rt-addr r)] {:walk [] :numbers [(+ a 256 (mmap/i32 (+ (mmap/i32 (+ a 260)) 277)))]}))
(defn- leaf-slots "of a vector of at most 32 numbers" [v]
  (let [tail (+ (vs.core/rt-addr v) 273)] {:walk [tail] :numbers (elements tail (count v))}))
(defn- read-of "f's answer, or :asked when a page was asked for by its id" [f]
  (try (f) (catch Exception e (if (re-find #"is not resident" (str (ex-message e))) :asked (throw e)))))
(defn- one-read-each "of values whose slots name places in the window at w" [w copied]
  (let [n (first NUMBERS)
        rows [["a record's keyword" (->Row n nil) field-slot kw-a]
              ["a map's keyword" (into {} [[:a n]]) entry-slots kw-a]
              ["a map's integer" (into {} [[7 n]]) entry-slots (fn [m] (int-at m 7))]
              ["a vector's raw index" (into [] [n]) leaf-slots (fn [v] (ix-at v 0))]
              ["a vector's index" (into [] [n]) leaf-slots (fn [v] (nth-at v 0))]]]
    (doseq [[i [what x slots f]] (map-indexed vector rows)]
      (f x)
      (is (= n (f x)) what)
      (let [ss (slots x) was (mapv (fn [s] [s (named s)]) (into (:walk ss) (:numbers ss)))]
        (point-at! ss (+ 1 (* 3 i) (region-of w)) copied)
        (is (= :asked (read-of (fn [] (f x)))) (str what ", its slots moved"))
        ;; the addresses put back before x is let go: letting a record go reads its field's address as it stands
        ;; (test/xfail/persistence-tiers/moved_slot_release_test.vs)
        (doseq [[s a] was] (mmap/i32! (+ s 16) a))))))

(deftest one-read-by-a-slot-that-names-a-place-inside-a-window
  (one-read-each (mmap/reserve! (* 17 MIB)) true))

(deftest one-read-by-a-slot-that-names-a-place-past-a-mapped-files-end
  (when-let [path (file-path "/region-reads-")]
    (one-read-each (:addr (region/map-file! path (* 17 MIB) {:create? true :min 4096})) false)))

(deftest a-slot-that-names-a-place-inside-a-window
  (sums-and-numbers (mmap/reserve! (* 17 MIB)) true))

(deftest a-slot-that-names-a-place-past-a-mapped-files-end
  (if-let [path (file-path "/region-slots-")]
    (sums-and-numbers (:addr (region/map-file! path (* 17 MIB) {:create? true :min 4096})) false)
    (is (thrown? Exception (region/map-file! "/none" MIB)) "no host that maps files")))

(deftest sums-beside-a-large-binary
  (let [b (large (* 24 MIB))]
    (is (= 4000820 (reduce + 0 (vec NUMBERS)) (reduce + 0 (apply list NUMBERS))))
    (is (= (* 24 MIB) (count b)))))
