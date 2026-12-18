(ns java.lang.Math
  "java.lang.Math — the JDK surface (UP1 A6a; the clinj model, contract test/up1-conformance/A6-CONTRACT.md).

   Every method answers what java.lang.StrictMath answers. The JDK's own Math delegates its transcendental methods
   to StrictMath (HotSpot may substitute an intrinsic within an ulp; this runtime has none to substitute), and the
   others are exactly specified — one answer either way. Math.random has a generator of its own, as the JDK's.

   The rules of the surface are StrictMath's (java/lang/StrictMath.vs): an integer argument is a long and a float
   one a double; a method the JDK types double answers a double; a non-number is the reflector's
   IllegalArgumentException for an overloaded method, ClassCastException (NullPointerException for nil) for one
   with a single double parameter; the *Exact family's ArithmeticException \"long overflow\" (toIntExact's
   \"integer overflow\"), floorDiv's \"/ by zero\"." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.StrictMath :as sm]
            [java.util.Random]))

(def E 2.718281828459045)
(def PI 3.141592653589793)
(def TAU 6.283185307179586)

(defn sin [a] (sm/sin a))
(defn cos [a] (sm/cos a))
(defn tan [a] (sm/tan a))
(defn asin [a] (sm/asin a))
(defn acos [a] (sm/acos a))
(defn atan [a] (sm/atan a))
(defn atan2 [y x] (sm/atan2 y x))
(defn sinh [x] (sm/sinh x))
(defn cosh [x] (sm/cosh x))
(defn tanh [x] (sm/tanh x))
(defn exp [a] (sm/exp a))
(defn expm1 [x] (sm/expm1 x))
(defn log [a] (sm/log a))
(defn log10 [a] (sm/log10 a))
(defn log1p [x] (sm/log1p x))
(defn sqrt [a] (sm/sqrt a))
(defn cbrt [a] (sm/cbrt a))
(defn hypot [x y] (sm/hypot x y))
(defn pow [a b] (sm/pow a b))
(defn IEEEremainder [f1 f2] (sm/IEEEremainder f1 f2))
(defn toRadians [angdeg] (sm/toRadians angdeg))
(defn toDegrees [angrad] (sm/toDegrees angrad))

(defn floor [a] (sm/floor a))
(defn ceil [a] (sm/ceil a))
(defn rint [a] (sm/rint a))
(defn round [a] (sm/round a))
(defn abs [a] (sm/abs a))
(defn max [a b] (sm/max a b))
(defn min [a b] (sm/min a b))
(defn clamp [value lo hi] (sm/clamp value lo hi))
(defn signum [d] (sm/signum d))
(defn copySign [magnitude sign] (sm/copySign magnitude sign))
(defn ulp [d] (sm/ulp d))
(defn getExponent [d] (sm/getExponent d))
(defn nextUp [d] (sm/nextUp d))
(defn nextDown [d] (sm/nextDown d))
(defn nextAfter [start direction] (sm/nextAfter start direction))
(defn scalb [d n] (sm/scalb d n))

(defn addExact [a b] (sm/addExact a b))
(defn subtractExact [a b] (sm/subtractExact a b))
(defn multiplyExact [a b] (sm/multiplyExact a b))
(defn incrementExact [a] (sm/incrementExact a))
(defn decrementExact [a] (sm/decrementExact a))
(defn negateExact [a] (sm/negateExact a))
(defn toIntExact [value] (sm/toIntExact value))
(defn absExact [a] (sm/absExact a))
(defn multiplyFull [x y] (sm/multiplyFull x y))
(defn multiplyHigh [x y] (sm/multiplyHigh x y))
(defn floorDiv [x y] (sm/floorDiv x y))
(defn floorMod [x y] (sm/floorMod x y))
(defn ceilDiv [x y] (sm/ceilDiv x y))
(defn ceilMod [x y] (sm/ceilMod x y))
(defn divideExact [x y] (sm/divideExact x y))
(defn floorDivExact [x y] (sm/floorDivExact x y))
(defn ceilDivExact [x y] (sm/ceilDivExact x y))

(def -rng (atom nil))

(defn random
  "Math.random: a double in [0, 1) from the class's own java.util.Random, created on first use"
  []
  (let [g (deref -rng)
        g (if (nil? g) (reset! -rng (i/construct "java.util.Random")) g)]
    (sm/-dbl (i/invoke g "nextDouble"))))

(i/register-class! "java.lang.Math" {:super "java.lang.Object" :interfaces []})
