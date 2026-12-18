(ns java.util.AbstractCollection
  "java.util.AbstractCollection — the base of the java.util collection shims (UP1 A6c; A6-CONTRACT.md §4), and the
   one place they read a value's Java toString / equals / hashCode and a comparator's verdict:
     -java-str     String.valueOf: \"null\" for nil, the toString registered for x's class, else str
     -java-equals  x.equals(y): the equals registered for x's class, else =
     -java-hash    x.hashCode(): the hashCode registered for x's class (a shim's; A6a's for String, Long, … once
                   it registers them), else ValueScript's hash
     -compare-with a Comparator: nil is natural order (compare), a ValueScript fn is called as AFunction.compare
                   calls it (a boolean answer means less-than), a shim answers its compare
     -items        the elements of any collection, in order: a shim collection's toArray, a ValueScript coll's seq
   (java.util.Objects' statics answer through these; it is not required here because its literal Java names `hash`
   and `compare` are core names — see A6c-REPORT.md.)" {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as cs]
            [java.util.Iterator :as it]))

(defn -shim?
  "is x an instance of a shim class (a map naming its class)"
  [x]
  (and (map? x) (string? (get x :vs-type))))

(defn -has-method? [x mname]
  (not (nil? (i/find-method (i/class-name-of x) mname))))

(defn -method
  "the method mname registered for x's class (a shim's, or one A6a registers for a ValueScript value's class), or nil"
  [x mname]
  (if (nil? x) nil (i/find-method (i/class-name-of x) mname)))

(defn -java-str
  "String.valueOf(x)"
  [x]
  (cond (nil? x) "null"
        (string? x) x
        :else (let [f (-method x "toString")] (if (nil? f) (str x) (f x)))))

(defn -java-equals
  "Objects.equals(x, y)"
  [x y]
  (cond (nil? x) (nil? y)
        :else (let [f (-method x "equals")] (if (nil? f) (= x y) (true? (f x y))))))

(defn -java-hash
  "Objects.hashCode(x)"
  [x]
  (cond (nil? x) 0
        :else (let [f (-method x "hashCode")] (if (nil? f) (hash x) (f x)))))

(defn -int32 [x] (- (mod (+ x 2147483648) 4294967296) 2147483648))

(defn -compare-with
  "the comparator c's verdict on a b (an int): natural order for nil"
  [c a b]
  (cond (nil? c) (compare a b)
        (fn? c) (let [r (c a b)]
                  (cond (true? r) -1
                        (false? r) (if (true? (c b a)) 1 0)
                        :else r))
        :else (i/invoke c "compare" a b)))

(defn -fn1 [f x sam] (if (fn? f) (f x) (i/invoke f sam x)))
(defn -fn2 [f x y sam] (if (fn? f) (f x y) (i/invoke f sam x y)))

(defn -items
  "the elements of a collection as a vector, in its order: nil none, a shim collection its toArray, a ValueScript
   map its entries ([k v]), any other ValueScript coll its seq"
  [c]
  (cond (nil? c) []
        (and (-shim? c) (-has-method? c "toArray")) (vec (i/invoke c "toArray"))
        (and (-shim? c) (-has-method? c "entrySet")) (vec (i/invoke c "entrySet"))
        (vector? c) c
        :else (vec (seq c))))

;; THE CLOJURE VIEW OF A JAVA COLLECTION (vs.core prog-h-jview reads this hook at seq, first, rest, next, empty?,
;; reduce, into, vec and count): a shim collection's elements, a shim map's entries ([k v]) — what the JVM's
;; collection seqs as; anything else unchanged. MEASURED before (the shipped builder, no macros): seq over a HashMap
;; walked the shim's own fields, [:state …] [:vs-type "java.util.HashMap"]
(vs.core/rt-var-set! " vs-jview"
  (fn [c] (if (and (-shim? c) (or (-has-method? c "toArray") (-has-method? c "entrySet"))) (-items c) c)))

(defn -to-string
  "AbstractCollection.toString: [a, b, c] — the collection itself as (this Collection)"
  [this items]
  (str "[" (cs/join ", " (map (fn [x] (if (identical? x this) "(this Collection)" (-java-str x))) items)) "]"))

(defn -index-of [items x]
  (loop [k 0]
    (cond (>= k (count items)) -1
          (-java-equals x (nth items k)) k
          :else (recur (+ k 1)))))

(defn -contains? [items x] (>= (-index-of items x) 0))

(defn -list-hash
  "List.hashCode: 31 * h + hashCode, from 1"
  [items]
  (reduce (fn [h x] (-int32 (+ (* 31 h) (-java-hash x)))) 1 items))

(defn -set-hash
  "Set.hashCode: the sum of the elements' hashCodes"
  [items]
  (reduce (fn [h x] (-int32 (+ h (-java-hash x)))) 0 items))

(i/register-class! "java.util.AbstractCollection"
  {:super "java.lang.Object"
   :interfaces ["java.util.Collection" "java.lang.Iterable"]
   :methods
   {"isEmpty"     (fn [this] (= 0 (count (-items this))))
    "size"        (fn [this] (count (-items this)))
    "contains"    (fn [this x] (-contains? (-items this) x))
    "containsAll" (fn [this c] (let [items (-items this)] (every? (fn [x] (-contains? items x)) (-items c))))
    "iterator"    (fn [this] (it/-over (-items this) nil))
    "forEach"     (fn [this f] (doseq [x (-items this)] (-fn1 f x "accept")) nil)
    "toString"    (fn [this] (-to-string this (-items this)))}})
