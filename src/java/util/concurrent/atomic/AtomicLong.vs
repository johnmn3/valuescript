(ns java.util.concurrent.atomic.AtomicLong
  "java.util.concurrent.atomic.AtomicLong — the JDK surface (UP1 A6c; A6-CONTRACT.md §4). The value lives in an atom:
   {:vs-type \"java.util.concurrent.atomic.AtomicLong\" :value <atom>}, so every alias sees each update (one thread:
   every compare-and-set that matches wins). An update fn is a ValueScript fn (Clojure 1.12 takes a fn for a
   functional interface) or a shim with applyAsLong. Arithmetic wraps at Long's range as the JDK's does: increments
   and adds are unchecked-add / unchecked-subtract over 64-bit longs. This file's -methods also builds
   AtomicInteger's."
  {:vs/lang true}
  (:require [vs.interop :as i]))

(defn -wrap64
  "a long's two's-complement wrap of a sum or difference: the unchecked ops already wrapped it"
  [x]
  x)

(defn- signed-bits
  "the low `bits` bits of the long v as a signed value (Java's narrowing (int) / (short) / (byte))"
  [v bits]
  (let [m (bit-and v (dec (bit-shift-left 1 bits)))]
    (if (>= m (bit-shift-left 1 (dec bits))) (- m (bit-shift-left 1 bits)) m)))

(defn -apply1 [f x sam] (if (fn? f) (f x) (i/invoke f sam x)))
(defn -apply2 [f x y sam] (if (fn? f) (f x y) (i/invoke f sam x y)))

(defn -methods
  "the method map of a numeric atomic: wrap folds a result into the type's range, sam1 / sam2 name the unary and
   binary operator methods of the JDK's functional interfaces"
  [wrap sam1 sam2]
  (let [cell (fn [this] (get this :value))
        upd  (fn [this f] (let [a (cell this) old (deref a) new (wrap (f old))] (reset! a new) [old new]))
        cas  (fn [this expect update] (let [a (cell this)]
                                        (if (= (deref a) expect) (do (reset! a (wrap update)) true) false)))]
    {"get"              (fn [this] (deref (cell this)))
     "getPlain"         (fn [this] (deref (cell this)))
     "getOpaque"        (fn [this] (deref (cell this)))
     "getAcquire"       (fn [this] (deref (cell this)))
     "set"              (fn [this v] (reset! (cell this) (wrap v)) nil)
     "lazySet"          (fn [this v] (reset! (cell this) (wrap v)) nil)
     "setPlain"         (fn [this v] (reset! (cell this) (wrap v)) nil)
     "setOpaque"        (fn [this v] (reset! (cell this) (wrap v)) nil)
     "setRelease"       (fn [this v] (reset! (cell this) (wrap v)) nil)
     "getAndSet"        (fn [this v] (first (upd this (fn [_] v))))
     "compareAndSet"    (fn [this e u] (cas this e u))
     "weakCompareAndSet" (fn [this e u] (cas this e u))
     "weakCompareAndSetPlain" (fn [this e u] (cas this e u))
     "weakCompareAndSetVolatile" (fn [this e u] (cas this e u))
     "weakCompareAndSetAcquire" (fn [this e u] (cas this e u))
     "weakCompareAndSetRelease" (fn [this e u] (cas this e u))
     "compareAndExchange" (fn [this e u] (let [w (deref (cell this))] (cas this e u) w))
     "getAndIncrement"  (fn [this] (first (upd this (fn [x] (unchecked-add x 1)))))
     "getAndDecrement"  (fn [this] (first (upd this (fn [x] (unchecked-subtract x 1)))))
     "getAndAdd"        (fn [this d] (first (upd this (fn [x] (unchecked-add x d)))))
     "incrementAndGet"  (fn [this] (second (upd this (fn [x] (unchecked-add x 1)))))
     "decrementAndGet"  (fn [this] (second (upd this (fn [x] (unchecked-subtract x 1)))))
     "addAndGet"        (fn [this d] (second (upd this (fn [x] (unchecked-add x d)))))
     "getAndUpdate"     (fn [this f] (first (upd this (fn [x] (-apply1 f x sam1)))))
     "updateAndGet"     (fn [this f] (second (upd this (fn [x] (-apply1 f x sam1)))))
     "getAndAccumulate" (fn [this y f] (first (upd this (fn [x] (-apply2 f x y sam2)))))
     "accumulateAndGet" (fn [this y f] (second (upd this (fn [x] (-apply2 f x y sam2)))))
     "intValue"         (fn [this] (signed-bits (deref (cell this)) 32))
     "longValue"        (fn [this] (deref (cell this)))
     "doubleValue"      (fn [this] (double (deref (cell this))))
     "floatValue"       (fn [this] (double (deref (cell this))))
     "shortValue"       (fn [this] (signed-bits (deref (cell this)) 16))
     "byteValue"        (fn [this] (signed-bits (deref (cell this)) 8))
     "toString"         (fn [this] (str (deref (cell this))))}))

(i/register-class! "java.util.concurrent.atomic.AtomicLong"
  {:super "java.lang.Number"
   :interfaces ["java.io.Serializable"]
   :ctor (fn ([] (i/new-object "java.util.concurrent.atomic.AtomicLong" {:value (atom 0)}))
             ([v] (i/new-object "java.util.concurrent.atomic.AtomicLong" {:value (atom v)})))
   :methods (-methods -wrap64 "applyAsLong" "applyAsLong")})
