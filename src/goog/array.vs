(ns goog.array
  "goog.array — the Closure Library's array helpers CLJS libraries call (CLJSJ; docs/cljs-compat/design.md §5):
   shuffle (in place, Fisher-Yates over Math.random's generator), contains, indexOf, clone, isEmpty." {:vs/lang true}
  (:require [vs.cljs :as j]
            [js.Math :as m])
  (:refer-clojure :exclude [aset]))

(defn shuffle [arr & _]
  (loop [i (dec (count arr))]
    (when (> i 0)
      (let [k (int (j/js-floor (* (m/random) (inc i)))) t (nth arr i)]
        (aset arr i (nth arr k))
        (aset arr k t)
        (recur (dec i)))))
  nil)
(defn- js-eq
  "JavaScript's === of two elements: numbers by value (1 and 1.0 are one number), anything else by ="
  [x y]
  (if (and (number? x) (number? y)) (== x y) (= x y)))
(defn contains [arr x] (boolean (some (fn [y] (js-eq x y)) arr)))
(defn indexOf [arr x] (loop [i 0] (cond (>= i (count arr)) -1 (js-eq (nth arr i) x) i :else (recur (inc i)))))
(defn clone [arr] (j/array-of arr))
(defn isEmpty [arr] (= 0 (count arr)))
