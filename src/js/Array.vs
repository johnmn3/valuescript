(ns js.Array
  "js.Array — JavaScript's Array and Array.prototype (CLJSJ; docs/cljs-compat/design.md §5). An array is the core's
   fixed-size, in-place-mutable make-array vector, so every method that keeps the length works in place (sort,
   reverse, fill, copyWithin, element writes) and every method that answers a new array answers a fresh one. The
   length-changing methods — push, pop, shift, unshift, a growing or shrinking splice — have no in-place form on this
   runtime: they throw a TypeError naming themselves (vs.cljs's growth refusal). A callback is called with the element,
   its index and the array, as JavaScript calls it; its answer is read with JavaScript's truthiness." {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn- arg [args k] (nth args k nil))
(defn- len [a] (count a))

(defn- rel [v n dflt]
  (let [k (cond (nil? v) dflt (j/nan? (j/to-number v)) 0 :else (int (j/to-number v)))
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
  (let [v (vec a)
        sorted (if (nil? cmp)
                 (sort-by (fn [x] (if (nil? x) "￿" (j/to-str x))) v)
                 (sort (fn [x y] (let [r (j/to-number (j/call cmp x y))] (cond (j/nan? r) 0 (< r 0) -1 (> r 0) 1 :else 0))) v))]
    (loop [i 0 xs (seq sorted)] (when xs (aset a i (first xs)) (recur (inc i) (next xs))))
    a))

(def proto-methods
  {"indexOf" (fn [a & r] (let [x (arg r 0) from (rel (arg r 1) (len a) 0)]
                           (loop [i from] (cond (>= i (len a)) -1 (= (nth a i) x) i :else (recur (inc i))))))
   "lastIndexOf" (fn [a & r] (let [x (arg r 0) from (if (nil? (arg r 1)) (dec (len a)) (min (dec (len a)) (rel (arg r 1) (len a) 0)))]
                               (loop [i from] (cond (< i 0) -1 (= (nth a i) x) i :else (recur (dec i))))))
   "includes" (fn [a & r] (let [x (arg r 0)] (boolean (some (fn [y] (or (= x y) (and (j/nan? x) (j/nan? y)))) a))))
   "join" (fn [a & r] (join-array a (arg r 0)))
   "toString" (fn [a] (join-array a ","))
   "slice" (fn [a & r] (let [n (len a) b (rel (arg r 0) n 0) e (rel (arg r 1) n n)]
                         (j/array-of (if (< b e) (subvec (vec a) b e) []))))
   "concat" (fn [a & r] (j/array-of (reduce (fn [acc x] (if (vector? x) (into acc x) (conj acc x))) (vec a) r)))
   "map" (fn [a f & _] (let [c (cbf f)] (j/array-of (mapi (fn [i x] (c x i a)) a))))
   "forEach" (fn [a f & _] (let [c (cbf f)] (doseq [i (range (len a))] (c (nth a i) i a)) nil))
   "filter" (fn [a f & _] (let [c (cbf f)] (j/array-of (loop [i 0 out []] (if (< i (len a)) (recur (inc i) (if (j/js-truthy? (c (nth a i) i a)) (conj out (nth a i)) out)) out)))))
   "some" (fn [a f & _] (let [cb (let [c (cbf f)] (fn [f x i a] (c x i a)))] (loop [i 0] (cond (>= i (len a)) false (j/js-truthy? (cb f (nth a i) i a)) true :else (recur (inc i))))))
   "every" (fn [a f & _] (let [cb (let [c (cbf f)] (fn [f x i a] (c x i a)))] (loop [i 0] (cond (>= i (len a)) true (j/js-truthy? (cb f (nth a i) i a)) (recur (inc i)) :else false))))
   "find" (fn [a f & _] (let [cb (let [c (cbf f)] (fn [f x i a] (c x i a)))] (loop [i 0] (cond (>= i (len a)) nil (j/js-truthy? (cb f (nth a i) i a)) (nth a i) :else (recur (inc i))))))
   "findIndex" (fn [a f & _] (let [cb (let [c (cbf f)] (fn [f x i a] (c x i a)))] (loop [i 0] (cond (>= i (len a)) -1 (j/js-truthy? (cb f (nth a i) i a)) i :else (recur (inc i))))))
   "findLast" (fn [a f & _] (let [cb (let [c (cbf f)] (fn [f x i a] (c x i a)))] (loop [i (dec (len a))] (cond (< i 0) nil (j/js-truthy? (cb f (nth a i) i a)) (nth a i) :else (recur (dec i))))))
   "reduce" (fn [a f & r] (let [has-init (> (count r) 0)
                                start (if has-init 0 1)
                                acc0 (if has-init (arg r 0) (if (= (len a) 0) (j/throw-type-error! "Reduce of empty array with no initial value") (nth a 0)))]
                            (let [rc (j/flex-caller f)] (loop [i start acc acc0]
                              (if (>= i (len a)) acc
                                  (recur (inc i) (rc [acc (nth a i) i a])))))))
   "flat" (fn [a & _] (j/array-of (mapcat (fn [x] (if (vector? x) x [x])) a)))
   "flatMap" (fn [a f & _] (j/array-of (mapcat (fn [x] (if (vector? x) x [x])) (let [c (cbf f)] (mapi (fn [i x] (c x i a)) a)))))
   "reverse" (fn [a] (let [v (vec a) n (len a)] (doseq [i (range n)] (aset a i (nth v (- n 1 i)))) a))
   "sort" (fn [a & r] (sort-in-place! a (arg r 0)))
   "fill" (fn [a x & r] (let [n (len a) b (rel (arg r 0) n 0) e (rel (arg r 1) n n)] (doseq [i (range b e)] (aset a i x)) a))
   "at" (fn [a & r] (let [n (len a) k (int (j/to-number (arg r 0))) k (if (< k 0) (+ n k) k)] (if (and (>= k 0) (< k n)) (nth a k) nil)))
   "keys" (fn [a] (j/array-of (range (len a))))
   "entries" (fn [a] (j/array-of (mapi (fn [i x] (j/array-of [i x])) a)))
   "push" (fn [a & _] (growth! "push"))
   "pop" (fn [a & _] (growth! "pop"))
   "shift" (fn [a & _] (growth! "shift"))
   "unshift" (fn [a & _] (growth! "unshift"))
   "splice" (fn [a & r] (let [n (len a) b (rel (arg r 0) n 0)
                              del (if (< (count r) 2) (- n b) (max 0 (min (- n b) (int (j/to-number (arg r 1))))))
                              items (drop 2 r)]
                          (if (= del (count items))
                            (let [removed (j/array-of (subvec (vec a) b (+ b del)))]
                              (doseq [i (range del)] (aset a (+ b i) (nth (vec items) i)))
                              removed)
                            (growth! "splice"))))})

(j/register-class! "js.Array"
  {:super "js.Object"
   :methods proto-methods
   :getters {"length" (fn [a] (len a))}})

(def ctor
  (j/register-global! "Array"
    (let [mk (fn [& a] (if (and (= 1 (count a)) (number? (first a)))
                         (vs.core/rt-arr-kind! (make-array (int (first a))) 0)   ;; an Array's block, kind 0 (vs.cljs/js-array-block)
                         (j/array-of a)))]
      (j/make-ctor "js.Array" mk mk
                   [["isArray" (fn [& a] (vector? (arg a 0)))]
                    ["of" (fn [& a] (j/array-of a))]
                    ["from" (fn [& a] (let [src (arg a 0) f (arg a 1)
                                            xs (cond (nil? src) []
                                                     (string? src) (map (fn [ch] (str ch)) (seq src))
                                                     (j/box? src) (let [n (j/get-prop src "length")]
                                                                    (if (number? n) (map (fn [i] (j/get-prop src (str i))) (range n)) []))
                                                     :else (seq src))]
                                        (j/array-of (if (nil? f) xs (mapi (fn [i x] (j/call-flex f [x i])) xs)))))]]))))
