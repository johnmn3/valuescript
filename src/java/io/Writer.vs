(ns java.io.Writer
  "java.io.Writer — the abstract character writer (UP1 A6b). A concrete writer keeps its fields in one atom, the
   instance's :st, and implements the internal `-writeStr` [this s] (s a string); this class implements the Java
   overloads on it: write (int c) / (String) / (char[]) / (String|char[] off len), append (csq) / (csq start end) /
   (char) answering the writer, flush and close (no-ops here). `-jstr` is Java's String.valueOf: nil is \"null\",
   an instance of a shim class its toString." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.IOException]
            [java.io.Reader]))

(defn -st "the instance's state atom" [this] (get this :st))

(defn -jstr
  "String.valueOf(x)"
  [x]
  (cond (nil? x) "null"
        (string? x) x
        (and (map? x) (string? (get x :vs-type))) (str (i/invoke x "toString"))
        :else (str x)))

(defn -chars-of
  "the characters of a char array (or any seqable of characters / code points) as a string"
  [xs]
  (apply str (map (fn [c] (if (number? c) (char c) (str c))) xs)))

(defn -sub
  "the characters [off, off+len) of the string `s`"
  [s off len]
  (let [cs (vec (seq s))]
    (java.io.Reader/-check-range off len (count cs))
    (apply str (subvec cs off (+ off len)))))

(defn -write-str [this s] (i/invoke this "-writeStr" s))

(defn -write
  "Writer.write, every overload"
  ([this x]
   (cond (number? x) (-write-str this (char x))
         (string? x) (-write-str this x)
         (nil? x) (i/throw! "java.lang.NullPointerException" "Cannot invoke \"String.length()\" because \"str\" is null")
         :else (-write-str this (-chars-of x))))
  ([this x off len]
   (cond (string? x) (-write-str this (-sub x off len))
         (nil? x) (i/throw! "java.lang.NullPointerException" nil)
         :else (let [v (vec x)]
                 (java.io.Reader/-check-range off len (count v))
                 (-write-str this (-chars-of (subvec v off (+ off len))))))))

(defn -append
  "Writer.append: (csq) · (csq start end) · (char); answers the writer"
  ([this x] (-write-str this (if (number? x) (char x) (-jstr x))) this)
  ([this x start end]
   (let [s (-jstr x)
         cs (vec (seq s))]
     (if (or (< start 0) (> end (count cs)) (> start end))
       (i/throw! "java.lang.IndexOutOfBoundsException" (str "start " start ", end " end ", length " (count cs))))
     (-write-str this (apply str (subvec cs start end)))
     this)))

(defn nullWriter []
  (i/new-object "java.io.Writer" {:st (atom {:closed false})}))

(i/register-class! "java.io.Flushable" {:super nil :interfaces []})
(i/register-class! "java.lang.Appendable" {:super nil :interfaces []})

(i/register-class! "java.io.Writer"
  {:super "java.lang.Object" :interfaces ["java.lang.Appendable" "java.io.Closeable" "java.io.Flushable"]
   :methods {"-writeStr" (fn [this s] (if (get @(-st this) :closed) (java.io.Reader/-closed!) nil))
             "write"     -write
             "append"    -append
             "flush"     (fn [this] nil)
             "close"     (fn [this] (swap! (-st this) assoc :closed true) nil)}})
