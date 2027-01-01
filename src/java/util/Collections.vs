(ns java.util.Collections
  "java.util.Collections — the JDK's statics (UP1 A6c; A6-CONTRACT.md §4) over the java.util list / set / map shims
   (sort, reverse, shuffle, swap, fill, copy and rotate write a list shim in place, through its set — a ValueScript
   vector is immutable: UnsupportedOperationException, as the JDK's unmodifiable lists answer) and over ValueScript
   collections (read-only statics take either).

   The JDK's immutable results are ValueScript's own immutable values: emptyList [], emptySet #{}, emptyMap {},
   singletonList [x], singleton #{x}, singletonMap {k v}, nCopies (a vector). unmodifiableList / Set / Map of a shim is
   a VIEW (the private classes Collections$UnmodifiableList / $UnmodifiableSet / $UnmodifiableMap below, registered
   here: users never name them): its reads go through to the shim, its writes are UnsupportedOperationException; of a
   ValueScript value, the value itself. synchronizedX and checkedX answer their argument (one thread).
   shuffle(list, rnd) is the JDK's loop over java.util.Random, so a seeded shuffle matches the JDK's order.

   Six statics carry core names — sort, reverse, shuffle, max, min, list — as the contract keeps the literal Java
   names. They are reached by their qualified names only (Collections/sort → java.util.Collections/sort): the link
   binds a bare core name to the core fn, never to a library's defn (boot.wat $lk_nameeq, 50e4a5db). So an
   unqualified sort / shuffle in THIS file is the core fn too — the statics call one another through the helpers
   -sort-list / -shuffle-list, and name the core fns qualified (clojure.core/reverse …) for the reader." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]
            [java.util.Iterator :as it]
            [java.util.Enumeration :as en]
            [java.util.NoSuchElementException]
            [java.util.Random]
            [java.util.ArrayList]
            [java.util.HashSet]))

;; ── the unmodifiable views ────────────────────────────────────────────────────────────────────────────────────
(defn -through
  "methods passing each call to the view's backing collection (fixed arities: never (apply i/invoke …))"
  [names]
  (into {} (map (fn [m] [m (fn
                             ([this] (i/invoke (i/field this :backing) m))
                             ([this a] (i/invoke (i/field this :backing) m a))
                             ([this a b] (i/invoke (i/field this :backing) m a b))
                             ([this a b c] (i/invoke (i/field this :backing) m a b c))
                             ([this a b c d] (i/invoke (i/field this :backing) m a b c d)))])
                names)))

(defn -refuse [names]
  (into {} (map (fn [m] [m (fn [this & args] (i/throw! "java.lang.UnsupportedOperationException" nil))]) names)))

(def -reads ["size" "isEmpty" "contains" "containsAll" "toArray" "equals" "hashCode" "toString" "forEach"])

(i/register-class! "java.util.Collections$UnmodifiableList"
  {:super "java.lang.Object"
   :interfaces ["java.util.List" "java.util.RandomAccess" "java.util.SequencedCollection" "java.util.Collection"
                "java.lang.Iterable"]
   :methods (merge (-through (concat -reads ["get" "indexOf" "lastIndexOf" "subList" "getFirst" "getLast"]))
                   (-refuse ["add" "addAll" "remove" "removeAll" "retainAll" "removeIf" "replaceAll" "set" "sort"
                             "clear" "addFirst" "addLast" "removeFirst" "removeLast"])
                   {"iterator" (fn [this] (it/-over (ac/-items (i/field this :backing)) nil))
                    "listIterator" (fn [this] (it/-over (ac/-items (i/field this :backing)) nil))})})

(i/register-class! "java.util.Collections$UnmodifiableSet"
  {:super "java.lang.Object"
   :interfaces ["java.util.Set" "java.util.SortedSet" "java.util.NavigableSet" "java.util.Collection" "java.lang.Iterable"]
   :methods (merge (-through (concat -reads ["first" "last" "floor" "ceiling" "higher" "lower" "comparator"
                                             "headSet" "tailSet" "subSet" "descendingSet"]))
                   (-refuse ["add" "addAll" "remove" "removeAll" "retainAll" "removeIf" "clear" "pollFirst" "pollLast"])
                   {"iterator" (fn [this] (it/-over (ac/-items (i/field this :backing)) nil))})})

(i/register-class! "java.util.Collections$UnmodifiableMap"
  {:super "java.lang.Object"
   :interfaces ["java.util.Map" "java.util.SortedMap" "java.util.NavigableMap"]
   :methods (merge (-through ["size" "isEmpty" "get" "getOrDefault" "containsKey" "containsValue" "keySet" "values"
                              "entrySet" "forEach" "equals" "hashCode" "toString" "firstKey" "lastKey" "firstEntry"
                              "lastEntry" "floorKey" "ceilingKey" "higherKey" "lowerKey" "floorEntry" "ceilingEntry"
                              "higherEntry" "lowerEntry" "headMap" "tailMap" "subMap" "descendingMap"
                              "navigableKeySet" "descendingKeySet" "comparator"])
                   (-refuse ["put" "putAll" "remove" "clear" "putIfAbsent" "replace" "replaceAll" "compute"
                             "computeIfAbsent" "computeIfPresent" "merge" "pollFirstEntry" "pollLastEntry"]))})

(defn -view [fqcn c]
  (cond (nil? c) (i/throw! "java.lang.NullPointerException" nil)
        (ac/-shim? c) (i/new-opaque fqcn {:backing c})
        :else c))

(defn unmodifiableList [l] (-view "java.util.Collections$UnmodifiableList" l))
(defn unmodifiableCollection [c] (-view "java.util.Collections$UnmodifiableList" c))
(defn unmodifiableSequencedCollection [c] (-view "java.util.Collections$UnmodifiableList" c))
(defn unmodifiableSet [s] (-view "java.util.Collections$UnmodifiableSet" s))
(defn unmodifiableSortedSet [s] (-view "java.util.Collections$UnmodifiableSet" s))
(defn unmodifiableNavigableSet [s] (-view "java.util.Collections$UnmodifiableSet" s))
(defn unmodifiableSequencedSet [s] (-view "java.util.Collections$UnmodifiableSet" s))
(defn unmodifiableMap [m] (-view "java.util.Collections$UnmodifiableMap" m))
(defn unmodifiableSortedMap [m] (-view "java.util.Collections$UnmodifiableMap" m))
(defn unmodifiableNavigableMap [m] (-view "java.util.Collections$UnmodifiableMap" m))
(defn unmodifiableSequencedMap [m] (-view "java.util.Collections$UnmodifiableMap" m))

(defn synchronizedList [l] l)
(defn synchronizedCollection [c] c)
(defn synchronizedSet [s] s)
(defn synchronizedSortedSet [s] s)
(defn synchronizedNavigableSet [s] s)
(defn synchronizedMap [m] m)
(defn synchronizedSortedMap [m] m)
(defn synchronizedNavigableMap [m] m)
(defn checkedList [l t] l)
(defn checkedCollection [c t] c)
(defn checkedSet [s t] s)
(defn checkedMap [m kt vt] m)

;; ── the immutable results ─────────────────────────────────────────────────────────────────────────────────────
(defn emptyList [] [])
(defn emptySet [] #{})
(defn emptySortedSet [] #{})
(defn emptyNavigableSet [] #{})
(defn emptyMap [] {})
(defn emptySortedMap [] {})
(defn emptyNavigableMap [] {})
(defn emptyIterator [] (it/-over [] nil))
(defn emptyListIterator [] (it/-over [] nil))
(defn emptyEnumeration [] (en/-over []))
(defn singletonList [x] [x])
(defn singleton [x] #{x})
(defn singletonMap [k v] {k v})

(defn nCopies [n x]
  (when (< n 0) (i/throw! "java.lang.IllegalArgumentException" (str "List length = " n)))
  (vec (repeat n x)))

;; ── in place, over a list shim ────────────────────────────────────────────────────────────────────────────────
(defn -writable! [l]
  (when (nil? l) (i/throw! "java.lang.NullPointerException" nil))
  (when (not (and (ac/-shim? l) (ac/-has-method? l "set")))
    (i/throw! "java.lang.UnsupportedOperationException" nil)))

(defn -write-all!
  "the list shim l's elements replaced, in place, by xs (through its set)"
  [l xs]
  (-writable! l)
  (doseq [kx (map-indexed vector xs)] (i/invoke l "set" (first kx) (second kx)))
  nil)

(defn -sort-list
  "the list shim l sorted in place (stably), by natural order or the comparator c (nil: natural)"
  [l c]
  (-writable! l)
  (i/invoke l "sort" c)
  nil)

(defn sort
  "Collections/sort: the list sorted in place (stably), by natural order or the comparator"
  ([l] (-sort-list l nil))
  ([l c] (-sort-list l c)))

(defn reverse [l] (-write-all! l (clojure.core/reverse (ac/-items l))))

(defn swap [l a b]
  (-writable! l)
  (i/invoke l "set" a (i/invoke l "set" b (i/invoke l "get" a)))
  nil)

(defn -shuffle-list
  "the JDK's loop — for i from size down to 2, swap i-1 with rnd.nextInt(i)"
  [l rnd]
  (-writable! l)
  (let [v (loop [v (vec (ac/-items l)) k (count (ac/-items l))]
            (if (> k 1)
              (let [j (i/invoke rnd "nextInt" k) a (nth v (- k 1)) b (nth v j)]
                (recur (assoc (assoc v (- k 1) b) j a) (- k 1)))
              v))]
    (-write-all! l v)))

(defn shuffle
  "Collections/shuffle: the JDK's loop — for i from size down to 2, swap i-1 with rnd.nextInt(i)"
  ([l] (-shuffle-list l (i/construct "java.util.Random")))
  ([l rnd] (-shuffle-list l rnd)))

(defn fill [l x] (-write-all! l (repeat (count (ac/-items l)) x)))

(defn copy [dest src]
  (let [xs (ac/-items src)]
    (when (> (count xs) (count (ac/-items dest)))
      (i/throw! "java.lang.IndexOutOfBoundsException" "Source does not fit in dest"))
    (-writable! dest)
    (doseq [kx (map-indexed vector xs)] (i/invoke dest "set" (first kx) (second kx)))
    nil))

(defn rotate
  "Collections/rotate: the element at i moves to (i + distance) mod size"
  [l distance]
  (let [xs (vec (ac/-items l)) n (count xs)]
    (when (> n 0)
      (let [d (mod distance n)]
        (-write-all! l (map (fn [k] (nth xs (mod (- k d) n))) (range n)))))
    nil))

;; ── reading ───────────────────────────────────────────────────────────────────────────────────────────────────
(defn -extreme [c cmp sign]
  (let [xs (ac/-items c)]
    (when (empty? xs) (i/throw! "java.util.NoSuchElementException" nil))
    (reduce (fn [best x] (if (> (* sign (ac/-compare-with cmp x best)) 0) x best)) (first xs) (rest xs))))

(defn max ([c] (-extreme c nil 1)) ([c cmp] (-extreme c cmp 1)))
(defn min ([c] (-extreme c nil -1)) ([c cmp] (-extreme c cmp -1)))

(defn frequency [c o] (count (filter (fn [x] (ac/-java-equals o x)) (ac/-items c))))

(defn disjoint [a b]
  (let [bs (ac/-items b)] (not (some (fn [x] (ac/-contains? bs x)) (ac/-items a)))))

(defn binarySearch
  "Collections/binarySearch: the JDK's indexed search — the key's index, else -(insertion point) - 1"
  ([l key] (binarySearch l key nil))
  ([l key c]
   (let [xs (vec (ac/-items l))]
     (loop [lo 0 hi (- (count xs) 1)]
       (if (> lo hi)
         (- (- lo) 1)
         (let [mid (quot (+ lo hi) 2) r (ac/-compare-with c (nth xs mid) key)]
           (cond (< r 0) (recur (+ mid 1) hi) (> r 0) (recur lo (- mid 1)) :else mid)))))))

(defn -sub-at? [xs ys k]
  (every? true? (map (fn [j] (ac/-java-equals (nth ys j) (nth xs (+ k j)))) (range (count ys)))))

(defn indexOfSubList [source target]
  (let [xs (vec (ac/-items source)) ys (vec (ac/-items target))]
    (or (first (filter (fn [k] (-sub-at? xs ys k)) (range (+ 1 (- (count xs) (count ys)))))) -1)))

(defn lastIndexOfSubList [source target]
  (let [xs (vec (ac/-items source)) ys (vec (ac/-items target))]
    (or (first (filter (fn [k] (-sub-at? xs ys k)) (clojure.core/reverse (range (+ 1 (- (count xs) (count ys))))))) -1)))

(defn addAll
  "Collections/addAll: each element added to c (Clojure passes the varargs as one array); true when c changed"
  [c & elements]
  (let [xs (if (and (= 1 (count elements)) (not (map? (first elements))) (or (vector? (first elements)) (seq? (first elements)) (< 0 (vs.core/rt-arr-kind (first elements)))))
             (first elements)
             elements)]
    (reduce (fn [changed x] (or (true? (i/invoke c "add" x)) changed)) false xs)))

(defn reverseOrder
  "Collections/reverseOrder: the reverse of natural order, or of the comparator given"
  ([] (fn [a b] (clojure.core/compare b a)))
  ([c] (if (nil? c) (reverseOrder) (fn [a b] (ac/-compare-with c b a)))))

(defn enumeration [c] (en/-over (ac/-items c)))

(defn list
  "Collections/list: an ArrayList of the enumeration's remaining elements"
  [e]
  (let [l (i/construct "java.util.ArrayList")]
    (loop []
      (when (true? (i/invoke e "hasMoreElements"))
        (i/invoke l "add" (i/invoke e "nextElement"))
        (recur)))
    l))

(defn newSetFromMap [m] (i/construct "java.util.HashSet"))
