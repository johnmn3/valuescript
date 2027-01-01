(ns java.util.TreeMap
  "java.util.TreeMap — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): java.util.AbstractMap's Map over entries kept
   in key order — natural order (compare), or the comparator given (a ValueScript fn, called as AFunction.compare
   calls it, or a Comparator shim); the comparator decides key identity, as compare = 0 does in the JDK, and a nil
   key under natural order is NullPointerException. The NavigableMap methods (first / last / floor / ceiling /
   higher / lower keys and entries, poll, head / tail / sub maps, descendingMap) answer as the JDK's; the sub-maps
   and key sets are snapshots, not live views." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractMap :as am]
            [java.util.AbstractCollection :as ac]
            [java.util.NoSuchElementException]))

(defn -es [this] (get (am/-st this) :es))
(defn -cmp [this] (get (am/-st this) :cmp))

(defn -nav
  "the index of the entry nearest key k in the sorted entries es — :floor greatest <= k, :ceiling least >= k,
   :higher least > k, :lower greatest < k — or nil"
  [es cmp k mode]
  (let [r (am/-bsearch es cmp k)
        found (first r)
        n (second r)
        idx (cond (= mode :floor) (if found n (- n 1))
                  (= mode :ceiling) n
                  (= mode :higher) (if found (+ n 1) n)
                  :else (- n 1))]
    (if (and (>= idx 0) (< idx (count es))) idx nil)))

(defn -entry-at [this k mode]
  (let [es (-es this) n (-nav es (-cmp this) k mode)] (if (nil? n) nil (nth es n))))

(defn -comparator? [x]
  (or (fn? x) (and (ac/-shim? x) (ac/-has-method? x "compare") (not (ac/-has-method? x "entrySet")))))

(defn -with-entries
  "a TreeMap of comparator cmp holding the entries es (already in order)"
  [cmp es]
  (i/new-opaque "java.util.TreeMap" {:state (atom {:sorted true :cmp cmp :es (vec es)})}))

(defn -range
  "the entries of this between from and to (nil: unbounded), each end inclusive or not"
  [this from from-incl to to-incl]
  (let [cmp (-cmp this)]
    (when (and (not (nil? from)) (not (nil? to)) (> (ac/-compare-with cmp from to) 0))
      (i/throw! "java.lang.IllegalArgumentException" "fromKey > toKey"))
    (filter (fn [e]
              (let [k (first e)]
                (and (or (nil? from) (let [c (ac/-compare-with cmp k from)] (if from-incl (>= c 0) (> c 0))))
                     (or (nil? to) (let [c (ac/-compare-with cmp k to)] (if to-incl (<= c 0) (< c 0)))))))
            (-es this))))

(defn -reverse-cmp [cmp] (fn [a b] (ac/-compare-with cmp b a)))

(defn -first-key [this]
  (let [es (-es this)] (if (empty? es) (i/throw! "java.util.NoSuchElementException" nil) (first (first es)))))
(defn -last-key [this]
  (let [es (-es this)] (if (empty? es) (i/throw! "java.util.NoSuchElementException" nil) (first (peek es)))))

(defn -poll! [this e]
  (when (not (nil? e)) (am/-remove! this (first e)))
  e)

(i/register-class! "java.util.TreeMap"
  {:super "java.util.AbstractMap"
   :interfaces ["java.util.NavigableMap" "java.util.SortedMap" "java.util.SequencedMap" "java.util.Map"
                "java.lang.Cloneable" "java.io.Serializable"]
   :ctor (fn
           ([] (am/-new "java.util.TreeMap" true nil))
           ([x] (cond (nil? x) (am/-new "java.util.TreeMap" true nil)
                      (-comparator? x) (am/-new "java.util.TreeMap" true x)
                      (= (i/class-name-of x) "java.util.TreeMap") (-with-entries (-cmp x) (-es x))
                      :else (am/-from "java.util.TreeMap" true nil x))))
   :methods
   {"comparator"      (fn [this] (-cmp this))
    "firstKey"        (fn [this] (-first-key this))
    "lastKey"         (fn [this] (-last-key this))
    "firstEntry"      (fn [this] (first (-es this)))
    "lastEntry"       (fn [this] (peek (-es this)))
    "pollFirstEntry"  (fn [this] (-poll! this (first (-es this))))
    "pollLastEntry"   (fn [this] (-poll! this (peek (-es this))))
    "floorKey"        (fn [this k] (first (-entry-at this k :floor)))
    "ceilingKey"      (fn [this k] (first (-entry-at this k :ceiling)))
    "higherKey"       (fn [this k] (first (-entry-at this k :higher)))
    "lowerKey"        (fn [this k] (first (-entry-at this k :lower)))
    "floorEntry"      (fn [this k] (-entry-at this k :floor))
    "ceilingEntry"    (fn [this k] (-entry-at this k :ceiling))
    "higherEntry"     (fn [this k] (-entry-at this k :higher))
    "lowerEntry"      (fn [this k] (-entry-at this k :lower))
    "headMap"         (fn ([this to] (-with-entries (-cmp this) (-range this nil true to false)))
                          ([this to incl] (-with-entries (-cmp this) (-range this nil true to incl))))
    "tailMap"         (fn ([this from] (-with-entries (-cmp this) (-range this from true nil true)))
                          ([this from incl] (-with-entries (-cmp this) (-range this from incl nil true))))
    "subMap"          (fn ([this from to] (-with-entries (-cmp this) (-range this from true to false)))
                          ([this from fi to ti] (-with-entries (-cmp this) (-range this from fi to ti))))
    "descendingMap"   (fn [this] (-with-entries (-reverse-cmp (-cmp this)) (reverse (-es this))))
    "navigableKeySet" (fn [this] (mapv first (-es this)))
    "descendingKeySet" (fn [this] (vec (reverse (mapv first (-es this)))))}})
