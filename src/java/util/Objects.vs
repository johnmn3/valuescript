(ns java.util.Objects
  "java.util.Objects — the JDK surface (UP1 A6c; A6-CONTRACT.md §4), and the one place the java.util classes read a
   value's Java equals / hashCode / toString (String.valueOf) — through java.util.AbstractCollection's helpers (a shim
   instance answers through its own methods; a ValueScript value by =, by hash, and by str, nil as \"null\", until
   A6a registers the JDK methods of VS's own values).

   Two statics carry core names, as the contract keeps the literal Java names: Objects/hash and Objects/compare. They
   are reached by their qualified names only (java.util.Objects/hash): the link binds a bare core name to the core
   fn, never to a library's defn (boot.wat $lk_nameeq, 50e4a5db) — so an unqualified hash in this file is core hash." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.AbstractCollection :as ac]))

(defn -java-str [x] (ac/-java-str x))
(defn -java-equals [x y] (ac/-java-equals x y))
(defn -java-hash [x] (ac/-java-hash x))
(defn -int32 [x] (ac/-int32 x))

(defn equals [a b] (if (nil? a) (nil? b) (-java-equals a b)))
(defn deepEquals [a b] (equals a b))
(defn hashCode [o] (-java-hash o))

(defn hash
  "Objects/hash: Arrays.hashCode of the values — 31 * h + hashCode, from 1, in int arithmetic"
  [& values]
  (loop [h 1 vs (seq values)]
    (if (nil? vs) h (recur (-int32 (+ (* 31 h) (-java-hash (first vs)))) (next vs)))))

(defn toString
  ([o] (-java-str o))
  ([o null-default] (if (nil? o) null-default (-java-str o))))

(defn toIdentityString [o]
  (when (nil? o) (i/throw! "java.lang.NullPointerException" nil))
  (str (i/class-name-of o) "@" (clojure.core/hash o)))

(defn -call0 [supplier] (if (fn? supplier) (supplier) (i/invoke supplier "get")))

(defn requireNonNull
  "Objects/requireNonNull: o, or NullPointerException (with the message, or the supplier's)"
  ([o] (if (nil? o) (i/throw! "java.lang.NullPointerException" nil) o))
  ([o message] (if (nil? o)
                 (i/throw! "java.lang.NullPointerException" (if (or (nil? message) (string? message)) message (-call0 message)))
                 o)))

(defn requireNonNullElse [o default]
  (if (nil? o) (requireNonNull default "defaultObj") o))

(defn requireNonNullElseGet [o supplier]
  (if (nil? o) (requireNonNull (-call0 (requireNonNull supplier "supplier")) "supplier.get()") o))

(defn isNull [o] (nil? o))
(defn nonNull [o] (not (nil? o)))

(defn compare
  "Objects/compare: 0 for the same object, else the comparator's verdict"
  [a b c]
  (if (identical? a b) 0 (if (fn? c) (c a b) (i/invoke c "compare" a b))))

(defn checkIndex [index length]
  (if (or (< index 0) (>= index length))
    (i/throw! "java.lang.IndexOutOfBoundsException" (str "Index " index " out of bounds for length " length))
    index))

(defn checkFromToIndex [from to length]
  (if (or (< from 0) (> from to) (> to length))
    (i/throw! "java.lang.IndexOutOfBoundsException"
              (str "Range [" from ", " to ") out of bounds for length " length))
    from))

(defn checkFromIndexSize [from size length]
  (if (or (< from 0) (< size 0) (< length 0) (> from (- length size)))
    (i/throw! "java.lang.IndexOutOfBoundsException"
              (str "Range [" from ", " from " + " size ") out of bounds for length " length))
    from))
