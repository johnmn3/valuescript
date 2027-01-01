(ns read-door-runs-test
  "The reads of read_door_test.vs in a slab that holds runs without a page (alloc.vs NO_PAGE_ANY_OFF): a window and a text
   past 1 MiB. Every slot a door reads there asks first whether its region holds a page (program_runtime.vs $kw_slot,
   $get_long, $pm_nth_ix, $vnth_fast); in a slab without such a run no read does. The same reads before and after, of
   values built before and after, the large text among them."
  (:require [clojure.test :refer [deftest is]]))

(def ANY 8704)   ;; header cell NO_PAGE_ANY_OFF: not 0 once such a run exists
(defn run-made? [] (not= 0 (mmap/i32 ANY)))

(defrecord Two [a b])

(defn value-of
  "element i: a small number, a large one, a fraction, a text, a vector, a map, nil, or big"
  [i big]
  (case (rem i 8) 0 i 1 (+ i 100000) 2 (+ i 0.5) 3 (str "s" i) 4 [i] 5 {:i i} 6 nil 7 (if (contains? #{7 31 47 1031 1095} i) big :none)))

(defn made [n big]
  (let [is (range n) vs (mapv (fn [i] (value-of i big)) is)]
    {:n n :v vs :m (zipmap is vs) :k (zipmap (map (fn [i] (keyword (str "k" i))) is) vs)
     :r (mapv (fn [i] (->Two (value-of i big) (value-of (inc i) big))) is)}))

(defn a-of [m] (:a m))
(defn b-of [m] (:b m))
(defn look [m k d] (get m k d))
(defn k31 [m] (:k31 m))

(defn wrong
  "the reads of x that do not answer the value written: [how index]"
  [{:keys [n v m k r]} big]
  (loop [i 0 bad []]
    (if (< i n)
      (let [e (value-of i big) kw (keyword (str "k" i))]
        (recur (inc i)
               (cond-> bad
                 (not= e (nth v i)) (conj [:nth i])
                 (not= e (v i)) (conj [:call i])
                 (not= e (get v i)) (conj [:get i])
                 (not= e (get m i)) (conj [:int-key i])
                 (not= e (get k kw)) (conj [:keyword i])
                 (not= :no (look m (+ i n) :no)) (conj [:absent i])
                 (not= :no (look k :absent :no)) (conj [:absent-keyword i])
                 (not= e (a-of (nth r i))) (conj [:field i])
                 (not= (value-of (inc i) big) (b-of (nth r i))) (conj [:field-b i]))))
      (cond-> bad (and (> n 31) (not= big (k31 k))) (conj [:k31])))))

(def SIZES [1 32 33 64 1100])

(deftest the-same-reads-beside-a-run-without-a-page
  (let [small "in place of the large text"
        before (mapv (fn [n] (made n small)) SIZES)]
    (is (= [] (mapcat (fn [x] (wrong x small)) before)))
    (let [w (mmap/reserve! 65536)
          big (apply str (repeat 20000 "a line of an ordinary text, sixty-four characters with its end.\n"))
          after (mapv (fn [n] (made n big)) SIZES)]
      (is (pos? w))
      (is (run-made?))
      (is (= 1280000 (count big)))
      (is (= [] (mapcat (fn [x] (wrong x small)) before)) "values built before the run")
      (is (= [] (mapcat (fn [x] (wrong x big)) after)) "values built after it, the text in some"))))
