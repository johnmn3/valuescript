(ns java.util.Arrays
  "java.util.Arrays — the JDK's statics (UP1 A6c; A6-CONTRACT.md §4) over ValueScript arrays. An array here is what
   int-array / long-array / double-array / make-array of a size answer — a vector aset writes in place (the runtime's
   acc builder, vs.core/rt-acc?); sort, fill and setAll write such an array in place. A persistent vector is read as
   an array by every reading static, but cannot be written: the writing statics refuse it with
   UnsupportedOperationException (aset on it would trap). Range checks raise the JDK's exceptions and messages.

   asList answers the private class Arrays$ArrayList (registered here: users never name it): a fixed-size list over
   the array — set writes through (aset), add / remove are UnsupportedOperationException, as the JDK's.

   Two statics carry core names, sort and compare, as the contract keeps the literal Java names. They are reached by
   their qualified names only (Arrays/sort → java.util.Arrays/sort): the link binds a bare core name to the core fn,
   never to a library's defn (boot.wat $lk_nameeq, 50e4a5db). So an unqualified sort / compare in THIS file is the
   core fn too — the statics call one another through the helpers -sort-array / -compare-arrays." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as cs]
            [java.util.AbstractCollection :as ac]
            [java.util.Iterator :as it]))

;; an array argument: a Java array (a builder of element kind > 0 — UP1 finish unit 7, a Java array is no vector?) or
;; the vector arrays were before it. MEASURED on the b11 builder: (java.util.Arrays/asList a) of a make-array copied it,
;; so (.set al 0 7) no longer reached a (pkt_a6c_collections_static_test, green at BASE)
(defn- -arr? [x] (or (vector? x) (< 0 (vs.core/rt-arr-kind x))))

(defn -array? [a] (true? (vs.core/rt-acc? a)))

(defn -writable! [a]
  (when (nil? a) (i/throw! "java.lang.NullPointerException" nil))
  (when (not (-array? a))
    (i/throw! "java.lang.UnsupportedOperationException"
              "a ValueScript vector is immutable: make the array with int-array / long-array / double-array / make-array")))

(defn -aioobe [k] (i/throw! "java.lang.ArrayIndexOutOfBoundsException" (str "Array index out of range: " k)))

(defn -range-check [n from to]
  (cond (> from to) (i/throw! "java.lang.IllegalArgumentException" (str "fromIndex(" from ") > toIndex(" to ")"))
        (< from 0) (-aioobe from)
        (> to n) (-aioobe to)
        :else nil))

(defn -write! [a from xs]
  (doseq [kx (map-indexed vector xs)] (aset a (+ from (first kx)) (second kx)))
  nil)

(defn -cmp-fn [c] (fn [x y] (ac/-compare-with c x y)))

(defn -sort-array
  "the array (or its range [from, to)) sorted in place, stably, by natural order or the comparator c (nil: natural)"
  ([a c] (-writable! a) (-write! a 0 (clojure.core/sort (-cmp-fn c) (vec a))))
  ([a from to c]
   (-writable! a)
   (-range-check (count a) from to)
   (-write! a from (clojure.core/sort (-cmp-fn c) (subvec (vec a) from to)))))

(defn sort
  "Arrays/sort: the array (or its range [from, to)) sorted in place, stably, by natural order or the comparator"
  ([a] (-sort-array a nil))
  ([a c] (-sort-array a c))
  ([a from to] (-sort-array a from to nil))
  ([a from to c] (-sort-array a from to c)))

(defn parallelSort
  ([a] (-sort-array a nil))
  ([a c] (-sort-array a c))
  ([a from to] (-sort-array a from to nil))
  ([a from to c] (-sort-array a from to c)))

(defn fill
  "Arrays/fill: every element (or those in [from, to)) set to v"
  ([a v] (-writable! a) (-write! a 0 (repeat (count a) v)))
  ([a from to v]
   (-writable! a)
   (-range-check (count a) from to)
   (-write! a from (repeat (- to from) v))))

(defn setAll
  "Arrays/setAll: a[i] = f(i) for every index"
  [a f]
  (-writable! a)
  (-write! a 0 (map (fn [k] (ac/-fn1 f k "applyAsInt")) (range (count a)))))

(defn -default-of
  "the padding copyOf uses: 0 when the array holds numbers, false booleans, else nil (the JDK pads with the element
   type's default, which a ValueScript vector does not carry)"
  [a]
  (let [xs (filter (fn [x] (not (nil? x))) a)]
    (cond (empty? xs) nil
          (every? number? xs) 0
          (every? boolean? xs) false
          :else nil)))

(defn copyOf
  "Arrays/copyOf: a new array of length n — truncated, or padded with the element type's default"
  [a n]
  (when (nil? a) (i/throw! "java.lang.NullPointerException" nil))
  (when (< n 0) (i/throw! "java.lang.NegativeArraySizeException" (str n)))
  (let [v (vec a) d (-default-of v) r (make-array n)]
    (-write! r 0 (map (fn [k] (if (< k (count v)) (nth v k) d)) (range n)))
    r))

(defn copyOfRange
  "Arrays/copyOfRange: a new array of a[from, to), padded past the end"
  [a from to]
  (when (nil? a) (i/throw! "java.lang.NullPointerException" nil))
  (let [v (vec a)]
    (when (or (< from 0) (> from (count v))) (-aioobe from))
    (when (> from to) (i/throw! "java.lang.IllegalArgumentException" (str from " > " to)))
    (let [d (-default-of v) r (make-array (- to from))]
      (-write! r 0 (map (fn [k] (if (< k (count v)) (nth v k) d)) (range from to)))
      r)))

(defn toString
  "Arrays/toString: [a, b, c], \"null\" for nil"
  [a]
  (if (nil? a) "null" (str "[" (cs/join ", " (map ac/-java-str a)) "]")))

(defn -deep-str [a seen]
  (str "[" (cs/join ", " (map (fn [x] (cond (identical? x a) "[...]"
                                            (and (not (map? x)) (-arr? x)) (-deep-str x seen)
                                            :else (ac/-java-str x)))
                              a)) "]"))

(defn deepToString [a] (if (nil? a) "null" (-deep-str a nil)))

(defn equals
  "Arrays/equals: both nil, or the same length and every element equal (Objects.equals)"
  [a b]
  (cond (and (nil? a) (nil? b)) true
        (or (nil? a) (nil? b)) false
        :else (and (= (count a) (count b)) (every? true? (map (fn [x y] (ac/-java-equals x y)) a b)))))

(defn deepEquals [a b]
  (cond (and (nil? a) (nil? b)) true
        (or (nil? a) (nil? b)) false
        :else (and (= (count a) (count b))
                   (every? true? (map (fn [x y] (if (and (-arr? x) (-arr? y)) (deepEquals x y) (ac/-java-equals x y))) a b)))))

(defn hashCode [a] (if (nil? a) 0 (ac/-list-hash (vec a))))

(defn deepHashCode [a]
  (if (nil? a) 0 (reduce (fn [h x] (ac/-int32 (+ (* 31 h) (if (-arr? x) (deepHashCode x) (ac/-java-hash x))))) 1 a)))

(defn binarySearch
  "Arrays/binarySearch: the key's index in the sorted array (or range), else -(insertion point) - 1"
  ([a key] (binarySearch a 0 (count a) key nil))
  ([a key c] (binarySearch a 0 (count a) key c))
  ([a from to key] (binarySearch a from to key nil))
  ([a from to key c]
   (-range-check (count a) from to)
   (let [v (vec a)]
     (loop [lo from hi (- to 1)]
       (if (> lo hi)
         (- (- lo) 1)
         (let [mid (quot (+ lo hi) 2) r (ac/-compare-with c (nth v mid) key)]
           (cond (< r 0) (recur (+ mid 1) hi) (> r 0) (recur lo (- mid 1)) :else mid)))))))

(defn mismatch
  "Arrays/mismatch: the first index where a and b differ, -1 when equal (a proper prefix: its length)"
  [a b]
  (let [n (clojure.core/min (count a) (count b))
        k (first (filter (fn [j] (not (ac/-java-equals (nth (vec a) j) (nth (vec b) j)))) (range n)))]
    (cond (not (nil? k)) k (= (count a) (count b)) -1 :else n)))

(defn -compare-arrays
  "lexicographic — nil first, then the first differing element (by the comparator c, nil: natural), then the length"
  [a b c]
  (cond (identical? a b) 0
        (nil? a) -1
        (nil? b) 1
        :else (let [m (mismatch a b)]
                (cond (< m 0) 0
                      (and (< m (count a)) (< m (count b))) (ac/-compare-with c (nth (vec a) m) (nth (vec b) m))
                      :else (- (count a) (count b))))))

(defn compare
  "Arrays/compare: lexicographic — nil first, then the first differing element, then the length"
  ([a b] (-compare-arrays a b nil))
  ([a b c] (-compare-arrays a b c)))

;; ── asList: a fixed-size list over the array ──────────────────────────────────────────────────────────────────
(defn -list-v [this] (vec (i/field this :array)))

(defn -index-check
  "the JDK's message for an index outside the array (a[k] of Arrays$ArrayList's get / set)"
  [n k]
  (when (or (< k 0) (>= k n))
    (i/throw! "java.lang.ArrayIndexOutOfBoundsException" (str "Index " k " out of bounds for length " n))))

(i/register-class! "java.util.Arrays$ArrayList"
  {:super "java.lang.Object"
   :interfaces ["java.util.List" "java.util.RandomAccess" "java.util.Collection" "java.lang.Iterable" "java.io.Serializable"]
   :methods
   {"size"     (fn [this] (count (i/field this :array)))
    "isEmpty"  (fn [this] (= 0 (count (i/field this :array))))
    "get"      (fn [this k] (let [v (-list-v this)] (-index-check (count v) k) (nth v k)))
    "set"      (fn [this k x] (let [a (i/field this :array)]
                                (-index-check (count a) k)
                                (let [old (nth (vec a) k)] (-writable! a) (aset a k x) old)))
    "contains" (fn [this x] (ac/-contains? (-list-v this) x))
    "indexOf"  (fn [this x] (ac/-index-of (-list-v this) x))
    "toArray"  (fn ([this] (-list-v this)) ([this t] (-list-v this)))
    "iterator" (fn [this] (it/-over (-list-v this) nil))
    "forEach"  (fn [this f] (doseq [x (-list-v this)] (ac/-fn1 f x "accept")) nil)
    "sort"     (fn [this c] (-sort-array (i/field this :array) c) nil)
    "equals"   (fn [this o] (= (-list-v this) (ac/-items o)))
    "hashCode" (fn [this] (ac/-list-hash (-list-v this)))
    "toString" (fn [this] (ac/-to-string this (-list-v this)))
    "add"      (fn [this & args] (i/throw! "java.lang.UnsupportedOperationException" nil))
    "remove"   (fn [this & args] (i/throw! "java.lang.UnsupportedOperationException" nil))
    "addAll"   (fn [this & args] (i/throw! "java.lang.UnsupportedOperationException" nil))
    "clear"    (fn [this] (i/throw! "java.lang.UnsupportedOperationException" nil))}})

(defn -array-of
  "a fresh array holding xs (make-array, then aset: the acc vector aset writes in place)"
  [xs]
  (let [a (make-array (count xs))] (-write! a 0 xs) a))

(defn asList
  "Arrays/asList: a fixed-size list over the array (one array argument: writes reach it), or over a fresh array of the
   arguments (the JDK's varargs array: set and sort write it)"
  [& xs]
  (let [a (if (and (= 1 (count xs)) (-arr? (first xs))) (first xs) (-array-of xs))]
    (i/new-opaque "java.util.Arrays$ArrayList" {:array a})))

(defn stream [& args]
  (i/throw! "java.lang.UnsupportedOperationException" "Arrays.stream: java.util.stream is not carried"))
