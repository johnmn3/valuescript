(ns clojure.lang.LispReader$StringReader
  "clojure.lang.LispReader$StringReader — the reader macro Clojure's LispReader runs after a string's opening double
   quote (K6: instaparse.cfg's safe-read-string invokes one on *in* under with-in-str, and clout's route grammar reaches
   it at load). An instance is an AFn of (reader doublequote) or (reader doublequote opts pendingForms): it reads chars
   up to the closing quote and answers them as a String. Escapes as LispReader's: \\t \\r \\n \\\\ \\\" \\b \\f and
   \\uXXXX; an octal escape or any other is refused (\"Unsupported escape character\"), and the end of the input before
   the closing quote throws \"EOF while reading string\"." {:vs/lang true}
  (:require [vs.interop :as i]))

;; VS's own reading stream (with-in-str's string reader, kind 5; System/in, kind 4): its text and its byte position
;; (core.vs prog-h-read-line's), the UTF-8 sequence at the position decoded to its code point, the position moved past
;; it; -1 at the end (System/in reads one more chunk first)
(defn- stream-read [r0]
  (let [r (vs.core/prog-h-reader r0)
        stdin? (= (vs.core/rt-stream-kind r) 4)]
    (loop [g 0]
      (let [t (vs.core/prog-h-rd-text r)
            p (vs.core/prog-h-rd-pos r)
            n (vs.core/rt-strlen t)]
        (if (< p n)
          (let [b (vs.core/rt-str-byte-at t p)
                k (cond (< b 128) 1 (< b 224) 2 (< b 240) 3 :else 4)
                k (if (> (+ p k) n) (- n p) k)
                c (loop [j 1 c (cond (= k 1) b (= k 2) (bit-and b 31) (= k 3) (bit-and b 15) :else (bit-and b 7))]
                    (if (< j k)
                      (recur (+ j 1) (+ (* c 64) (bit-and (vs.core/rt-str-byte-at t (+ p j)) 63)))
                      c))]
            (vs.core/rt-stream-set! r 2 (+ p k))
            c)
          (if (if stdin? (vs.core/prog-h-stdin-more r) false) (recur 0) -1))))))

(defn- rch
  "Reader.read: the next char's code, -1 at the end. On THE DEFAULT CORE *in* under with-in-str is a cohost io reader (a
   map with :cohost/kind), whose Reader.read is cohost.shim/-read — the member a program's own (.read r) is rewritten to;
   this namespace is the language's and is not rewritten, so it asks for that member by name"
  [r]
  (cond (vs.core/rt-stream? r) (stream-read r)
        (and (map? r) (contains? r :cohost/kind))
        (let [v (resolve 'cohost.shim/-read)]
          (if v ((deref v) r) (.read r)))
        :else (.read r)))

(defn- eof! [] (throw (ex-info "EOF while reading string" {})))

(defn- hex-digit [c]
  (cond (and (>= c 48) (<= c 57)) (- c 48)
        (and (>= c 65) (<= c 70)) (- c 55)
        (and (>= c 97) (<= c 102)) (- c 87)
        :else -1))

(defn- read-unicode
  "the four hex digits after \\u, as the char's code"
  [r]
  (loop [k 0 v 0]
    (if (< k 4)
      (let [c (rch r)
            d (if (= c -1) (eof!) (hex-digit c))]
        (if (< d 0)
          (throw (ex-info (str "Invalid digit: " (char c)) {}))
          (recur (+ k 1) (+ (* v 16) d))))
      v)))

(defn- read-escape [r]
  (let [e (rch r)]
    (cond (= e -1) (eof!)
          (= e 116) \tab
          (= e 114) \return
          (= e 110) \newline
          (= e 92) \\
          (= e 34) \"
          (= e 98) \backspace
          (= e 102) \formfeed
          (= e 117) (char (read-unicode r))
          :else (throw (ex-info (str "Unsupported escape character: \\" (char e)) {})))))

(defn read-string-body
  "the chars up to the closing double quote, escapes taken, as a String"
  [r]
  (loop [acc []]
    (let [c (rch r)]
      (cond (= c -1) (eof!)
            (= c 34) (apply str acc)
            (= c 92) (recur (conj acc (read-escape r)))
            :else (recur (conj acc (char c)))))))

(defn- string-reader []
  (fn ([r q] (read-string-body r))
      ([r q opts pending] (read-string-body r))))

(i/register-class! "clojure.lang.LispReader$StringReader"
  {:super "clojure.lang.AFn"
   :interfaces []
   :ctor (fn [] (string-reader))})
