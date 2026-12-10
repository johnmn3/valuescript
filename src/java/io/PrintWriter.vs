(ns java.io.PrintWriter
  "java.io.PrintWriter — formatted text to a writer (UP1 A6b; the JDK's): print / println (line separator \\n) /
   printf / format (vs.core format over the arguments array) / write / append, autoFlush on println, printf and
   format; I/O failures never throw — they set the flag checkError answers. Constructed over a Writer, an
   OutputStream (UTF-8), a java.io.File or a file name (a charset name or Charset may follow). State: :out :auto
   :error :closed." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Writer :as w]
            [java.io.BufferedWriter]
            [java.io.OutputStreamWriter]
            [java.io.FileOutputStream]))

(defn- target
  "the writer a PrintWriter over `x` writes to"
  [x c]
  (cond (string? x) (i/construct "java.io.BufferedWriter"
                                 (i/construct "java.io.OutputStreamWriter" (i/construct "java.io.FileOutputStream" x) c))
        (i/instance-of? "java.io.File" x) (target (get x :path) c)
        (i/instance-of? "java.io.OutputStream" x)
          (i/construct "java.io.BufferedWriter" (i/construct "java.io.OutputStreamWriter" x c))
        (nil? x) (i/throw! "java.lang.NullPointerException" nil)
        :else x))

(defn- make [x c auto]
  (i/new-object "java.io.PrintWriter" {:st (atom {:out (target x c) :auto auto :error false :closed false})}))

(defn- guarded
  "runs `f` on the target writer, an IOException (or a closed PrintWriter) setting the error flag"
  [this f]
  (let [st (w/-st this) m @st]
    (if (get m :closed)
      (swap! st assoc :error true)
      (try (f (get m :out))
           (catch :default e
             (if (i/instance-of? "java.io.IOException" e) (swap! st assoc :error true) (throw e)))))
    nil))

(defn- out-str [this s] (guarded this (fn [o] (i/invoke o "write" s))))

(defn- auto-flush [this] (if (get @(w/-st this) :auto) (guarded this (fn [o] (i/invoke o "flush")))))

(defn- print-str* [x] (w/-jstr x))

(defn- format-args
  "printf's arguments: a Java varargs array (or a seqable) as the arguments, a lone non-sequential value as one"
  [args]
  (cond (nil? args) []
        (string? args) [args]
        (map? args) [args]
        :else (vec args)))

(defn- do-format [this fmt args]
  (out-str this (apply format fmt (format-args args)))
  (auto-flush this)
  this)

(def -methods
  {"-writeStr" (fn [this s] (out-str this s))
   "write"     (fn ([this x] (guarded this (fn [o] (i/invoke o "write" (if (number? x) (char x) (print-str* x))))))
                   ([this x off len] (guarded this (fn [o] (i/invoke o "write" x off len)))))
   "print"     (fn [this x] (out-str this (print-str* x)))
   "println"   (fn ([this] (out-str this "\n") (auto-flush this))
                   ([this x] (out-str this (str (print-str* x) "\n")) (auto-flush this)))
   "printf"    (fn ([this fmt args] (do-format this fmt args))
                   ([this locale fmt args] (do-format this fmt args)))
   "format"    (fn ([this fmt args] (do-format this fmt args))
                   ([this locale fmt args] (do-format this fmt args)))
   "append"    (fn ([this x] (out-str this (if (number? x) (char x) (w/-jstr x))) this)
                   ([this x start end] (out-str this (subs (w/-jstr x) start end)) this))
   "flush"     (fn [this] (guarded this (fn [o] (i/invoke o "flush"))))
   "close"     (fn [this] (let [m @(w/-st this)]
                            (if (get m :closed) nil
                              (do (guarded this (fn [o] (i/invoke o "close")))
                                  (swap! (w/-st this) assoc :closed true)
                                  nil))))
   "checkError" (fn [this]
                  (if (not (get @(w/-st this) :closed)) (guarded this (fn [o] (i/invoke o "flush"))))
                  (get @(w/-st this) :error))})

(i/register-class! "java.io.PrintWriter"
  {:super "java.io.Writer" :interfaces []
   :ctor (fn ([x] (make x nil false))
             ([x y] (if (boolean? y) (make x nil y) (make x y false)))
             ([x y z] (make x z y)))
   :methods -methods})
