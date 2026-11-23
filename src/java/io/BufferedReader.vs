(ns java.io.BufferedReader
  "java.io.BufferedReader — the JDK's buffering algorithm ported (UP1 A6b): a buffer of `cap` (8192) characters
   refilled from the underlying reader, mark(limit) kept across refills while fewer than `limit` characters are read
   past it (then `Mark invalid`), the LF owed after a CR-ended readLine skipped by the next read and saved with a
   mark, the large-read bypass of read(cbuf off len). State keys: :in :cb (the buffer, a vector of code points)
   :nc nChars :nx nextChar :mk markedChar (-1 unmarked, -2 invalidated) :lim readAheadLimit :slf skipLF
   :mslf markedSkipLF :cap cb.length :closed." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Reader :as r]
            [java.nio.charset.Charset :as cs]
            [clojure.string :as str]))

(defn -state
  "a BufferedReader's fields over the reader `in`, buffer size `sz`"
  [in sz]
  (if (<= sz 0) (i/throw! "java.lang.IllegalArgumentException" "Buffer size <= 0"))
  {:in in :cb [] :nc 0 :nx 0 :mk -1 :lim 0 :slf false :mslf false :cap sz :closed false})

(defn- ensure-open [s] (if (get s :closed) (r/-closed!) s))

(defn- in-ready? [in] (let [x (i/invoke in "ready")] (if x true false)))

(defn- fill
  "BufferedReader.fill over the state map `s`: the state after one read of the underlying reader"
  [s]
  (let [mk (get s :mk)
        delta (- (get s :nx) mk)
        [s dst base] (cond
                       (< mk 0) [s 0 []]
                       (>= delta (get s :lim)) [(assoc s :mk -2 :lim 0) 0 []]
                       :else (let [keep (subvec (get s :cb) mk (get s :nx))
                                   cap (if (<= (get s :lim) (get s :cap)) (get s :cap) (get s :lim))]
                               [(assoc s :cb keep :mk 0 :nx delta :nc delta :cap cap) delta keep]))
        v (r/-read-chars (get s :in) (- (get s :cap) dst))]
    (if (nil? v)
      s
      (assoc s :cb (into base v) :nc (+ dst (count v)) :nx dst))))

(defn- c-at [s k] (nth (get s :cb) k))

(defn -read1
  "BufferedReader.read(): the next code point, -1 at end of input"
  [this]
  (let [st (r/-st this)]
    (loop []
      (let [s (ensure-open @st)]
        (cond
          (>= (get s :nx) (get s :nc))
            (let [s2 (fill s)]
              (reset! st s2)
              (if (>= (get s2 :nx) (get s2 :nc)) -1 (recur)))
          (get s :slf)
            (do (reset! st (assoc s :slf false :nx (if (= 10 (c-at s (get s :nx))) (inc (get s :nx)) (get s :nx))))
                (recur))
          :else
            (do (reset! st (assoc s :nx (inc (get s :nx))))
                (c-at s (get s :nx))))))))

(defn- read1-buffered [st len]
  (let [s @st]
    (if (>= (get s :nx) (get s :nc))
      nil
      (let [s (if (get s :slf)
                (let [s (assoc s :slf false)]
                  (if (= 10 (c-at s (get s :nx)))
                    (let [s (assoc s :nx (inc (get s :nx)))] (if (>= (get s :nx) (get s :nc)) (fill s) s))
                    s))
                s)]
        (if (>= (get s :nx) (get s :nc))
          (do (reset! st s) nil)
          (let [n (min len (- (get s :nc) (get s :nx)))]
            (reset! st (assoc s :nx (+ (get s :nx) n)))
            (subvec (get s :cb) (get s :nx) (+ (get s :nx) n))))))))

(defn- read1
  "BufferedReader.read1: up to `len` code points, nil at end of input"
  [st len]
  (let [s @st]
    (if (>= (get s :nx) (get s :nc))
      (if (and (>= len (get s :cap)) (< (get s :mk) 0) (not (get s :slf)))
        (r/-read-chars (get s :in) len)
        (do (reset! st (fill s)) (read1-buffered st len)))
      (read1-buffered st len))))

(defn -read-chars
  "read(cbuf, off, len) as code points: one read1, then more while the underlying reader is ready"
  [this len]
  (let [st (r/-st this)]
    (ensure-open @st)
    (let [v (read1 st len)]
      (if (nil? v)
        nil
        (loop [v v]
          (if (and (< (count v) len) (in-ready? (get @st :in)))
            (let [v1 (read1 st (- len (count v)))]
              (if (nil? v1) v (recur (into v v1))))
            v))))))

(defn -read
  "BufferedReader.read, every overload"
  ([this] (-read1 this))
  ([this cbuf] (-read this cbuf 0 (count cbuf)))
  ([this cbuf off len]
   (ensure-open @(r/-st this))
   (r/-check-range off len (count cbuf))
   (if (= len 0)
     0
     (let [v (-read-chars this len)] (if (nil? v) -1 (r/-fill-array! cbuf off v))))))

(defn -read-line
  "BufferedReader.readLine(ignoreLF, term): [line terminated?] — line nil at end of input"
  [this ignore-lf]
  (let [st (r/-st this)]
    (loop [acc nil omit (or ignore-lf (get (ensure-open @st) :slf))]
      (let [s (ensure-open @st)
            s (if (>= (get s :nx) (get s :nc)) (let [s2 (fill s)] (reset! st s2) s2) s)]
        (if (>= (get s :nx) (get s :nc))
          [(if (and (not (nil? acc)) (> (count acc) 0)) (cs/-from-code-points acc) nil) false]
          (let [nx (if (and omit (= 10 (c-at s (get s :nx)))) (inc (get s :nx)) (get s :nx))
                s (assoc s :nx nx :slf false)
                nc (get s :nc)
                e (loop [k nx] (if (and (< k nc) (not= 10 (c-at s k)) (not= 13 (c-at s k))) (recur (inc k)) k))
                chunk (subvec (get s :cb) nx e)
                acc (if (nil? acc) chunk (into acc chunk))]
            (if (< e nc)
              (do (reset! st (assoc s :nx (inc e) :slf (= 13 (c-at s e))))
                  [(cs/-from-code-points acc) true])
              (do (reset! st (assoc s :nx e))
                  (recur acc false)))))))))

(defn -ready [this]
  (let [st (r/-st this)
        s (ensure-open @st)
        s (if (get s :slf)
            (let [s (if (and (>= (get s :nx) (get s :nc)) (in-ready? (get s :in))) (fill s) s)]
              (if (< (get s :nx) (get s :nc))
                (assoc s :slf false :nx (if (= 10 (c-at s (get s :nx))) (inc (get s :nx)) (get s :nx)))
                s))
            s)]
    (reset! st s)
    (or (< (get s :nx) (get s :nc)) (in-ready? (get s :in)))))

(defn -skip [this n]
  (if (< n 0) (i/throw! "java.lang.IllegalArgumentException" "skip value is negative"))
  (let [st (r/-st this)]
    (ensure-open @st)
    (loop [left n]
      (if (<= left 0)
        n
        (let [s @st
              s (if (>= (get s :nx) (get s :nc)) (let [s2 (fill s)] (reset! st s2) s2) s)]
          (if (>= (get s :nx) (get s :nc))
            (- n left)
            (let [s (if (get s :slf)
                      (assoc s :slf false :nx (if (= 10 (c-at s (get s :nx))) (inc (get s :nx)) (get s :nx)))
                      s)
                  d (- (get s :nc) (get s :nx))]
              (if (<= left d)
                (do (reset! st (assoc s :nx (+ (get s :nx) left))) n)
                (do (reset! st (assoc s :nx (get s :nc))) (recur (- left d)))))))))))

(defn -mark [this limit]
  (if (< limit 0) (i/throw! "java.lang.IllegalArgumentException" "Read-ahead limit < 0"))
  (let [s (ensure-open @(r/-st this))]
    (reset! (r/-st this) (assoc s :lim limit :mk (get s :nx) :mslf (get s :slf)))
    nil))

(defn -reset [this]
  (let [s (ensure-open @(r/-st this))]
    (if (< (get s :mk) 0)
      (i/throw! "java.io.IOException" (if (= (get s :mk) -2) "Mark invalid" "Stream not marked")))
    (reset! (r/-st this) (assoc s :nx (get s :mk) :slf (get s :mslf)))
    nil))

(defn -close [this]
  (let [s @(r/-st this)]
    (if (get s :closed)
      nil
      (do (i/invoke (get s :in) "close")
          (reset! (r/-st this) (assoc s :closed true :cb []))
          nil))))

;; ── THE TEXT MODE (lane D2, 2026-11-23): a window over decoded text, no buffer ───────────────────────────────────────
;; A BufferedReader clojure.java.io makes over a file (-of-text) holds the file's decoded text and reads its lines as
;; WINDOWS of it: readLine is vs.core's read-line over a StringReader stream (vs.core/prog-h-read-line — a byte search
;; for the next \n, the line's bytes as its string, the position moved), so a line costs its own string and nothing
;; else: no code-point buffer refilled, no state map rebuilt, no vector of the line's characters. MEASURED before (pair
;; 9556c54e, 2026-11-23, 1,000 vs 2,000 lines of 16 B): (doseq [l (line-seq (io/reader f))] (println l)) allocated
;; 158,533 B a line, the reader's code-point vectors and its state maps. The mode is taken only for a text with no \r:
;; BufferedReader ends a line at a lone \r, read-line does not. Any other method leaves the mode first (-demote!): the
;; state becomes the buffered state over a StringReader at the same byte of the same text — what this reader holds
;; once its buffer is drained — and the method runs as before, so read, mark, reset, skip, ready and close answer as
;; they always did.
;; The mode's state IS the stream: the instance's state atom holds the StringReader stream itself (its text, its byte
;; position, and in its third field, which a StringReader stream leaves unused, the buffer size a demotion needs), so a
;; readLine reads the atom and the stream and nothing else — MEASURED (pair 9556c54e, 2026-11-23, a compiled program,
;; per call): a map `get` 600-800 B, an atom deref 192 B, prog-h-read-line over such a stream 0 B beyond its line.
(defn- tm-stream [text sz]
  (let [r (vs.core/rt-stream-new 5)]
    (vs.core/rt-stream-set! r 1 text)
    (vs.core/rt-stream-set! r 2 0)
    (vs.core/rt-stream-set! r 3 sz)
    r))

(defn -of-text
  "a BufferedReader of buffer size `sz` over the decoded string `text`, reading its lines in the text mode"
  [text sz]
  (if (<= sz 0) (i/throw! "java.lang.IllegalArgumentException" "Buffer size <= 0"))
  (if (str/includes? text "\r")
    (i/construct "java.io.BufferedReader" (i/construct "java.io.StringReader" text) sz)
    (i/new-object "java.io.BufferedReader" {:st (atom (tm-stream text sz))})))

(defn- demote! [this]
  (let [st (r/-st this) tm @st]
    (if (vs.core/rt-stream? tm)
      (let [sr (i/construct "java.io.StringReader" (vs.core/prog-h-rd-text tm))
            cap (vs.core/rt-stream-ref tm 3)]
        (swap! (r/-st sr) assoc :pos (vs.core/prog-h-rd-pos tm))
        (vs.core/rt-stream-set! tm 3 -1)   ;; left: a line source over this stream reads on through readLine (core.vs)
        (reset! st (-state sr cap))
        nil)
      nil)))

(defn- read-line* [this]
  (let [tm @(r/-st this)]
    (if (vs.core/rt-stream? tm) (vs.core/prog-h-read-line tm) (first (-read-line this false)))))

(defn- dm [f] (fn [this & args] (demote! this) (apply f this args)))

(defn -lines
  "BufferedReader.lines: the remaining lines, a lazy seq (the JDK answers a Stream)"
  [this]
  (lazy-seq (let [l (read-line* this)] (if (nil? l) nil (cons l (-lines this))))))

(i/register-class! "java.io.BufferedReader"
  {:super "java.io.Reader" :interfaces []
   :ctor (fn ([in] (i/new-object "java.io.BufferedReader" {:st (atom (-state in 8192))}))
             ([in sz] (i/new-object "java.io.BufferedReader" {:st (atom (-state in sz))})))
   :methods {"-readChars"    (dm -read-chars)
             "-ready"        (dm -ready)
             "read"          (dm -read)
             "readLine"      read-line*
             "ready"         (dm -ready)
             "skip"          (dm -skip)
             "markSupported" (fn [this] true)
             "mark"          (dm -mark)
             "reset"         (dm -reset)
             "close"         (dm -close)
             "lines"         -lines}})
