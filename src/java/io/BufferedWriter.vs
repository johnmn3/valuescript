(ns java.io.BufferedWriter
  "java.io.BufferedWriter — characters held until 8192 (or the size given) wait, then written to the wrapped writer
   (UP1 A6b); flush and close pass them on, newLine writes \\n. State: :out :parts :n :sz :closed." {:vs/lang true}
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
(defn- fm-flush [m]
  (let [n (get m :n)]
    (if (> @n 0)
      (let [wv (get m :w) text (vs.core/prog-h-writer-text @wv)]
        (vreset! wv (vs.core/rt-stream-new 3))
        (vreset! n 0)
        (let [r (f/-hwrite (get m :fm) text 1)]
          (if (not= r 0) (i/throw! "java.io.IOException" (f/-reason r))))))
    nil))

(defn- fm-write [m x]
  (let [s (if (string? x) x (str x))   ;; Writer.write(int) hands -writeStr a char
        n (+ @(get m :n) (count s))]
    (vs.core/rt-accpush (vs.core/rt-stream-ref @(get m :w) 1) s)
    (vreset! (get m :n) n)
    (if (>= n (get m :sz)) (fm-flush m))
    nil))

(defn -of-file
  "a BufferedWriter of buffer size `sz` over the file at path `p` in UTF-8, appending when `append?`"
  [p append? sz]
  (if (<= sz 0) (i/throw! "java.lang.IllegalArgumentException" "Buffer size <= 0"))
  (let [r (f/-hwrite p "" (if append? 1 0))]
    (if (not= r 0) (f/-fnf p r)))
  (i/new-object "java.io.BufferedWriter"
                {:st (atom {:fm p :w (volatile! (vs.core/rt-stream-new 3)) :n (volatile! 0) :sz sz :closed false})}))

(defn- flush-buffer [this]
  (let [st (w/-st this) s @st]
    (if (get s :fm)
      (fm-flush s)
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
                             (if (get m :closed) (r/-closed!))
                             (if (get m :fm)
                               (fm-write m s)
                               (do (reset! st (assoc m :parts (conj (get m :parts) s) :n (+ (get m :n) (count s))))
                                   (if (>= (+ (get m :n) (count s)) (get m :sz)) (flush-buffer this))))
                             nil))
             ;; write of a string and newLine reach the file mode's pieces directly: one method call a write, not a
             ;; second dispatch of -writeStr through vs.interop/invoke (Writer.write's path, which every other overload
             ;; still takes)
             "write"     (fn ([this x]
                              (let [m @(w/-st this)]
                                (if (and (get m :fm) (string? x))
                                  (do (if (get m :closed) (r/-closed!)) (fm-write m x))
                                  (w/-write this x))))
                             ([this x off len] (w/-write this x off len)))
             "newLine"   (fn [this]
                           (let [m @(w/-st this)]
                             (if (get m :fm)
                               (do (if (get m :closed) (r/-closed!)) (fm-write m "\n"))
                               (w/-write-str this "\n"))))
             "flush"     (fn [this]
                           (if (get @(w/-st this) :closed) (r/-closed!))
                           (flush-buffer this)
                           (if (get @(w/-st this) :fm) nil (i/invoke (get @(w/-st this) :out) "flush")))
             "close"     (fn [this]
                           (let [m @(w/-st this)]
                             (if (get m :closed)
                               nil
                               (do (flush-buffer this)
                                   (swap! (w/-st this) assoc :closed true)
                                   (if (get m :fm) nil (i/invoke (get m :out) "close"))
                                   nil))))}})
