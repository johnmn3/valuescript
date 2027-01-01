(ns java.util.TreeSet
  "java.util.TreeSet — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): java.util.AbstractSet's Set over elements kept in
   order (natural, or the comparator given — see java.util.TreeMap, whose navigation it shares), with the
   NavigableSet methods: first / last / floor / ceiling / higher / lower, poll, head / tail / sub sets and
   descendingSet (snapshots, not live views)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractSet :as as]
            [java.util.AbstractMap :as am]
            [java.util.TreeMap :as tm]
            [java.util.AbstractCollection :as ac]
            [java.util.Iterator :as it]
            [java.util.NoSuchElementException]))

(defn -es [this] (get (as/-st this) :es))
(defn -cmp [this] (get (as/-st this) :cmp))

(defn -with-elements [cmp es]
  (i/new-opaque "java.util.TreeSet" {:state (atom {:sorted true :cmp cmp :es (vec es)})}))

(defn -elem-at [this x mode]
  (let [es (-es this) n (tm/-nav es (-cmp this) x mode)] (if (nil? n) nil (first (nth es n)))))

(defn -end [this f]
  (let [es (-es this)] (if (empty? es) (i/throw! "java.util.NoSuchElementException" nil) (first (f es)))))

(defn -poll! [this f]
  (let [es (-es this)]
    (if (empty? es) nil (let [x (first (f es))] (as/-remove! this x) x))))

(defn -range [this from fi to ti]
  (tm/-range (i/new-opaque "java.util.TreeMap" {:state (i/field this :state)}) from fi to ti))

(i/register-class! "java.util.TreeSet"
  {:super "java.util.AbstractSet"
   :interfaces ["java.util.NavigableSet" "java.util.SortedSet" "java.util.SequencedSet" "java.util.Set"
                "java.lang.Cloneable" "java.io.Serializable" "java.util.Collection" "java.lang.Iterable"]
   :ctor (fn
           ([] (as/-new "java.util.TreeSet" true nil))
           ([x] (cond (nil? x) (i/throw! "java.lang.NullPointerException" nil)
                      (tm/-comparator? x) (as/-new "java.util.TreeSet" true x)
                      (= (i/class-name-of x) "java.util.TreeSet") (-with-elements (-cmp x) (-es x))
                      :else (as/-from "java.util.TreeSet" true nil x))))
   :methods
   {"comparator"     (fn [this] (-cmp this))
    "first"          (fn [this] (-end this first))
    "last"           (fn [this] (-end this peek))
    "getFirst"       (fn [this] (-end this first))
    "getLast"        (fn [this] (-end this peek))
    "pollFirst"      (fn [this] (-poll! this first))
    "pollLast"       (fn [this] (-poll! this peek))
    "floor"          (fn [this x] (-elem-at this x :floor))
    "ceiling"        (fn [this x] (-elem-at this x :ceiling))
    "higher"         (fn [this x] (-elem-at this x :higher))
    "lower"          (fn [this x] (-elem-at this x :lower))
    "headSet"        (fn ([this to] (-with-elements (-cmp this) (-range this nil true to false)))
                         ([this to incl] (-with-elements (-cmp this) (-range this nil true to incl))))
    "tailSet"        (fn ([this from] (-with-elements (-cmp this) (-range this from true nil true)))
                         ([this from incl] (-with-elements (-cmp this) (-range this from incl nil true))))
    "subSet"         (fn ([this from to] (-with-elements (-cmp this) (-range this from true to false)))
                         ([this from fi to ti] (-with-elements (-cmp this) (-range this from fi to ti))))
    "descendingSet"  (fn [this] (-with-elements (tm/-reverse-cmp (-cmp this)) (reverse (-es this))))
    "descendingIterator" (fn [this] (it/-over (reverse (mapv first (-es this))) (fn [x] (as/-remove! this x))))}})
