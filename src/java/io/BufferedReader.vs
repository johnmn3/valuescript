(ns java.io.BufferedReader
  "java.io.BufferedReader — the JDK's buffering algorithm ported (UP1 A6b): a buffer of `cap` (8192) characters
   refilled from the underlying reader, mark(limit) kept across refills while fewer than `limit` characters are read
   past it (then `Mark invalid`), the LF owed after a CR-ended readLine skipped by the next read and saved with a
   mark, the large-read bypass of read(cbuf off len). State keys: :in :cb (the buffer, a vector of code points)
   :nc nChars :nx nextChar :mk markedChar (-1 unmarked, -2 invalidated) :lim readAheadLimit :slf skipLF
   :mslf markedSkipLF :cap cb.length :closed.
   THE TEXT BUFFER (fast-lines): over a reader that answers `-readText` (InputStreamReader, FileReader: :rt, its fn,
   looked up once), an unmarked BufferedReader whose code-point buffer is empty keeps what it read as ONE STRING, :tb,
   read from byte :tp (the language's own namespaces index strings in bytes; \\n and \\r are ASCII, and no UTF-8
   continuation byte is either). readLine finds the line's end with vs.core/rt-str-find (natively) and answers
   (rt-ssub tb tp e): one string a line, no code point vector, no per-character step. :cr caches the next \\r at or past
   :tp (-1 not known), so a file with none is searched for one once a buffer. `-readLines` (vs.interop/line-seq's
   batch) answers every whole line left in the buffer at once — clojure.string/split-lines of their bytes, a line
   view whose strings are made only when read — when no LONE \\r can be among them (split-lines splits \\r\\n too);
   when one can, the batch is scanned line by line (-scan-batch: the lines made as readLine makes them, the per-line
   state traffic saved), because split-lines does not split on a lone \\r. readLine over whole lines with no lone
   \\r is a NATIVE RUN (:ts, arm-ts): vs.core's read-line over a StringReader stream of the buffer. Every
   other method (read, skip, ready, mark, reset, close) first moves the rest of :tb into the code-point buffer
   (spill!), so each keeps the JDK's algorithm exactly." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Reader :as r]
            [java.nio.charset.Charset :as cs]
            [clojure.string :as str]))

(defn -state
  "a BufferedReader's fields over the reader `in`, buffer size `sz`"
  [in sz]
  (if (<= sz 0) (i/throw! "java.lang.IllegalArgumentException" "Buffer size <= 0"))
  {:in in :cb [] :nc 0 :nx 0 :mk -1 :lim 0 :slf false :mslf false :cap sz :closed false
   :rt (if (i/-object? in) (i/-own-method (i/class-name-of in) "-readText") nil) :tb nil :tp 0 :cr -1 :lcr nil})

;; ── the text buffer (fast-lines) ───────────────────────────────────────────────────────────────────────────────────
;; Byte positions, read with the byte rows vs.core/rt-str-find, rt-str-find-last, rt-str-byte-at and rt-ssub.
;; MEASURED (fast-lines probe, box 2026-11-24): `.indexOf` here answered a CHAR index on non-ASCII text ("héllo;1\n":
;; 7, the byte is 8), which no byte slice pairs with.
(def -text-chunk 1048576)

(defn- text-mode?
  "can readLine read the text buffer: a -readText reader, unmarked, the code-point buffer empty"
  [s]
  (and (some? (get s :rt)) (< (get s :mk) 0) (>= (get s :nx) (get s :nc))))

(declare next-cr)
(defn- sync-ts
  "the state with the native run (:ts) folded back: its position is the text buffer's :tp, and no run is armed"
  [s]
  (let [ts (get s :ts)] (if (nil? ts) s (assoc s :ts nil :tp (vs.core/prog-h-rd-pos ts)))))

(defn- lone-cr
  "the last LONE \\r (one no \\n follows) before the text buffer's last \\n — the part of it whole lines can hold —
   -1 when none; its byte count when the buffer has no \\n (nothing in it is a native run's); the state carries it (:lcr)
   for its buffer, and arm-ts sets it to its byte count once :tp is past the last \\n (so a tail of lone-\\r lines asks
   once a buffer, never a backward search a line)"
  [s]
  (let [c (get s :lcr)]
    (if (some? c)
      c
      (let [tb (get s :tb) e (vs.core/rt-str-find-last tb "\n")]
        (if (nil? e)
          (vs.core/byte-count tb)
          (loop [i (vs.core/rt-str-find tb "\r" 0) last -1]
            (if (or (nil? i) (>= i e))
              last
              (recur (vs.core/rt-str-find tb "\r" (inc i))
                     (if (= 10 (vs.core/rt-str-byte-at tb (inc i))) last i)))))))))

(defn- arm-ts
  "the state with a NATIVE RUN armed when the text buffer's whole lines from :tp hold no LONE \\r (\\r\\n is fine:
   vs.core's read-line drops the \\r of a \\r\\n): :ts a StringReader stream (vs.core, kind 5) over the buffer's bytes
   to its last \\n, at :tp (past a \\n :slf owes) — readLine is then vs.core/prog-h-read-line over it, one native
   search and the line's own string, no state map read or written a line. Else the state as it was (with :lcr)"
  [s]
  (let [tb (get s :tb) tp0 (get s :tp)]
    (if (or (nil? tb) (>= tp0 (vs.core/byte-count tb)))
      s
      (let [tp (if (and (get s :slf) (= 10 (vs.core/rt-str-byte-at tb tp0))) (inc tp0) tp0)
            lc (lone-cr s)
            e (if (>= lc tp) nil (vs.core/rt-str-find-last tb "\n"))]
        (cond
          (>= lc tp) (if (= lc (get s :lcr)) s (assoc s :lcr lc))
          (< e tp) (assoc s :lcr (vs.core/byte-count tb))
          :else
          (let [ts (vs.core/rt-stream-new 5)]
            (vs.core/rt-stream-set! ts 1 (vs.core/rt-ssub tb 0 (inc e)))
            (vs.core/rt-stream-set! ts 2 tp)
            (assoc s :ts ts :tp tp :slf false :lcr lc)))))))

(defn- spill
  "the state with the text buffer's rest moved into the code-point buffer (the JDK algorithm's own state)"
  [s0]
  (let [s (sync-ts s0) tb (get s :tb)]
    (if (nil? tb)
      s
      (let [tp (get s :tp)
            cps (if (< tp (vs.core/byte-count tb)) (cs/-code-points (vs.core/rt-ssub tb tp (vs.core/byte-count tb))) [])]
        (assoc s :tb nil :tp 0 :cr -1 :lcr nil :cb cps :nx 0 :nc (count cps))))))

(defn- spill! [st] (let [s @st] (if (nil? (get s :tb)) s (let [s2 (spill s)] (reset! st s2) s2))))

(defn- refill
  "the state with a fresh text buffer, or nil at end of input (the state then has none)"
  [st s]
  (loop [k 0]
    (let [t ((get s :rt) (get s :in) -text-chunk)]
      (cond (nil? t) (do (reset! st (assoc s :tb nil :tp 0 :cr -1 :lcr nil)) nil)
            (= 0 (vs.core/byte-count t)) (recur (inc k))
            :else (let [s2 (assoc s :tb t :tp 0 :cr -1 :lcr nil)] (reset! st s2) s2)))))

(defn- next-cr
  "the next \\r at or past p in s's text buffer, (vs.core/byte-count tb) when none; the state carries it"
  [s p]
  (let [c (get s :cr)]
    (if (>= c p)
      c
      (let [tb (get s :tb) i (vs.core/rt-str-find tb "\r" p)] (if (nil? i) (vs.core/byte-count tb) i)))))

(defn- text-line
  "readLine over the text buffer: [line terminated?], line nil at end of input"
  [st omit0]
  (loop [acc nil omit omit0]
    (let [s @st
          s (if (or (nil? (get s :tb)) (>= (get s :tp) (vs.core/byte-count (get s :tb)))) (refill st s) s)]
      (if (nil? s)
        [(if (and (some? acc) (> (count acc) 0)) acc nil) false]
        (let [tb (get s :tb) n (vs.core/byte-count tb) tp (get s :tp)
              p (if (and omit (= 10 (vs.core/rt-str-byte-at tb tp))) (inc tp) tp)]
          (if (>= p n)
            (do (reset! st (assoc s :tp p :slf false)) (recur acc false))
            (let [nl (vs.core/rt-str-find tb "\n" p)
                  nl (if (nil? nl) n nl)
                  cr (next-cr s p)
                  e (min nl cr)]
              (if (< e n)
                (let [line (vs.core/rt-ssub tb p e)]
                  (reset! st (assoc s :tp (inc e) :slf (= e cr) :cr cr))
                  [(if (nil? acc) line (str acc line)) true])
                (do (reset! st (assoc s :tp n :slf false :cr cr))
                    (recur (if (nil? acc) (vs.core/rt-ssub tb p n) (str acc (vs.core/rt-ssub tb p n))) false))))))))))

(defn- last-whole
  "the end (exclusive) of the last whole line at or past p in tb whose next line is not empty — so split-lines
   (which drops a trailing run of empty lines) answers every line readLine would — or p when there is none. A line
   ends at \\n or \\r\\n (the caller has made sure no lone \\r lies past p)"
  [tb p]
  (let [e (vs.core/rt-str-find-last tb "\n")]
    (if (or (nil? e) (< e p))
      p
      (loop [e e]
        (let [t (if (and (> e p) (= 13 (vs.core/rt-str-byte-at tb (dec e)))) (dec e) e)]
          (cond (<= t p) p
                (= 10 (vs.core/rt-str-byte-at tb (dec t))) (recur (dec t))
                :else (inc e)))))))

(defn- -scan-batch
  "the whole lines of tb from p, as [lines new-p cr] — a line counts when its terminator (\\n, \\r, or \\r\\n)
   is wholly in tb: a \\r at the buffer's last byte may be half of a \\r\\n and stops the batch before its
   line, as does a line with no terminator in tb (both are -read-line's, whose skip-LF state reads them
   exactly). cr is that stopping \\r, or (vs.core/byte-count tb) when the batch stopped at an unterminated line (no \\r
   at or past new-p in tb). nil when no line is whole. The lines are made one by one (rt-ssub), as readLine
   makes them — the batch saves the per-line state traffic, not the line strings"
  [tb p]
  (let [n (vs.core/byte-count tb)]
    (loop [p p lines []]
      (let [nl (vs.core/rt-str-find tb "\n" p)
            nl (if (nil? nl) n nl)
            cr (vs.core/rt-str-find tb "\r" p)
            cr (if (nil? cr) n cr)
            e (min nl cr)]
        (cond
          (>= e n)
            (if (empty? lines) nil [lines p n])
          (= e cr)
            (cond
              (= (inc e) n) (if (empty? lines) nil [lines p e])
              (= 10 (vs.core/rt-str-byte-at tb (inc e)))
                (recur (+ e 2) (conj lines (vs.core/rt-ssub tb p e)))
              :else (recur (inc e) (conj lines (vs.core/rt-ssub tb p e))))
          :else (recur (inc e) (conj lines (vs.core/rt-ssub tb p e))))))))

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
    (spill! st)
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
    (ensure-open (spill! st))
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
  (let [st (r/-st this) s00 @st ts (get s00 :ts)
        line (if (or (nil? ts) ignore-lf) nil (vs.core/prog-h-read-line ts))]
    (if (some? line)
      [line true]
    (let [s0 (ensure-open (sync-ts s00))]
    (if (some? ts) (reset! st s0))
    (if (text-mode? s0)
      (let [r (text-line st (or ignore-lf (get s0 :slf)))
            s1 @st
            s2 (arm-ts s1)]
        (if (or (some? (get s2 :ts)) (not= (get s1 :lcr) (get s2 :lcr))) (reset! st s2))
        r)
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
                  (recur acc false))))))))))))

(defn -read-lines
  "`-readLines` (vs.interop/line-seq's batch): the whole lines left in the text buffer, at least one, as one
   clojure.string/split-lines — or, when a lone \\r can be among them, as -scan-batch's vector of them — or the
   next line alone, as readLine reads it — nil at end of input"
  [this]
  (let [st (r/-st this) s (ensure-open (sync-ts @st))]
    (cond
      ;; a subclass (LineNumberReader) keeps its own readLine: its lines one at a time, through it
      (not= "java.io.BufferedReader" (i/class-name-of this))
        (let [l (i/invoke this "readLine")] (if (nil? l) nil [l]))
      (or (some? (get @st :ts)) (not (text-mode? s)))
        (let [l (first (-read-line this false))] (if (nil? l) nil [l]))
      :else
      (let [s (if (or (nil? (get s :tb)) (>= (get s :tp) (vs.core/byte-count (get s :tb)))) (refill st s) s)]
        (if (nil? s)
          nil
          (let [tb (get s :tb) tp (get s :tp)
                tp (if (and (get s :slf) (= 10 (vs.core/rt-str-byte-at tb tp))) (inc tp) tp)
                s (assoc s :tp tp :slf false)
                lc (lone-cr s)
                s (assoc s :lcr lc)
                e (if (>= lc tp) tp (last-whole tb tp))]
            (reset! st s)
            (cond
              ;; a lone \r past tp: split-lines does not split on it, so the batch is scanned line by line
              (>= lc tp)
                (let [b (-scan-batch tb tp)]
                  (if (nil? b)
                    (let [l (first (-read-line this false))] (if (nil? l) nil [l]))
                    (do (reset! st (assoc s :tp (nth b 1) :cr (nth b 2))) (nth b 0))))
              (<= e tp)
                (let [l (first (-read-line this false))] (if (nil? l) nil [l]))
              :else
              (do (reset! st (assoc s :tp e))
                  (str/split-lines (vs.core/rt-ssub tb tp e))))))))))

(defn -ready [this]
  (let [st (r/-st this)
        s (ensure-open (spill! st))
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
    (ensure-open (spill! st))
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
  (let [s (ensure-open (spill! (r/-st this)))]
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
          (reset! (r/-st this) (assoc s :closed true :cb [] :tb nil :ts nil))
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
             "lines"         -lines
             "-readLines"    (dm -read-lines)}})
