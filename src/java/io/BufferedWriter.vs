(ns java.io.BufferedWriter
  "java.io.BufferedWriter — characters held until 8192 (or the size given) wait, then written to the wrapped writer
   (UP1 A6b); flush and close pass them on, newLine writes \\n. State: :out :parts :n :sz :closed."
  (:require [vs.interop :as i]
            [java.io.Reader :as r]
            [java.io.Writer :as w]
            [java.io.File :as f]))

;; ── THE FILE MODE (lane D2, 2026-11-23): the written strings kept as pieces, joined once per buffer ─────────────────
;; A BufferedWriter clojure.java.io makes over a file path in UTF-8 (-of-file) keeps what is written as PIECES in a
;; StringWriter stream (vs.core's kind 3: a builder the strings are pushed onto as they are, never copied or re-encoded)
;; and a running count, and appends the pieces, joined once, to the file when `sz` characters wait, on flush and on
;; close — what this writer over an OutputStreamWriter over a FileOutputStream did, without a state map rebuilt, a
;; vector conj'd and a byte encoding made per write. MEASURED before (pair 9556c54e, 2026-11-23, 1,000 vs 2,000 lines
;; of 16 B): (doseq [l @a] (.write w l) (.newLine w)) over (io/writer f) allocated 41,018 B a line. The file is
;; created, or truncated unless appending, when the writer is made, as FileOutputStream's constructor does, with its
;; FileNotFoundException; a failed append is its IOException.
;; The open mode's state IS the stream: the instance's state atom holds the StringWriter stream (its builder of pieces;
;; in its second field, which a StringWriter stream leaves unused, the characters waiting; in its third the vector
;; [path sz]), so a write reads the atom and the stream and makes no map lookup — MEASURED (pair 9556c54e, 2026-11-23, a
;; compiled program, per call): a map `get` 608 B, an atom deref 192 B, vreset! 480 B, a stream field read or store and
;; rt-accpush 0-12 B. A full buffer, flush and close swap in a fresh stream (one reset! a buffer); close leaves the map
;; {:closed true :fm path}, which every method then refuses with "Stream closed" as before.
(defn- fm? [m] (vs.core/rt-stream? m))

(defn- fm-stream [pz]
  (let [w (vs.core/rt-stream-new 3)]
    (vs.core/rt-stream-set! w 2 0)
    (vs.core/rt-stream-set! w 3 pz)
    w))

(defn- fm-flush [st w]
  (if (> (vs.core/rt-stream-ref w 2) 0)
    (let [pz (vs.core/rt-stream-ref w 3)
          text (vs.core/prog-h-writer-text w)]
      (reset! st (fm-stream pz))
      (let [r (f/-hwrite (nth pz 0) text 1)]
        (if (not= r 0) (i/throw! "java.io.IOException" (f/-reason r))))))
  nil)

(defn- fm-write [st w x]
  (let [s (if (string? x) x (str x))   ;; Writer.write(int) hands -writeStr a char
        n (+ (vs.core/rt-stream-ref w 2) (vs.core/byte-count s))]
    (vs.core/rt-accpush (vs.core/rt-stream-ref w 1) s)
    (vs.core/rt-stream-set! w 2 n)
    (if (>= n (nth (vs.core/rt-stream-ref w 3) 1)) (fm-flush st w))
    nil))

(defn -of-file
  "a BufferedWriter of buffer size `sz` over the file at path `p` in UTF-8, appending when `append?`"
  [p append? sz]
  (if (<= sz 0) (i/throw! "java.lang.IllegalArgumentException" "Buffer size <= 0"))
  (let [r (f/-hwrite p "" (if append? 1 0))]
    (if (not= r 0) (f/-fnf p r)))
  (i/new-object "java.io.BufferedWriter" {:st (atom (fm-stream [p sz]))}))

(defn- flush-buffer [this]
  (let [st (w/-st this) s @st]
    (if (fm? s)
      (fm-flush st s)
      (if (> (get s :n) 0)
        (do (reset! st (assoc s :parts [] :n 0))
            (i/invoke (get s :out) "write" (apply str (get s :parts))))))
    nil))

(defn- state [out sz]
  (if (<= sz 0) (i/throw! "java.lang.IllegalArgumentException" "Buffer size <= 0"))
  (if (nil? out) (i/throw! "java.lang.NullPointerException" nil))
  {:out out :parts [] :n 0 :sz sz :closed false})

(i/register-class! "java.io.BufferedWriter"
  {:super "java.io.Writer" :interfaces []
   :ctor (fn ([out] (i/new-object "java.io.BufferedWriter" {:st (atom (state out 8192))}))
             ([out sz] (i/new-object "java.io.BufferedWriter" {:st (atom (state out sz))})))
   :methods {"-writeStr" (fn [this s]
                           (let [st (w/-st this) m @st]
                             (if (fm? m)
                               (fm-write st m s)
                               (do (if (get m :closed) (r/-closed!))
                                   (reset! st (assoc m :parts (conj (get m :parts) s) :n (+ (get m :n) (vs.core/byte-count s))))
                                   (if (>= (+ (get m :n) (vs.core/byte-count s)) (get m :sz)) (flush-buffer this))))
                             nil))
             ;; write of a string and newLine reach the file mode's pieces directly: one method call a write, not a
             ;; second dispatch of -writeStr through vs.interop/invoke (Writer.write's path, which every other overload
             ;; still takes)
             "write"     (fn ([this x]
                              (let [st (w/-st this) m @st]
                                (if (if (fm? m) (string? x) false)
                                  (fm-write st m x)
                                  (w/-write this x))))
                             ([this x off len] (w/-write this x off len)))
             "newLine"   (fn [this]
                           (let [st (w/-st this) m @st]
                             (if (fm? m) (fm-write st m "\n") (w/-write-str this "\n"))))
             "flush"     (fn [this]
                           (let [m @(w/-st this)]
                             (if (fm? m)
                               (flush-buffer this)
                               (do (if (get m :closed) (r/-closed!))
                                   (flush-buffer this)
                                   (i/invoke (get @(w/-st this) :out) "flush")))))
             "close"     (fn [this]
                           (let [st (w/-st this) m @st]
                             (cond
                               (fm? m) (do (flush-buffer this)
                                           (reset! st {:closed true :fm (nth (vs.core/rt-stream-ref m 3) 0)})
                                           nil)
                               (get m :closed) nil
                               :else (do (flush-buffer this)
                                         (swap! st assoc :closed true)
                                         (i/invoke (get m :out) "close")
                                         nil))))}})
