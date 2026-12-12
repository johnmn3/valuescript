(ns java.nio.file.Files
  "java.nio.file.Files — the static file operations (UP1 A6b; JDK 21's), over java.io.File's host layer. A Path
   argument may also be a String or a java.io.File. Options are java.nio.file.StandardOpenOption /
   StandardCopyOption / LinkOption instances in any seqable (the Java varargs array). Failures are the JDK's
   java.nio.file exceptions naming the path: NoSuchFileException, FileAlreadyExistsException,
   DirectoryNotEmptyException, NotDirectoryException, AccessDeniedException, FileSystemException. A Stream the JDK
   answers (lines, list, walk) is a seq here; a DirectoryStream is Iterable through `iterator`, a seq.

   `list` is a core fn's name: on a builder whose link binds a bare core reference to any program def with that
   tail (BASE's boot.wat $lk_nameeq) loading this file replaces clojure.core/list program-wide; verify it only with
   the coordinator's fixed link."
  (:require [vs.interop :as i]
            [clojure.string :as s]
            [java.io.File :as f]
            [java.nio.file.Path :as p]
            [java.nio.charset.Charset :as cs]
            [java.nio.file.FileSystemException :as fse]
            [java.nio.file.NoSuchFileException]
            [java.nio.file.FileAlreadyExistsException]
            [java.nio.file.DirectoryNotEmptyException]
            [java.nio.file.NotDirectoryException]
            [java.nio.file.AccessDeniedException]
            [java.nio.charset.MalformedInputException]
            [java.io.FileInputStream]
            [java.io.FileOutputStream]
            [java.io.BufferedReader]
            [java.io.BufferedWriter]
            [java.io.InputStreamReader]
            [java.io.OutputStreamWriter]))

(defn- path-str [x] (get (p/-as-path x) :path))

(defn- opt-names
  "the names of the options in `opts` (a seqable of option instances, or nil)"
  [opts]
  (set (map (fn [o] (if (map? o) (get o :name) (str o))) (if (nil? opts) [] opts))))

(defn- fail
  "throws the java.nio.file exception the errno names for `p` (and `other`)"
  ([p errno] (fail p nil errno))
  ([p other errno]
   (let [cn (cond (= errno 44) "java.nio.file.NoSuchFileException"
                  (= errno 20) "java.nio.file.FileAlreadyExistsException"
                  (= errno 55) "java.nio.file.DirectoryNotEmptyException"
                  (= errno 54) "java.nio.file.NotDirectoryException"
                  (or (= errno 2) (= errno 63) (= errno 76)) "java.nio.file.AccessDeniedException"
                  :else "java.nio.file.FileSystemException")
         reason (if (= cn "java.nio.file.FileSystemException") (f/-reason errno) nil)]
     (throw (fse/-make cn p other reason)))))

(defn- stat [p] (f/-hstat (path-str p)))

;; ── tests ────────────────────────────────────────────────────────────────────────────────────────────────
(defn exists ([x] (not (number? (stat x)))) ([x opts] (exists x)))
(defn notExists ([x] (= 44 (stat x))) ([x opts] (notExists x)))
(defn isDirectory ([x] (let [st (stat x)] (and (map? st) (= 3 (get st :type))))) ([x opts] (isDirectory x)))
(defn isRegularFile ([x] (let [st (stat x)] (and (map? st) (= 4 (get st :type))))) ([x opts] (isRegularFile x)))
(defn isReadable [x] (exists x))
(defn isWritable [x] (exists x))
(defn isExecutable [x] (isDirectory x))
(defn isSymbolicLink [x] false)
(defn isHidden [x] (s/starts-with? (let [ns (p/-names (path-str x))] (if (empty? ns) "" (peek ns))) "."))
(defn isSameFile [a b] (= (f/-lexical (path-str a)) (f/-lexical (path-str b))))

(defn size [x]
  (let [st (stat x)] (if (number? st) (fail (path-str x) st) (get st :size))))

;; ── creating and deleting ────────────────────────────────────────────────────────────────────────────────
(defn createFile
  ([x] (createFile x nil))
  ([x attrs] (let [q (path-str x) r (f/-hwrite q "" 2)] (if (= r 0) (p/-as-path x) (fail q r)))))

(defn createDirectory
  ([x] (createDirectory x nil))
  ([x attrs] (let [q (path-str x) r (f/-hmkdir q)] (if (= r 0) (p/-as-path x) (fail q r)))))

(defn createDirectories
  ([x] (createDirectories x nil))
  ([x attrs]
   (let [q (f/-lexical (path-str x))]
     (cond (isDirectory q) (p/-as-path x)
           (exists q) (fail (path-str x) 20)
           :else (let [parent (let [k (s/last-index-of q "/")] (if (or (nil? k) (= k 0)) nil (subs q 0 k)))]
                   (if (not (nil? parent)) (createDirectories parent nil))
                   (let [r (f/-hmkdir q)] (if (or (= r 0) (= r 20)) (p/-as-path x) (fail (path-str x) r))))))))

(def -temp-seq (atom 0))

(defn- temp-path [dir prefix suffix]
  (let [k (swap! -temp-seq inc)]
    (f/-resolve (if (nil? dir) "/tmp" (path-str dir))
                (str (or prefix "") (+ 1000000000 (mod (* (+ (count prefix) k 7) 1103515245) 999999937)) k suffix))))

(defn createTempFile
  "(prefix suffix attrs) or (dir prefix suffix attrs): an empty file created anew; suffix nil is .tmp"
  ([prefix suffix attrs] (createTempFile nil prefix suffix attrs))
  ([dir prefix suffix attrs]
   (loop [tries 0]
     (let [q (temp-path dir prefix (if (nil? suffix) ".tmp" suffix))
           r (f/-hwrite q "" 2)]
       (cond (= r 0) (p/-make q)
             (and (= r 20) (< tries 100)) (recur (inc tries))
             :else (fail q r))))))

(defn createTempDirectory
  "(prefix attrs) or (dir prefix attrs): a directory created anew"
  ([prefix attrs] (createTempDirectory nil prefix attrs))
  ([dir prefix attrs]
   (loop [tries 0]
     (let [q (temp-path dir prefix "") r (f/-hmkdir q)]
       (cond (= r 0) (p/-make q)
             (and (= r 20) (< tries 100)) (recur (inc tries))
             :else (fail q r))))))

(defn delete [x]
  (let [q (path-str x) st (f/-hstat q)]
    (if (number? st)
      (fail q st)
      (let [r (if (= 3 (get st :type)) (f/-hrmdir q) (f/-hunlink q))] (if (= r 0) nil (fail q r))))))

(defn deleteIfExists [x]
  (let [st (stat x)]
    (cond (= st 44) false
          :else (do (delete x) true))))

;; ── reading and writing ──────────────────────────────────────────────────────────────────────────────────
(defn- read-bytes [x]
  (let [q (path-str x) r (f/-hread q)] (if (number? r) (fail q r) r)))

(defn readAllBytes [x] (cs/-byte-array (read-bytes x)))

(defn- strict-decode
  "the text of `bs` in the charset `c`; malformed input is java.nio.charset.MalformedInputException, as readString's"
  [c bs]
  (let [cname (cs/-canonical c "java.nio.charset.UnsupportedCharsetException")
        t (cs/-decode cname bs)]
    (if (= (cs/-encode cname t) bs)
      t
      (throw (i/construct "java.nio.charset.MalformedInputException" 1)))))

(defn readString
  ([x] (readString x nil))
  ([x c] (strict-decode c (read-bytes x))))

(defn- split-lines [t]
  (let [v (s/split (s/replace (s/replace t "\r\n" "\n") "\r" "\n") #"\n")]
    (cond (= t "") []
          (s/ends-with? t "\n") v
          :else v)))

(defn readAllLines
  ([x] (readAllLines x nil))
  ([x c] (vec (remove nil? (split-lines (readString x c))))))

(defn lines
  ([x] (seq (readAllLines x nil)))
  ([x c] (seq (readAllLines x c))))

(defn- write-mode [opts]
  (let [ns (opt-names opts)]
    (cond (contains? ns "APPEND") 1
          (contains? ns "CREATE_NEW") 2
          :else 0)))

(defn- write-bytes [x bs opts]
  (let [q (path-str x) r (f/-hwrite q bs (write-mode opts))]
    (if (= r 0) (p/-as-path x) (fail q r))))

(defn- byte-data?
  "is `data` a byte[] as VS holds one — a byte string, an array, or a collection of numbers — rather than lines (an
   empty collection writes an empty file either way)"
  [data]
  (or (string? data)
      (and (not (nil? data)) (not (map? data)) (not (coll? data)))
      (and (coll? data) (not (map? data)) (number? (first data)))))

(defn write
  "(path bytes opts) · (path lines opts) · (path lines charset opts): lines each end in \\n"
  ([x data] (write x data nil))
  ([x data opts]
   (if (byte-data? data)
     (write-bytes x (cs/-byte-string data) opts)
     (write x data nil opts)))
  ([x data c opts]
   (let [cname (cs/-canonical c "java.nio.charset.UnsupportedCharsetException")]
     (write-bytes x (cs/-encode cname (apply str (map (fn [l] (str l "\n")) data))) opts))))

(defn writeString
  ([x text] (writeString x text nil nil))
  ([x text opts] (writeString x text nil opts))
  ([x text c opts]
   (write-bytes x (cs/-encode (cs/-canonical c "java.nio.charset.UnsupportedCharsetException") (str text)) opts)))

(defn newInputStream
  ([x] (newInputStream x nil))
  ([x opts] (let [q (path-str x) st (f/-hstat q)]
              (if (= st 44) (fail q 44) (i/construct "java.io.FileInputStream" q)))))

(defn newOutputStream
  ([x] (newOutputStream x nil))
  ([x opts]
   (let [q (path-str x) m (write-mode opts)]
     (if (= m 2) (let [r (f/-hwrite q "" 2)] (if (not= r 0) (fail q r))))
     (i/construct "java.io.FileOutputStream" q (= m 1)))))

(defn newBufferedReader
  ([x] (newBufferedReader x "UTF-8"))
  ([x c] (i/construct "java.io.BufferedReader" (i/construct "java.io.InputStreamReader" (newInputStream x nil) c))))

(defn newBufferedWriter
  ([x] (newBufferedWriter x "UTF-8" nil))
  ([x opts] (newBufferedWriter x "UTF-8" opts))
  ([x c opts]
   (i/construct "java.io.BufferedWriter" (i/construct "java.io.OutputStreamWriter" (newOutputStream x opts) c))))

;; ── copying and moving ───────────────────────────────────────────────────────────────────────────────────
(defn move
  ([src dst] (move src dst nil))
  ([src dst opts]
   (let [a (path-str src) b (path-str dst) st (f/-hstat a)]
     (if (number? st) (fail a st))                                   ;; the source first, as UnixCopyFile.move
     (if (and (exists b) (not (contains? (opt-names opts) "REPLACE_EXISTING"))) (fail b 20))
     (let [r (f/-hrename a b)] (if (= r 0) (p/-as-path dst) (fail a b r))))))

(defn copy
  "(src-path dst-path opts) · (InputStream dst-path opts) — the count of bytes · (src-path OutputStream) — the count"
  ([src dst] (copy src dst nil))
  ([src dst opts]
   (cond
     (i/instance-of? "java.io.InputStream" src)
       (let [bs (cs/-byte-string (i/invoke src "readAllBytes"))
             q (path-str dst)]
         (if (and (exists q) (not (contains? (opt-names opts) "REPLACE_EXISTING"))) (fail q 20))
         (let [r (f/-hwrite q bs 0)] (if (= r 0) (vs.core/byte-count bs) (fail q r))))
     (i/instance-of? "java.io.OutputStream" dst)
       (let [bs (read-bytes src)] (i/invoke dst "write" bs) (vs.core/byte-count bs))
     :else
       (let [bs (read-bytes src) q (path-str dst)]
         (if (and (exists q) (not (contains? (opt-names opts) "REPLACE_EXISTING"))) (fail q 20))
         (let [r (f/-hwrite q bs 0)] (if (= r 0) (p/-as-path dst) (fail q r)))))))

;; ── directories ──────────────────────────────────────────────────────────────────────────────────────────
(defn- children [x]
  (let [q (path-str x) r (f/-hlist q)]
    (cond (= r 54) (fail q 54)
          (number? r) (fail q r)
          :else (mapv (fn [nm] (p/-make (f/-resolve (if (= q "") "." q) nm))) r))))

(defn list
  "Files/list: the entries of the directory, a seq of Paths (the JDK answers a Stream)"
  [x]
  (seq (children x)))

(defn walk
  "Files/walk: `start` and every path under it, depth first, a seq (the JDK answers a Stream)"
  ([start] (walk start 2147483647 nil))
  ([start opts] (walk start 2147483647 opts))
  ([start depth opts]
   (let [go (fn go [x d]
              (cons x (if (and (< d depth) (isDirectory x))
                        (mapcat (fn [c] (go c (inc d))) (children x))
                        ())))]
     (go (p/-as-path start) 0))))

(defn newDirectoryStream
  "Files/newDirectoryStream: an Iterable over the entries (a glob or filter argument keeps those it accepts)"
  ([x] (i/new-object "sun.nio.fs.UnixDirectoryStream" {:entries (children x)}))
  ([x flt]
   (let [es (children x)
         keep (cond (string? flt) (let [g (s/replace (s/replace (s/replace flt "." "\\.") "*" ".*") "?" ".")]
                                    (filter (fn [e] (re-matches (re-pattern g) (peek (p/-names (get e :path))))) es))
                    (fn? flt) (filter flt es)
                    :else (filter (fn [e] (i/invoke flt "accept" e)) es))]
     (i/new-object "sun.nio.fs.UnixDirectoryStream" {:entries (vec keep)}))))

(i/register-class! "java.nio.file.DirectoryStream"
  {:super nil :interfaces ["java.io.Closeable" "java.lang.Iterable"]})

(i/register-class! "sun.nio.fs.UnixDirectoryStream"
  {:super "java.lang.Object" :interfaces ["java.nio.file.DirectoryStream"]
   :methods {"iterator" (fn [this] (seq (get this :entries)))
             "close"    (fn [this] nil)}})

(i/register-class! "java.nio.file.Files" {:super "java.lang.Object" :interfaces []})
