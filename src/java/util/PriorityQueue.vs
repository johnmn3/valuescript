(ns java.util.PriorityQueue
  "java.util.PriorityQueue — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): the JDK's binary heap — offer sifts up,
   poll / remove sift down, the collection constructor heapifies — in the same array order as the JDK's, so
   iteration, toArray and toString show the JDK's heap layout. Natural order or a comparator (a ValueScript fn or a
   Comparator shim); nil elements are NullPointerException. The heap lives in an atom (mutable, as the JDK's)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]
            [java.util.Iterator :as it]
            [java.util.NoSuchElementException]))

(defn -st [this] (deref (i/field this :state)))
(defn -cmp [st a b] (ac/-compare-with (get st :cmp) a b))

(defn -sift-up
  "the heap q with x placed from slot k upward"
  [st q k x]
  (loop [q q k k]
    (if (> k 0)
      (let [p (quot (- k 1) 2) e (nth q p)]
        (if (>= (-cmp st x e) 0) (assoc q k x) (recur (assoc q k e) p)))
      (assoc q k x))))

(defn -sift-down
  "the heap q (n live slots) with x placed from slot k downward"
  [st q k x n]
  (let [half (quot n 2)]
    (loop [q q k k]
      (if (< k half)
        (let [child (+ (* 2 k) 1)
              right (+ child 1)
              pick  (if (and (< right n) (> (-cmp st (nth q child) (nth q right)) 0)) right child)
              c     (nth q pick)]
          (if (<= (-cmp st x c) 0) (assoc q k x) (recur (assoc q k c) pick)))
        (assoc q k x)))))

(defn -stays-down?
  "would the JDK's siftDown leave x at slot k (no child of k orders before it)"
  [st q k x n]
  (if (>= k (quot n 2))
    true
    (let [child (+ (* 2 k) 1)
          right (+ child 1)
          pick  (if (and (< right n) (> (-cmp st (nth q child) (nth q right)) 0)) right child)]
      (<= (-cmp st x (nth q pick)) 0))))

(defn -offer! [this x]
  (when (nil? x) (i/throw! "java.lang.NullPointerException" nil))
  (swap! (i/field this :state)
         (fn [st] (let [q (get st :q) n (count q)] (assoc st :q (-sift-up st (conj q x) n x)))))
  true)

(defn -remove-at!
  "removes slot k (the JDK's removeAt)"
  [this k]
  (swap! (i/field this :state)
         (fn [st]
           (let [q (get st :q) s (- (count q) 1)]
             (if (= s k)
               (assoc st :q (pop q))
               (let [moved (nth q s)
                     q1    (pop q)]
                 ;; the JDK sifts the moved element down, and up when it stayed (es[i] == moved)
                 (assoc st :q (if (-stays-down? st q1 k moved s)
                                (-sift-up st q1 k moved)
                                (-sift-down st q1 k moved s))))))))
  nil)

(defn -poll! [this]
  (let [q (get (-st this) :q)]
    (if (empty? q) nil (let [x (nth q 0)] (-remove-at! this 0) x))))

(defn -heapify [st xs]
  (let [n (count xs)]
    (loop [k (- (quot n 2) 1) q (vec xs)]
      (if (< k 0) q (recur (- k 1) (-sift-down st q k (nth q k) n))))))

(defn -new [cmp xs]
  (doseq [x xs] (when (nil? x) (i/throw! "java.lang.NullPointerException" nil)))
  (let [st {:cmp cmp :q []}]
    (i/new-opaque "java.util.PriorityQueue" {:state (atom (assoc st :q (-heapify st xs)))})))

(defn -comparator? [x]
  (or (fn? x) (and (ac/-shim? x) (ac/-has-method? x "compare") (not (ac/-has-method? x "toArray")))))

(defn -remove-element! [this x]
  (let [k (ac/-index-of (get (-st this) :q) x)]
    (if (< k 0) false (do (-remove-at! this k) true))))

(i/register-class! "java.util.PriorityQueue"
  {:super "java.util.AbstractQueue"
   :interfaces ["java.util.Queue" "java.util.Collection" "java.lang.Iterable" "java.io.Serializable"]
   :ctor (fn
           ([] (-new nil []))
           ([x] (cond (number? x) (if (< x 1) (i/throw! "java.lang.IllegalArgumentException" nil) (-new nil []))
                      (-comparator? x) (-new x [])
                      (= (i/class-name-of x) "java.util.PriorityQueue") (-new (get (-st x) :cmp) (get (-st x) :q))
                      :else (-new nil (ac/-items x))))
           ([capacity cmp] (-new cmp [])))
   :methods
   {"add"        (fn [this x] (-offer! this x))
    "offer"      (fn [this x] (-offer! this x))
    "poll"       (fn [this] (-poll! this))
    "remove"     (fn ([this] (let [x (-poll! this)] (if (nil? x) (i/throw! "java.util.NoSuchElementException" nil) x)))
                     ([this x] (-remove-element! this x)))
    "peek"       (fn [this] (first (get (-st this) :q)))
    "element"    (fn [this] (let [x (first (get (-st this) :q))] (if (nil? x) (i/throw! "java.util.NoSuchElementException" nil) x)))
    "size"       (fn [this] (count (get (-st this) :q)))
    "isEmpty"    (fn [this] (empty? (get (-st this) :q)))
    "contains"   (fn [this x] (ac/-contains? (get (-st this) :q) x))
    "clear"      (fn [this] (swap! (i/field this :state) (fn [st] (assoc st :q []))) nil)
    "comparator" (fn [this] (get (-st this) :cmp))
    "toArray"    (fn ([this] (get (-st this) :q)) ([this a] (get (-st this) :q)))
    "iterator"   (fn [this] (it/-over (get (-st this) :q) (fn [x] (-remove-element! this x))))
    "forEach"    (fn [this f] (doseq [x (get (-st this) :q)] (ac/-fn1 f x "accept")) nil)
    "toString"   (fn [this] (ac/-to-string this (get (-st this) :q)))}})
