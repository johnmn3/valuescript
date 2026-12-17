(ns ilookup-deftype-field-test
  "A deftype that implements ILookup answers `get` through its valAt, but its fields are its fields: `(.f x)` and
   `(.-f x)` of a field f of a deftype of this namespace read the FIELD, as Clojure's field access does. K6: MEASURED
   before (scratchpad rec36): instaparse's AutoFlattenSeq read `(.premix-hashcode v1)` of a symbol target as
   `(get v1 :premix-hashcode)` — its vector's nil — and every grammar with a hiccup reduction of a sequence threw
   NullPointerException."
  (:require [clojure.test :refer [deftest is]]))

(deftype LV [v ^:unsynchronized-mutable cached]
  clojure.lang.ILookup
  (valAt [this k] (get v k))
  (valAt [this k nf] (get v k nf))
  Object
  (toString [this] (str "LV" v)))

(defn lv-count [^LV x] (count (.v x)))
(defn lv-v [x] (.-v x))
(defn lv-cached [x] (.cached x))

(deftest dot-field-of-an-ilookup-deftype-is-the-field
  (let [x (LV. [10 20] nil)]
    (is (= 20 (get x 1)))
    (is (= 2 (lv-count x)))
    (is (= [10 20] (lv-v x)))
    (is (nil? (lv-cached x)))))


;; str of a deftype instance is its class's own toString (K6: MEASURED before, scratchpad rec26: instaparse's Segment,
;; a deftype over CharSequence with toString, gave (str seg) its fields map)
(deftype TS [s]
  Object
  (toString [this] (str "TS:" s)))

(deftest str-of-a-deftype-is-its-tostring
  (is (= "TS:a" (str (TS. "a")))))
