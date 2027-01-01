(ns java.lang.StringBuilder
  "java.lang.StringBuilder — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). An instance is mutable: {:vs-type \"java.lang.StringBuilder\" :buf
   (atom <string>) :id n}, equal only to itself. The methods are registered on the JDK's own superclass,
   java.lang.AbstractStringBuilder, so java.lang.StringBuffer shares them; indices count UTF-16 units, as
   java.lang.String's do, and append renders its argument as String.valueOf does." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.String :as s]))

(def ids (atom 0))

(defn new-builder
  [fqcn init]
  (i/new-opaque fqcn {:buf (atom init) :id (swap! ids inc)}))

(defn ctor
  "the constructors of a builder class: () · (capacity) · (String / CharSequence); nil is NullPointerException"
  [fqcn]
  (fn ([] (new-builder fqcn ""))
      ([x] (cond (nil? x) (i/throw! "java.lang.NullPointerException"
                                    "Cannot invoke \"String.length()\" because \"str\" is null")
                 (number? x) (if (< x 0)
                               (i/throw! "java.lang.NegativeArraySizeException" (str x))
                               (new-builder fqcn ""))
                 :else (new-builder fqcn (s/cs-arg! x "seq"))))))

(defn content [sb] (deref (i/field sb :buf)))
(defn set-content! [sb v] (reset! (i/field sb :buf) v) sb)
(defn sioobe! [msg] (i/throw! "java.lang.StringIndexOutOfBoundsException" msg))

(defn append!
  ([sb x] (set-content! sb (str (content sb) (if (s/char-array? x) (apply str x) (s/str-of x)))))
  ([sb x start end]
   (if (s/char-array? x)
     (let [n (count x)]
       (if (or (< start 0) (< end 0) (> (+ start end) n))
         (i/throw! "java.lang.IndexOutOfBoundsException"
                   (str "Range [" start ", " start " + " end ") out of bounds for length " n))
         (set-content! sb (str (content sb) (apply str (subvec x start (+ start end)))))))
     (let [t (if (nil? x) "null" (s/cs-arg! x "s"))
           us (s/units t)
           n (count us)]
       (if (or (< start 0) (> start end) (> end n))
         (i/throw! "java.lang.IndexOutOfBoundsException" (str "start " start ", end " end ", length " n))
         (set-content! sb (str (content sb) (s/from-units (subvec us start end)))))))))

(defn insert!
  [sb offset x]
  (let [us (s/units (content sb)) n (count us)]
    (if (or (< offset 0) (> offset n))
      (sioobe! (str "offset " offset ", length " n))
      (set-content! sb (str (s/from-units (subvec us 0 offset))
                            (if (s/char-array? x) (apply str x) (s/str-of x))
                            (s/from-units (subvec us offset n)))))))

(defn check-index!
  [sb k]
  (let [n (count (s/units (content sb)))]
    (if (or (< k 0) (>= k n)) (sioobe! (str "Index " k " out of bounds for length " n)) k)))

(defn delete!
  [sb start end]
  (let [us (s/units (content sb))
        n (count us)
        end (if (> end n) n end)]
    (if (or (< start 0) (> start end))
      (sioobe! (str "start " start ", end " end ", length " n))
      (set-content! sb (s/from-units (vec (concat (subvec us 0 start) (subvec us end n))))))))

(defn replace!
  [sb start end t]
  (let [us (s/units (content sb))
        n (count us)
        end (if (> end n) n end)]
    (if (or (< start 0) (> start n) (> start end))
      (sioobe! (str "start " start ", end " end ", length " n))
      (set-content! sb (str (s/from-units (subvec us 0 start)) (s/cs-arg! t "str") (s/from-units (subvec us end n)))))))

(defn set-length!
  [sb len]
  (let [us (s/units (content sb)) n (count us)]
    (cond (< len 0) (sioobe! (str "String index out of range: " len))
          (<= len n) (set-content! sb (s/from-units (subvec us 0 len)))
          :else (set-content! sb (str (content sb) (apply str (repeat (- len n) (str (char 0)))))))
    nil))

(defn set-char-at!
  [sb k ch]
  (let [us (s/units (content sb)) n (count us)]
    (if (or (< k 0) (>= k n))
      (sioobe! (str "Index " k " out of bounds for length " n))
      (do (set-content! sb (s/from-units (assoc us k (int ch)))) nil))))

(i/register-class! "java.lang.AbstractStringBuilder"
  {:super "java.lang.Object"
   :interfaces ["java.lang.Appendable" "java.lang.CharSequence"]
   :methods {"append"          (fn ([this x] (append! this x)) ([this x a b] (append! this x a b)))
             "appendCodePoint" (fn [this p] (set-content! this (str (content this) (char p))))
             "insert"          (fn [this k x] (insert! this k x))
             "reverse"         (fn [this] (set-content! this (apply str (map char (reverse (s/code-points (s/units (content this))))))))
             "delete"          (fn [this a b] (delete! this a b))
             "deleteCharAt"    (fn [this k] (check-index! this k) (delete! this k (+ k 1)))
             "replace"         (fn [this a b t] (replace! this a b t))
             "setLength"       (fn [this n] (set-length! this n))
             "setCharAt"       (fn [this k ch] (set-char-at! this k ch))
             "length"          (fn [this] (count (s/units (content this))))
             "isEmpty"         (fn [this] (= (content this) ""))
             "capacity"        (fn [this] (let [n (count (s/units (content this)))] (if (< n 16) 16 n)))
             "ensureCapacity"  (fn [this n] nil)
             "trimToSize"      (fn [this] nil)
             "charAt"          (fn [this k] (check-index! this k) (char (nth (s/units (content this)) k)))
             "codePointAt"     (fn [this k] (s/code-point-at (content this) k))
             "indexOf"         (fn ([this t] (s/indexOf* (content this) (s/cs-arg! t "str")))
                                   ([this t from] (s/indexOf* (content this) (s/cs-arg! t "str") from)))
             "lastIndexOf"     (fn ([this t] (s/lastIndexOf* (content this) (s/cs-arg! t "str")))
                                   ([this t from] (s/lastIndexOf* (content this) (s/cs-arg! t "str") from)))
             "substring"       (fn ([this b] (s/substring* (content this) b)) ([this b e] (s/substring* (content this) b e)))
             "subSequence"     (fn [this b e] (s/substring* (content this) b e))
             "chars"           (fn [this] (seq (s/units (content this))))
             "compareTo"       (fn [this o] (s/compareTo* (content this) (content o)))
             "toString"        (fn [this] (content this))
             "hashCode"        (fn [this] (i/field this :id))
             "equals"          (fn [this o] (identical? this o))}})

(i/register-class! "java.lang.StringBuilder"
  {:super "java.lang.AbstractStringBuilder"
   :interfaces ["java.io.Serializable" "java.lang.Comparable" "java.lang.CharSequence"]
   :ctor (ctor "java.lang.StringBuilder")})
