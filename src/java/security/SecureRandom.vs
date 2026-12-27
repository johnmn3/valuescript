(ns java.security.SecureRandom
  "java.security.SecureRandom — the JDK's cryptographically strong generator over the host's entropy: every value is
   drawn from WASI random_get through the program-runtime arm System/entropy32 (32 bits a call, a Long in [0, 2^32)).
   There is no seed state: the JDK's default NativePRNG mixes setSeed's bytes into the OS source and never replaces
   it, so setSeed here is accepted and changes nothing a caller can observe. nextBytes fills a mutable byte array with
   signed byte values, as Java's byte[] holds (java.io.InputStream's arrays); nextInt (bound) rejects as the JDK does,
   so every value below the bound is equally likely. ring's cookie-store keys its session cookies with
   crypto.random/bytes, which calls nextBytes on a fresh instance." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.Random]
            [System :as arm]))

(def -p32 4294967296)
(def -p31 2147483648)

(defn -u32 "32 bits of the host's entropy, 0 .. 2^32 - 1" [] (arm/entropy32))

(defn -signed32 [u] (if (>= u -p31) (- u -p32) u))

(defn -next-bytes!
  "fills the mutable array `b` with signed bytes of entropy, four a draw"
  [b]
  (if (or (vector? b) (string? b))
    (i/throw! "java.lang.UnsupportedOperationException" "not a mutable byte array"))
  (let [n (alength b)]
    (loop [k 0]
      (when (< k n)
        (let [u (-u32)]
          (loop [j 0 u u]
            (when (and (< j 4) (< (+ k j) n))
              (let [x (mod u 256)]
                (aset b (+ k j) (if (> x 127) (- x 256) x))
                (recur (inc j) (quot u 256))))))
        (recur (+ k 4)))))
  nil)

(defn -next-int-bounded
  "uniform in [0, bound): the JDK's rejection over 31 bits"
  [bound]
  (if (<= bound 0)
    (i/throw! "java.lang.IllegalArgumentException" "bound must be positive"))
  (loop []
    (let [r (quot (-u32) 2)
          v (mod r bound)]
      (if (> (+ (- r v) (dec bound)) (dec -p31)) (recur) v))))

(defn -new [] (i/new-object "java.security.SecureRandom" {}))

(i/register-class! "java.security.SecureRandom"
  {:super "java.util.Random"
   :interfaces ["java.util.random.RandomGenerator" "java.io.Serializable"]
   :ctor (fn ([] (-new)) ([seed] (-new)))
   :methods
   {"nextBytes"    (fn [this b] (-next-bytes! b))
    "setSeed"      (fn [this seed] nil)
    "getAlgorithm" (fn [this] "NativePRNG")
    "nextInt"      (fn
                     ([this] (-signed32 (-u32)))
                     ([this bound] (-next-int-bounded bound))
                     ([this origin bound]
                      (if (>= origin bound)
                        (i/throw! "java.lang.IllegalArgumentException" "bound must be greater than origin"))
                      (+ origin (-next-int-bounded (- bound origin)))))
    "nextLong"     (fn [this] (+ (* (-signed32 (-u32)) -p32) (-u32)))
    "nextDouble"   (fn [this] (/ (+ (* (quot (-u32) 64) 134217728) (quot (-u32) 32)) 9007199254740992))
    "nextBoolean"  (fn [this] (>= (-u32) -p31))}})

(defn getInstance
  "the generator of the named algorithm: every algorithm is the host's entropy here"
  ([algorithm] (-new))
  ([algorithm provider] (-new)))

(defn getInstanceStrong "the strongest generator: the host's entropy" [] (-new))
