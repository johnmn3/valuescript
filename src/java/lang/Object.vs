(ns java.lang.Object
  "java.lang.Object — the root class (UP1 A6a; the clinj model, contract test/up1-conformance/A6-CONTRACT.md).
   (Object.) is a fresh instance, equal only to itself (an :id from a counter), as `locking` and
   identity-keyed tables need; its toString is java.lang.Object@<hex hashCode>. Object's getClass / equals /
   hashCode / toString for every other value are vs.interop's (object-method); a class with its own registers it.
   string-hash (String.hashCode's arithmetic) lives here, the root every class file may require." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn string-hash
  "String.hashCode of s: s[0]*31^(n-1) + … + s[n-1] in int arithmetic, over UTF-16 code units"
  [s]
  (reduce (fn [h cp]
            (if (> cp 65535)
              (let [v (- cp 65536)
                    h (bit-or (+ (* 31 h) (+ 55296 (quot v 1024))) 0)]
                (bit-or (+ (* 31 h) (+ 56320 (rem v 1024))) 0))
              (bit-or (+ (* 31 h) cp) 0)))
          0
          (map int s)))

(def counter (atom 0))

(defn hex
  "Integer.toHexString of a non-negative int"
  [n]
  (loop [n n acc '()]
    (let [q (quot n 16) d (- n (* q 16)) acc (cons (subs "0123456789abcdef" d (+ d 1)) acc)]
      (if (= q 0) (apply str acc) (recur q acc)))))

(defn object?* [x] (and (map? x) (= (get x :vs-type) "java.lang.Object")))

(i/register-class! "java.lang.Object"
  {:super nil
   :interfaces []
   :ctor (fn [] (i/new-object "java.lang.Object" {:id (swap! counter inc)}))
   :methods {"hashCode" (fn [this]
                          ;; a value no loaded class file answers hashCode for: vs.interop's object-method, the JDK's way
                          ;; (String's s[0]*31^(n-1)+…, Boolean's 1231 / 1237, an int's own value)
                          (if (object?* this) (get this :id) ((i/object-method this "hashCode" nil) this)))
             "toString" (fn [this]
                          (if (object?* this)
                            (str "java.lang.Object@" (hex (get this :id)))
                            ((i/object-method this "toString" nil) this)))}})
