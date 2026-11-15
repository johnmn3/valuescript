(ns java.io.PushbackReader
  "java.io.PushbackReader — a reader whose characters can be pushed back (UP1 A6b; the JDK's): unread a character
   (a code point or a char) or a char array, up to the buffer's size (1 by default; overflow is
   java.io.IOException \"Pushback buffer overflow\"); pushed-back characters are read first. mark / reset are not
   supported. State: :in, :pb (the pushed-back code points, the next first), :size, :closed." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Reader :as r]
            [java.io.FilterReader]))

(defn -state [in size]
  (if (<= size 0) (i/throw! "java.lang.IllegalArgumentException" "size <= 0"))
  {:in in :pb [] :size size :closed false})

(defn- open-state [this]
  (let [s @(r/-st this)] (if (get s :closed) (r/-closed!) s)))

(defn -code-of
  "a character as its code point: a number as itself, a string as its first code point"
  [c]
  (if (number? c) c (int (first (seq (str c))))))

(defn -read
  "PushbackReader.read, every overload"
  ([this]
   (let [s (open-state this) pb (get s :pb)]
     (if (> (count pb) 0)
       (do (reset! (r/-st this) (assoc s :pb (subvec pb 1))) (first pb))
       (i/invoke (get s :in) "read"))))
  ([this cbuf] (-read this cbuf 0 (count cbuf)))
  ([this cbuf off len]
   (let [s (open-state this)]
     (r/-check-range off len (count cbuf))
     (if (= len 0)
       0
       (let [pb (get s :pb)
             avail (min len (count pb))]
         (r/-fill-array! cbuf off (subvec pb 0 avail))
         (reset! (r/-st this) (assoc s :pb (subvec pb avail)))
         (if (< avail len)
           (let [n (i/invoke (get s :in) "read" cbuf (+ off avail) (- len avail))]
             (if (= n -1) (if (= avail 0) -1 avail) (+ avail n)))
           avail))))))

(defn -read-chars
  "pushed-back code points first, then the wrapped reader's"
  [this n]
  (let [s (open-state this) pb (get s :pb)]
    (if (> (count pb) 0)
      (let [k (min n (count pb))]
        (reset! (r/-st this) (assoc s :pb (subvec pb k)))
        (subvec pb 0 k))
      (r/-read-chars (get s :in) n))))

(defn -unread
  "PushbackReader.unread: (c) · (cbuf) · (cbuf off len)"
  ([this c]
   (if (and (not (number? c)) (not (char? c)) (not (string? c)) (not (nil? c)))
     (-unread this c 0 (count c))
     (let [s (open-state this)]
       (if (>= (count (get s :pb)) (get s :size)) (i/throw! "java.io.IOException" "Pushback buffer overflow"))
       (reset! (r/-st this) (assoc s :pb (into [(-code-of c)] (get s :pb))))
       nil)))
  ([this cbuf off len]
   (let [s (open-state this)]
     (if (> len (- (get s :size) (count (get s :pb)))) (i/throw! "java.io.IOException" "Pushback buffer overflow"))
     (reset! (r/-st this) (assoc s :pb (into (mapv -code-of (take len (drop off (seq cbuf)))) (get s :pb))))
     nil)))

(defn -skip [this n]
  (if (< n 0) (i/throw! "java.lang.IllegalArgumentException" "skip value is negative"))
  (let [s (open-state this) pb (get s :pb) avail (count pb)]
    (if (<= n avail)
      (do (reset! (r/-st this) (assoc s :pb (subvec pb n))) n)
      (do (reset! (r/-st this) (assoc s :pb []))
          (+ avail (i/invoke (get s :in) "skip" (- n avail)))))))

(defn -methods
  "the methods PushbackReader registers (LineNumberingPushbackReader reuses them)"
  []
  {"-readChars"    -read-chars
   "-ready"        (fn [this] (let [s (open-state this)]
                                (or (> (count (get s :pb)) 0) (if (i/invoke (get s :in) "ready") true false))))
   "read"          -read
   "unread"        -unread
   "ready"         (fn [this] (let [s (open-state this)]
                                (or (> (count (get s :pb)) 0) (if (i/invoke (get s :in) "ready") true false))))
   "skip"          -skip
   "markSupported" (fn [this] false)
   "mark"          (fn [this limit] (i/throw! "java.io.IOException" "mark/reset not supported"))
   "reset"         (fn [this] (i/throw! "java.io.IOException" "mark/reset not supported"))
   "close"         (fn [this] (let [s @(r/-st this)]
                                (if (get s :closed)
                                  nil
                                  (do (i/invoke (get s :in) "close")
                                      (reset! (r/-st this) (assoc s :closed true :pb []))
                                      nil))))})

(i/register-class! "java.io.PushbackReader"
  {:super "java.io.FilterReader" :interfaces []
   :ctor (fn ([in] (i/new-object "java.io.PushbackReader" {:st (atom (-state in 1))}))
             ([in size] (i/new-object "java.io.PushbackReader" {:st (atom (-state in size))})))
   :methods (-methods)})
