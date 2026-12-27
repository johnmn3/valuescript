(ns clojure.java.io
  "clojure.java.io — Clojure's I/O front end over the java.io / java.net shims (UP1 A6b; Clojure 1.12's
   clojure/java/io.clj). Its protocols (Coercions: as-file, as-url; IOFactory: make-reader, make-writer,
   make-input-stream, make-output-stream) dispatch on the class of the argument through vs.interop, most specific
   first, with Clojure's implementations and messages; copy is do-copy's table. A string is a path or a URL, as in
   Clojure; a byte[] is a non-string seqable of numbers (VS has no distinct byte-array type at BASE). `resource`
   answers nil: a program has no classpath.

   THE SLURP / SPIT TARGETS (stable signatures; the compiler lowers a core slurp / spit whose source is not a string,
   or that takes options, to vs.interop/-slurp · -spit, which call these two — installed by register-io! below):
     (clojure.java.io/-slurp f opts)          clojure.core/slurp: f any IOFactory source (a path or URL string, File,
                                              URL, URI, Reader, InputStream, byte[] / char[]); opts a map or nil
                                              ({:encoding \"UTF-8\"}); the text, malformed input replaced
     (clojure.java.io/-spit f content opts)   clojure.core/spit: (str content) written through (writer f opts); opts a
                                              map or nil ({:append true, :encoding …}); nil
   The deprecated (slurp f enc) form is {:encoding enc} for the caller to build." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as s]
            [java.io.File]
            [java.lang.System]
            [java.net.URL]
            [java.net.URI]
            [java.net.URLEncoder]
            [java.net.URLDecoder]
            [java.net.MalformedURLException]
            [java.io.IOException]
            [java.io.Reader]
            [java.io.Writer]
            [java.io.InputStream]
            [java.io.OutputStream]
            [java.io.StringReader]
            [java.io.StringWriter]
            [java.io.CharArrayReader]
            [java.io.BufferedReader]
            [java.io.InputStreamReader]
            [java.io.BufferedWriter]
            [java.io.OutputStreamWriter]
            [java.io.FileInputStream]
            [java.io.FileOutputStream]
            [java.io.BufferedInputStream]
            [java.io.BufferedOutputStream]
            [java.io.ByteArrayInputStream]))

(defn- is? [cn x] (i/instance-of? cn x))

(defn- jstr [x] (java.io.Writer/-jstr x))

(defn- array?
  "a Java array as VS holds one: a seqable that is no string, map, Clojure collection or shim instance"
  [x]
  (and (not (nil? x)) (not (string? x)) (not (map? x)) (not (coll? x)) (not (number? x)) (not (boolean? x))
       (not (keyword? x)) (not (symbol? x)) (not (fn? x))))

(defn- char-array? [x] (and (array? x) (> (count x) 0) (char? (first x))))
(defn- byte-array? [x] (and (array? x) (not (char-array? x))))

(defn- encoding [opts] (or (get opts :encoding) "UTF-8"))
(defn- buffer-size [opts] (or (get opts :buffer-size) 1024))
(defn- append? [opts] (if (get opts :append) true false))

(defn- no-impl [method x]
  (i/throw! "java.lang.IllegalArgumentException"
            (str "No implementation of method: " method " of protocol: #'clojure.java.io/"
                 (if (or (= method ":as-file") (= method ":as-url")) "Coercions" "IOFactory")
                 " found for class: " (i/class-name-of x))))

(defn- escaped-utf8-urlstring->str [st]
  (java.net.URLDecoder/decode (s/replace st "+" (java.net.URLEncoder/encode "+" "UTF-8")) "UTF-8"))

;; ── Coercions ────────────────────────────────────────────────────────────────────────────────────────────
(declare as-url)

(defn as-file
  "Coerce argument to a file."
  [x]
  (cond (nil? x) nil
        (string? x) (i/construct "java.io.File" x)
        (is? "java.io.File" x) x
        (is? "java.net.URL" x) (let [p (i/invoke x "getProtocol")]
                                 (if (= "file" p)
                                   (as-file (escaped-utf8-urlstring->str (i/invoke x "getFile")))
                                   (i/throw! "java.lang.IllegalArgumentException" (str "Not a file: " (jstr x)))))
        (is? "java.net.URI" x) (as-file (as-url x))
        :else (no-impl ":as-file" x)))

(defn as-url
  "Coerce argument to a URL."
  [x]
  (cond (nil? x) nil
        (string? x) (i/construct "java.net.URL" x)
        (is? "java.io.File" x) (i/invoke (i/invoke x "toURI") "toURL")
        (is? "java.net.URL" x) x
        (is? "java.net.URI" x) (i/invoke x "toURL")
        :else (no-impl ":as-url" x)))

;; ── IOFactory ────────────────────────────────────────────────────────────────────────────────────────────
(defn- cannot-open [x what]
  (i/throw! "java.lang.IllegalArgumentException" (str "Cannot open <" (pr-str x) "> as " what ".")))

(defn- url-or-file
  "a string as Clojure opens one: a URL when it parses as one, else a File"
  [st]
  (try (i/construct "java.net.URL" st)
       (catch :default e
         (if (is? "java.net.MalformedURLException" e) (i/construct "java.io.File" st) (throw e)))))

(defn make-input-stream
  "Creates a BufferedInputStream. See also IOFactory docs."
  [x opts]
  (cond
    (is? "java.io.BufferedInputStream" x) x
    (is? "java.io.InputStream" x) (i/construct "java.io.BufferedInputStream" x)
    (is? "java.io.File" x) (make-input-stream (i/construct "java.io.FileInputStream" x) opts)
    (is? "java.net.URL" x) (make-input-stream (let [p (i/invoke x "getProtocol")]
                                                (if (= "file" p)
                                                  (i/construct "java.io.FileInputStream" (as-file x))
                                                  (i/invoke x "openStream")))
                                              opts)
    (is? "java.net.URI" x) (make-input-stream (i/invoke x "toURL") opts)
    (string? x) (make-input-stream (url-or-file x) opts)
    (byte-array? x) (make-input-stream (i/construct "java.io.ByteArrayInputStream" x) opts)
    :else (cannot-open x "an InputStream")))

(defn make-output-stream
  "Creates a BufferedOutputStream. See also IOFactory docs."
  [x opts]
  (cond
    (is? "java.io.BufferedOutputStream" x) x
    (is? "java.io.OutputStream" x) (i/construct "java.io.BufferedOutputStream" x)
    (is? "java.io.File" x) (make-output-stream (i/construct "java.io.FileOutputStream" x (append? opts)) opts)
    (is? "java.net.URL" x) (let [p (i/invoke x "getProtocol")]
                             (if (= "file" p)
                               (make-output-stream (as-file x) opts)
                               (i/throw! "java.lang.IllegalArgumentException"
                                         (str "Can not write to non-file URL <" (jstr x) ">"))))
    (is? "java.net.URI" x) (make-output-stream (i/invoke x "toURL") opts)
    (string? x) (make-output-stream (url-or-file x) opts)
    :else (cannot-open x "an OutputStream")))

;; ── THE FILE DOORS (lane D2, 2026-11-23) ─────────────────────────────────────────────────────────────────
;; A reader or writer over a FILE in UTF-8 — a File, a file: URL, a string naming either, as make-input-stream /
;; make-output-stream open them — is made as the buffered reader's text mode (java.io.BufferedReader/-of-text: the
;; file's text decoded once, its lines windows of it) and the buffered writer's file mode (java.io.BufferedWriter/
;; -of-file: the written strings kept as pieces, appended once per buffer), not the four-layer stack of a buffered
;; reader over a decoding reader over a buffered stream over a file stream, each keeping its own state map, which
;; allocated 158,533 B a line read and 41,018 B a line written (MEASURED, pair 9556c54e, 2026-11-23). What either
;; answers is the stack's: the file opened, read or created at the same moment, the same exceptions, the same text.
(defn- file-of
  "the java.io.File a file source names — a File, a file: URL, a string naming either — else nil"
  [x]
  (cond (is? "java.io.File" x) x
        (is? "java.net.URL" x) (if (= "file" (i/invoke x "getProtocol")) (as-file x) nil)
        (string? x) (let [u (url-or-file x)] (if (string? u) nil (file-of u)))
        :else nil))

(defn- utf8? [opts] (= "UTF-8" (encoding opts)))

(defn- file-reader [x opts]
  (let [fl (if (utf8? opts) (file-of x) nil)]
    (if (nil? fl)
      nil
      (let [p (java.io.File/-stream-path fl)
            r (java.io.File/-hread p)]
        (if (number? r) (java.io.File/-fnf p r))
        (java.io.BufferedReader/-of-text (java.nio.charset.Charset/-decode "UTF-8" r) 8192)))))

(defn- file-writer [x opts]
  (let [fl (if (utf8? opts) (file-of x) nil)]
    (if (nil? fl)
      nil
      (java.io.BufferedWriter/-of-file (java.io.File/-stream-path fl) (append? opts) 8192))))

(defn make-reader
  "Creates a BufferedReader. See also IOFactory docs."
  [x opts]
  (cond
    (is? "java.io.BufferedReader" x) x
    (is? "java.io.Reader" x) (i/construct "java.io.BufferedReader" x)
    (is? "java.io.InputStream" x) (make-reader (i/construct "java.io.InputStreamReader" x (encoding opts)) opts)
    (nil? x) (cannot-open x "a Reader")
    (char-array? x) (make-reader (i/construct "java.io.CharArrayReader" x) opts)
    :else (or (file-reader x opts) (make-reader (make-input-stream x opts) opts))))

(defn make-writer
  "Creates a BufferedWriter. See also IOFactory docs."
  [x opts]
  (cond
    (is? "java.io.BufferedWriter" x) x
    (is? "java.io.Writer" x) (i/construct "java.io.BufferedWriter" x)
    (is? "java.io.OutputStream" x) (make-writer (i/construct "java.io.OutputStreamWriter" x (encoding opts)) opts)
    (nil? x) (cannot-open x "a Writer")
    :else (or (file-writer x opts) (make-writer (make-output-stream x opts) opts))))

(defn- opts-map [opts] (if (nil? opts) nil (apply hash-map opts)))

(defn reader
  "Attempts to coerce its argument into an open java.io.Reader. Default implementations always return a
   java.io.BufferedReader. Options: :encoding (default UTF-8)."
  [x & opts]
  (make-reader x (opts-map opts)))

(defn writer
  "Attempts to coerce its argument into an open java.io.Writer. Default implementations always return a
   java.io.BufferedWriter. Options: :append, :encoding (default UTF-8)."
  [x & opts]
  (make-writer x (opts-map opts)))

(defn input-stream
  "Attempts to coerce its argument into an open java.io.InputStream. Default implementations always return a
   java.io.BufferedInputStream."
  [x & opts]
  (make-input-stream x (opts-map opts)))

(defn output-stream
  "Attempts to coerce its argument into an open java.io.OutputStream. Default implementations always return a
   java.io.BufferedOutputStream. Options: :append."
  [x & opts]
  (make-output-stream x (opts-map opts)))

;; ── copy (do-copy's methods) ─────────────────────────────────────────────────────────────────────────────
(defn- close-after
  "calls (f) and closes `c` after, as with-open does"
  [c f]
  (try (f) (finally (i/invoke c "close"))))

(defn- copy-bytes [in out opts]
  (loop []
    (let [bs (java.io.InputStream/-read-bytes in (buffer-size opts))]
      (if (nil? bs) nil (do (i/invoke out "write" bs) (recur))))))

(defn- copy-chars [in out opts]
  (loop []
    (let [v (java.io.Reader/-read-chars in (buffer-size opts))]
      (if (nil? v) nil (do (i/invoke out "write" (java.nio.charset.Charset/-from-code-points v)) (recur))))))

(defn- kind [x]
  (cond (is? "java.io.InputStream" x) "java.io.InputStream"
        (is? "java.io.Reader" x) "java.io.Reader"
        (is? "java.io.File" x) "java.io.File"
        (string? x) "java.lang.String"
        (is? "java.io.OutputStream" x) "java.io.OutputStream"
        (is? "java.io.Writer" x) "java.io.Writer"
        (char-array? x) "[C"
        (byte-array? x) "[B"
        :else (i/class-name-of x)))

(defn- do-copy [input output opts]
  (let [ki (kind input) ko (kind output)]
    (cond
      (= ki "java.lang.String") (do-copy (i/construct "java.io.StringReader" input) output opts)
      (= ki "[C") (do-copy (i/construct "java.io.CharArrayReader" input) output opts)
      (= ki "[B") (do-copy (i/construct "java.io.ByteArrayInputStream" input) output opts)
      (and (= ki "java.io.InputStream") (= ko "java.io.OutputStream")) (copy-bytes input output opts)
      (and (= ki "java.io.InputStream") (= ko "java.io.Writer"))
        (copy-chars (i/construct "java.io.InputStreamReader" input (encoding opts)) output opts)
      (and (= ki "java.io.Reader") (= ko "java.io.Writer")) (copy-chars input output opts)
      (and (= ki "java.io.Reader") (= ko "java.io.OutputStream"))
        (let [out (i/construct "java.io.OutputStreamWriter" output (encoding opts))]
          (copy-chars input out opts)
          (i/invoke out "flush"))
      (and (= ki "java.io.File") (or (= ko "java.io.OutputStream") (= ko "java.io.Writer") (= ko "java.io.File")))
        (let [in (i/construct "java.io.FileInputStream" input)]
          (close-after in (fn [] (do-copy in output opts))))
      (and (or (= ki "java.io.InputStream") (= ki "java.io.Reader")) (= ko "java.io.File"))
        (let [out (i/construct "java.io.FileOutputStream" output)]
          (close-after out (fn [] (do-copy input out opts))))
      :else (i/throw! "java.lang.IllegalArgumentException"
                      (str "No method in multimethod 'do-copy' for dispatch value: [" ki " " ko "]")))))

(defn copy
  "Copies input to output. Returns nil or throws IOException. Input may be an InputStream, Reader, File, byte[],
   char[], or String. Output may be an OutputStream, Writer, or File. Options: :buffer-size (default 1024),
   :encoding (default UTF-8). Does not close any streams except those it opens itself (on a File)."
  [input output & opts]
  (do-copy input output (opts-map opts)))

;; ── files ────────────────────────────────────────────────────────────────────────────────────────────────
(defn as-relative-path
  "Take an as-file-able thing and return a string if it is a relative path, else IllegalArgumentException."
  [x]
  (let [f (as-file x)
        abs (i/invoke f "isAbsolute")]
    (if abs
      (i/throw! "java.lang.IllegalArgumentException" (str (jstr f) " is not a relative path"))
      (i/invoke f "getPath"))))

(defn file
  "Returns a java.io.File, passing each arg to as-file. Multiple-arg versions treat the first argument as parent
   and subsequent args as children relative to the parent."
  ;; DEFECT arity-overlap: Clojure's third arity is [parent child & more]; a variadic requiring 2 beside the fixed
  ;; 2-arity takes every 2-arg call on BASE (A6-STATUS.md), so it requires a third child explicitly
  ([arg] (as-file arg))
  ([parent child] (i/construct "java.io.File" (as-file parent) (as-relative-path child)))
  ([parent child c & more] (reduce (fn [p x] (file p x)) (file (file parent child) c) more)))

(defn delete-file
  "Delete file f. If silently is nil or false, raise an exception on failure, else return the value of silently."
  ([f] (delete-file f false))
  ([f silently]
   (let [ok (i/invoke (file f) "delete")]
     (cond ok true
           silently silently
           :else (i/throw! "java.io.IOException" (str "Couldn't delete " (jstr f)))))))

(defn make-parents
  "Given the same arg(s) as for file, creates all parent directories of the file they represent."
  [f & more]
  ;; (apply file f more) spelled as direct 2-arg calls: a multi-arity fn with a variadic arity, called as a value, is
  ;; mis-dispatched on BASE (A6d's note in vs.interop)
  (let [p (i/invoke (reduce (fn [acc x] (file acc x)) (file f) more) "getParentFile")]
    (if (nil? p) nil (i/invoke p "mkdirs"))))

(declare -slurp)

(defn- -deps-paths
  "the :paths strings of the deps.edn text t, [\"src\"] when it names none (the Clojure CLI's default)"
  [t]
  (let [m (re-find #":paths\s*\[([^\]]*)\]" (or t ""))
        ps (when m (mapv second (re-seq #"\"([^\"]*)\"" (second m))))]
    (if (seq ps) ps ["src"])))

(defn- -guest-dirs
  "the guest paths a host directory d may be read at: d itself (a run that preopens the host's / at /), and d under the
   working directory pwd with pwd taken off (`vs run` preopens the working directory at /: the run contract)"
  [pwd d]
  (let [under (when (and pwd (not= pwd "/") (s/starts-with? d (str pwd "/"))) (subs d (count pwd)))]
    (if under [d under] [d])))

(defn- -classpath
  "the program's classpath directories, as the Clojure CLI builds the classpath: the working directory's deps.edn :paths
   (relative to the working directory, which a run preopens at /), then the library roots the run was given
   (VS_CLJ_ROOTS, colon-separated), each at the guest paths it may be read at (-guest-dirs)"
  []
  (let [pwd (java.lang.System/getenv "PWD")
        deps (some (fn [d] (when (i/invoke (i/construct "java.io.File" d) "isFile") d))
                   (if pwd ["/deps.edn" (str pwd "/deps.edn")] ["/deps.edn"]))
        own (mapcat (fn [p] (if (s/starts-with? p "/") (-guest-dirs pwd p) (cons (str "/" p) (if pwd [(str pwd "/" p)] []))))
                    (-deps-paths (when deps (-slurp deps nil))))
        roots (remove (fn [r] (= r "")) (s/split (or (java.lang.System/getenv "VS_CLJ_ROOTS") "") #":"))]
    (into (vec own) (mapcat (fn [r] (-guest-dirs pwd r)) roots))))

(defn resource
  "Returns the URL for a named resource: the first classpath directory (-classpath) holding n, as a file: URL; else a
   resource the compile carried in from a library root (java.net.URL/-carried-url: a jar: URL, as the JVM answers a
   dependency's resource); nil when neither has it. MEASURED before (2026-12-17, usermanager runs 30 and 31 on
   cohost.core, natively): selmer.validator's (slurp (io/resource \"selmer-error-template.html\")) stopped the program's
   load at form 2831 with \"Cannot open <nil> as a Reader.\" — resource answered nil for every name (run 30), and a
   library root outside the working directory is not readable from the run (run 31); selmer's render-file reads every
   template through it."
  ([n] (resource n nil))
  ([n loader]
   (let [n (if (s/starts-with? (str n) "/") (subs (str n) 1) (str n))]
     (or (some (fn [r]
                 (let [f (i/construct "java.io.File" (str r "/" n))]
                   (when (i/invoke f "exists") (as-url f))))
               (-classpath))
         (java.net.URL/-carried-url n)))))

;; ── slurp / spit over any source ─────────────────────────────────────────────────────────────────────────
(defn -slurp
  "clojure.core/slurp of `f` with the options map `opts` (nil, or {:encoding \"enc\"}): its text, decoded"
  [f opts]
  (let [r (make-reader f opts)
        sw (i/construct "java.io.StringWriter")]
    (close-after r (fn [] (do-copy r sw opts) (i/invoke sw "toString")))))

(defn -spit
  "clojure.core/spit of `content` (as by str) to `f` with the options map `opts` (nil, or {:append true :encoding …})"
  [f content opts]
  (let [w (make-writer f opts)]
    (close-after w (fn [] (i/invoke w "write" (str content)) nil))))

;; core slurp / spit of any source reach the two above through vs.interop's -slurp / -spit, installed at load
(i/register-io! -slurp -spit)
