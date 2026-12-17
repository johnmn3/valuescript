(ns js.Array
  "js.Array — JavaScript's Array and Array.prototype (CLJSJ; docs/cljs-compat/design.md §5). An array is growable,
   backed by a VS vector (vs.cljs's THE GROWABLE ARRAY: {:vs-type \"js.Array\" :vs-items (atom <vector>)}): every
   method reads its vector; the in-place ones (sort, reverse, fill, an equal splice) and the length-changing ones
   (push, pop, shift, unshift, splice) replace it, so every alias sees the change, as in JavaScript; every method that
   answers a new array answers a fresh one. The core's own fixed arrays (make-array, int-array …) answer the same reads
   and their in-place writes; growing one is still the TypeError naming the method. A callback is called with the
   element, its index and the array, as JavaScript calls it; its answer is read with JavaScript's truthiness."
  (:require [vs.cljs :as j]))

(defn- arg [args k] (nth args k nil))
(defn- items [a] (j/arr-items a))
(defn- len [a] (count (items a)))
(defn- grows? [a] (j/-js-arr-box? a))
(defn- put-all!
  "array a holds the elements of vector v in place (the same length, for a fixed array); a"
  [a v]
  (if (grows? a) (j/arr-reset! a v) (do (doseq [i (range (count v))] (aset a i (nth v i))) a)))

(defn- to-index
  "JavaScript's ToIntegerOrInfinity of v as a long: NaN 0, past ±(2^53 - 1) clamped there, else truncated"
  [v]
  (let [x (j/to-number v)]
    (cond (j/nan? x) 0 (> x 9007199254740991) 9007199254740991 (< x -9007199254740991) -9007199254740991 :else (long x))))

(defn- rel [v n dflt]
  (let [k (if (nil? v) dflt (to-index v))
        k (if (< k 0) (+ n k) k)]
    (if (< k 0) 0 (if (> k n) n k))))

(defn- cbf
  "callback f as a fn of (element index array), called with the fewer of them f takes — probed once per method call"
  [f]
  (let [c (j/flex-caller f)] (fn [x i a] (c [x i a]))))

(defn- mapi
  "f of each element and its index, in order, as a vector"
  [f xs]
  (let [v (vec xs) n (count v)]
    (loop [i 0 out []] (if (< i n) (recur (inc i) (conj out (f i (nth v i)))) out))))

(defn- growth! [m]
  (j/throw-type-error! (str "Array.prototype." m " changes an array's length, which this runtime's arrays cannot (use a fresh array)")))

(defn join-array [a sep]
  (clojure.string/join (if (nil? sep) "," (j/to-str sep)) (map (fn [x] (if (nil? x) "" (j/to-str x))) a)))

(defn- sort-in-place! [a cmp]
  (let [v (vec (items a))
        sorted (if (nil? cmp)
                 (sort-by (fn [x] (if (nil? x) "￿" (j/to-str x))) v)
                 (sort (fn [x y] (let [r (j/to-number (j/call cmp x y))] (cond (j/nan? r) 0 (< r 0) -1 (> r 0) 1 :else 0))) v))]
    (put-all! a (vec sorted))))

(def proto-methods
  {"indexOf" (fn [a & r] (let [x (arg r 0) from (rel (arg r 1) (len a) 0)]
                           (loop [i from] (cond (>= i (len a)) -1 (j/strict-eq? (nth (items a) i) x) i :else (recur (inc i))))))
   "lastIndexOf" (fn [a & r] (let [x (arg r 0) from (if (nil? (arg r 1)) (dec (len a)) (min (dec (len a)) (rel (arg r 1) (len a) 0)))]
                               (loop [i from] (cond (< i 0) -1 (j/strict-eq? (nth (items a) i) x) i :else (recur (dec i))))))
   "includes" (fn [a & r] (let [x (arg r 0)] (boolean (some (fn [y] (or (j/strict-eq? x y) (and (j/nan? x) (j/nan? y)))) (items a)))))
   "join" (fn [a & r] (join-array (items a) (arg r 0)))
   "toString" (fn [a] (join-array (items a) ","))
   "slice" (fn [a & r] (let [n (len a) b (rel (arg r 0) n 0) e (rel (arg r 1) n n)]
                         (j/array-of (if (< b e) (subvec (vec (items a)) b e) []))))
   "concat" (fn [a & r] (j/array-of (reduce (fn [acc x] (if (j/js-array? x) (into acc (items x)) (conj acc x))) (vec (items a)) r)))
   "map" (fn [a f & _] (let [c (cbf f)] (j/array-of (mapi (fn [i x] (c x i a)) (items a)))))
   "forEach" (fn [a f & _] (let [c (cbf f)] (doseq [i (range (len a))] (c (nth (items a) i) i a)) nil))
   "filter" (fn [a f & _] (let [c (cbf f)] (j/array-of (loop [i 0 out []] (if (< i (len a)) (recur (inc i) (if (j/js-truthy? (c (nth (items a) i) i a)) (conj out (nth (items a) i)) out)) out)))))
   "some" (fn [a f & _] (let [cb (let [c (cbf f)] (fn [f x i a] (c x i a)))] (loop [i 0] (cond (>= i (len a)) false (j/js-truthy? (cb f (nth (items a) i) i a)) true :else (recur (inc i))))))
   "every" (fn [a f & _] (let [cb (let [c (cbf f)] (fn [f x i a] (c x i a)))] (loop [i 0] (cond (>= i (len a)) true (j/js-truthy? (cb f (nth (items a) i) i a)) (recur (inc i)) :else false))))
   "find" (fn [a f & _] (let [cb (let [c (cbf f)] (fn [f x i a] (c x i a)))] (loop [i 0] (cond (>= i (len a)) nil (j/js-truthy? (cb f (nth (items a) i) i a)) (nth (items a) i) :else (recur (inc i))))))
   "findIndex" (fn [a f & _] (let [cb (let [c (cbf f)] (fn [f x i a] (c x i a)))] (loop [i 0] (cond (>= i (len a)) -1 (j/js-truthy? (cb f (nth (items a) i) i a)) i :else (recur (inc i))))))
   "findLast" (fn [a f & _] (let [cb (let [c (cbf f)] (fn [f x i a] (c x i a)))] (loop [i (dec (len a))] (cond (< i 0) nil (j/js-truthy? (cb f (nth (items a) i) i a)) (nth (items a) i) :else (recur (dec i))))))
   "reduce" (fn [a f & r] (let [has-init (> (count r) 0)
                                start (if has-init 0 1)
                                acc0 (if has-init (arg r 0) (if (= (len a) 0) (j/throw-type-error! "Reduce of empty array with no initial value") (nth (items a) 0)))]
                            (let [rc (j/flex-caller f)] (loop [i start acc acc0]
                              (if (>= i (len a)) acc
                                  (recur (inc i) (rc [acc (nth (items a) i) i a])))))))
   "flat" (fn [a & _] (j/array-of (mapcat (fn [x] (if (j/js-array? x) (items x) [x])) (items a))))
   "flatMap" (fn [a f & _] (j/array-of (mapcat (fn [x] (if (j/js-array? x) (items x) [x])) (let [c (cbf f)] (mapi (fn [i x] (c x i a)) (items a))))))
   "reverse" (fn [a] (put-all! a (vec (reverse (items a)))))
   "sort" (fn [a & r] (sort-in-place! a (arg r 0)))
   "fill" (fn [a x & r] (let [n (len a) b (rel (arg r 0) n 0) e (rel (arg r 1) n n) v (items a)]
                          (put-all! a (vec (concat (subvec (vec v) 0 b) (repeat (- e b) x) (subvec (vec v) e n))))))
   "at" (fn [a & r] (let [n (len a) k (to-index (arg r 0)) k (if (< k 0) (+ n k) k)] (if (and (>= k 0) (< k n)) (nth (items a) k) nil)))
   "keys" (fn [a] (j/array-of (range (len a))))
   "entries" (fn [a] (j/array-of (mapi (fn [i x] (j/array-of [i x])) (items a))))
   ;; the length-changing methods: a growable array's vector replaced (each answers as JavaScript's does)
   "push" (fn [a & xs] (if (grows? a) (do (swap! (get a :vs-items) into xs) (len a)) (growth! "push")))
   "pop" (fn [a & _] (if (grows? a)
                       (let [v (items a)] (if (= 0 (count v)) nil (do (j/arr-reset! a (pop (vec v))) (peek (vec v)))))
                       (growth! "pop")))
   "shift" (fn [a & _] (if (grows? a)
                         (let [v (vec (items a))] (if (= 0 (count v)) nil (do (j/arr-reset! a (subvec v 1)) (nth v 0))))
                         (growth! "shift")))
   "unshift" (fn [a & xs] (if (grows? a) (do (j/arr-reset! a (into (vec xs) (items a))) (len a)) (growth! "unshift")))
   "splice" (fn [a & r] (let [n (len a) b (rel (arg r 0) n 0)
                              del (if (< (count r) 2) (- n b) (max 0 (min (- n b) (to-index (arg r 1)))))
                              ins (vec (drop 2 r))
                              v (vec (items a))
                              removed (j/array-of (subvec v b (+ b del)))]
                          (cond (grows? a) (do (j/arr-reset! a (into (into (subvec v 0 b) ins) (subvec v (+ b del) n))) removed)
                                (= del (count ins)) (do (doseq [i (range del)] (aset a (+ b i) (nth ins i))) removed)
                                :else (growth! "splice"))))})

(j/register-class! "js.Array"
  {:super "js.Object"
   :methods proto-methods
   :getters {"length" (fn [a] (len a))}})

(def ctor
  (j/register-global! "Array"
    (let [mk (fn [& a] (if (and (= 1 (count a)) (number? (first a)))
                         (j/js-array-block (int (first a)))   ;; new Array(n): n undefined (nil) elements, growable
                         (j/array-of a)))]
      (j/make-ctor "js.Array" mk mk
                   [["isArray" (fn [& a] (j/js-array? (arg a 0)))]
                    ["of" (fn [& a] (j/array-of a))]
                    ["from" (fn [& a] (let [src (arg a 0) f (arg a 1)
                                            xs (cond (nil? src) []
                                                     (string? src) (map (fn [ch] (str ch)) (seq src))
                                                     (j/box? src) (let [n (j/get-prop src "length")]
                                                                    (if (number? n) (map (fn [i] (j/get-prop src (str i))) (range n)) []))
                                                     :else (seq src))]
                                        (j/array-of (if (nil? f) xs (mapi (fn [i x] (j/call-flex f [x i])) xs)))))]]))))
