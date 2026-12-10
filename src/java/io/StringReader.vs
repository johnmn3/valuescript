(ns java.io.StringReader
  "java.io.StringReader — a reader over a string (UP1 A6b; the JDK's StringReader): ready is always true, mark is
   supported (its limit ignored) and reset returns to the mark or to the start, skip moves forward or, when
   negative, back. State: the string, a byte cursor, the mark. The string is walked by byte (.-length, .charCodeAt,
   .slice)."
  {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Reader :as r]))

(defn -char-at
  "the code point at byte `k` of the UTF-8 string `s` (`n` bytes) and its width: [cp width]; a stray byte is U+FFFD"
  [s k n]
  (let [b (.charCodeAt s k)]
    (if (< b 128)
      [b 1]
      (let [w (min (- n k) (cond (< b 192) 1 (< b 224) 2 (< b 240) 3 :else 4))]
        (if (< b 192) [65533 1] [(int (first (.slice s k (+ k w)))) w])))))

(defn -read-from
  "up to `n` code points of the string `s` from byte `k`: [code-points next-byte], nil when `k` is at its end"
  [s k n]
  (let [len (.-length s)]
    (if (>= k len)
      nil
      (loop [k k out []]
        (if (or (>= k len) (>= (count out) n))
          [out k]
          (let [[c w] (-char-at s k len)] (recur (+ k w) (conj out c))))))))

(defn- back
  "the byte of the character before byte `k` of `s`"
  [s k]
  (loop [j (dec k)]
    (if (and (> j 0) (= 128 (bit-and (.charCodeAt s j) 192))) (recur (dec j)) j)))

(defn- open-state [this]
  (let [s @(r/-st this)] (if (get s :closed) (r/-closed!) s)))

(defn -read-text
  "`-readText` (fast-lines; BufferedReader's text buffer reads it): the text from the cursor, at most `n` bytes and
   never cutting a UTF-8 sequence, one slice (vs.core/rt-ssub, bytes); nil at the end. MEASURED (fast-lines lalloc,
   -z worktree, 2026-11-24): a file reader over CRLF text — lane D2's -of-text hands a text with a \\r to a
   BufferedReader over this class — allocated 227,332 B a readLine through -readChars' code points"
  [this n]
  (let [s (open-state this) st (get s :s) len (.-length st) k (get s :pos)]
    (if (>= k len)
      nil
      (let [e (min len (+ k (max n 4)))
            e (loop [e e] (if (and (< e len) (> e k) (= 128 (bit-and (vs.core/rt-str-byte-at st e) 192))) (recur (dec e)) e))]
        (swap! (r/-st this) assoc :pos e)
        (vs.core/rt-ssub st k e)))))

(defn -methods
  "the methods of a reader whose state is {:s :pos :mark :closed} (StringReader, CharArrayReader)"
  [ready-fn]
  {"-readText"     -read-text
   "-readChars"    (fn [this n]
                     (let [s (open-state this)
                           got (-read-from (get s :s) (get s :pos) n)]
                       (if (nil? got)
                         nil
                         (do (swap! (r/-st this) assoc :pos (second got)) (first got)))))
   "-ready"        ready-fn
   "ready"         ready-fn
   "markSupported" (fn [this] true)
   "mark"          (fn [this limit]
                     (if (< limit 0) (i/throw! "java.lang.IllegalArgumentException" "Read-ahead limit < 0"))
                     (let [s (open-state this)] (swap! (r/-st this) assoc :mark (get s :pos)) nil))
   "reset"         (fn [this] (let [s (open-state this)] (swap! (r/-st this) assoc :pos (get s :mark)) nil))
   "skip"          (fn [this n]
                     (let [s (open-state this) st (get s :s) len (.-length st)]
                       (if (>= (get s :pos) len)
                         0
                         (loop [k (get s :pos) m 0]
                           (cond
                             (and (> n 0) (< m n) (< k len))
                               (recur (+ k (second (-char-at st k len))) (inc m))
                             (and (< n 0) (< m (- n)) (> k 0))
                               (recur (back st k) (inc m))
                             :else (do (swap! (r/-st this) assoc :pos k) (if (< n 0) (- m) m)))))))
   "close"         (fn [this] (swap! (r/-st this) assoc :closed true) nil)})

(i/register-class! "java.io.StringReader"
  {:super "java.io.Reader" :interfaces []
   :ctor (fn [s]
           (if (nil? s) (i/throw! "java.lang.NullPointerException" nil))
           (i/new-object "java.io.StringReader" {:st (atom {:s (str s) :pos 0 :mark 0 :closed false})}))
   :methods (-methods (fn [this] (open-state this) true))})
